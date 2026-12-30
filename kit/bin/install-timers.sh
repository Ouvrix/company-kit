#!/bin/bash
# install-timers.sh [--print | --apply | --remove] [--only a,b] [--platform macos|linux] [--out DIR]
#
# One machine timer per job (01-agents/<role>/jobs/<key>/CONTEXT.md) that has a 5-field cron `schedule:`, and one service for the
# keeper. macOS gets launchd agents, Linux gets systemd user timers. Every name starts with the
# client slug from kit.conf:
#   macOS   <slug>.job.<key>  and  <slug>.keeper        in ~/Library/LaunchAgents
#   Linux   <slug>-job-<key>.timer, .service  and  <slug>-keeper.service   in ~/.config/systemd/user
#
#   --print   (default) show the plan and change nothing
#   --apply   write the files, load them, and remove this client's timers for jobs that are gone or paused.
#             It also writes <state>/installed, the mark that lets the medic repair timers later
#   --remove  unload and delete every timer and the keeper for this client
#   --only    limit --print and --apply to these job keys; `keeper` names the keeper
#   --out     write the files into DIR and load nothing (used by the tests and to read a unit first)
#
# A job with `machine: <key>` gets a timer only where MACHINE_KEY (kit.conf.local) equals <key>.
# A job with `enabled: false` gets none anywhere.
#
# Schedules are in kit.conf's TIMEZONE. systemd is told the zone on each timer. launchd uses the
# machine's own clock, so on macOS set the machine to that zone.
# Linux: timers run without a login only when lingering is on: `loginctl enable-linger $USER`.
# WSL2: the distro must start when Windows boots, and systemd must be on in /etc/wsl.conf.
set -uo pipefail
# shellcheck source=../lib/common.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/common.sh"
conf_load || exit 2

mode=print only="" out="" platform=$(kit_platform)
while (($#)); do
  case $1 in
  --print | --apply | --remove) mode=${1#--} ;;
  --only) only=",${2:?--only needs a comma-separated list of job keys},"; shift ;;
  --platform) platform=${2:?--platform needs macos or linux}; shift ;;
  --out) out=${2:?--out needs a folder}; shift ;;
  *) echo "install-timers: unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done
case $platform in macos | linux) ;; *) echo "install-timers: --platform is macos or linux" >&2; exit 2 ;; esac
load=1; [[ -n $out ]] && load=0
if [[ $platform == macos ]]; then dest=${out:-$HOME/Library/LaunchAgents}; else dest=${out:-$HOME/.config/systemd/user}; fi
runner=$KIT_DIR/bin/run-job.sh keeper=$KIT_DIR/bin/keeper.sh logs=$STATE_DIR/logs
# <state>/medic-only (bin/medic.sh): a person's own computer. Only the medic is ever installed there.
if [[ -f $STATE_DIR/medic-only && $mode != remove ]]; then
  only=",medic,"; echo "medic-only computer: delete $STATE_DIR/medic-only to install every job and the keeper"
fi
wanted() { [[ -z $only || $only == *",$1,"* ]]; }

# launchd: one <dict> per start time, the product of the five fields. A * field is left out.
calendar_xml() {
  local mi h dom mon dow m hh d mo w
  mi=$(cron_values "$1" 0 59) && h=$(cron_values "$2" 0 23) && dom=$(cron_values "$3" 1 31) &&
    mon=$(cron_values "$4" 1 12) && dow=$(cron_values "$5" 0 7) || return 1
  set -f # a * value must stay a *, not become file names
  for m in $mi; do for hh in $h; do for d in $dom; do for mo in $mon; do for w in $dow; do
    printf '<dict>'
    [[ $m != "*" ]] && printf '<key>Minute</key><integer>%s</integer>' "$m"
    [[ $hh != "*" ]] && printf '<key>Hour</key><integer>%s</integer>' "$hh"
    [[ $d != "*" ]] && printf '<key>Day</key><integer>%s</integer>' "$d"
    [[ $mo != "*" ]] && printf '<key>Month</key><integer>%s</integer>' "$mo"
    [[ $w != "*" ]] && printf '<key>Weekday</key><integer>%s</integer>' "$((w % 7))"
    printf '</dict>\n'
  done; done; done; done; done
  set +f
}

# systemd: one OnCalendar line. Lists keep their commas, a-b becomes a..b, */n becomes <lowest>/n.
sd_field() { # <cron field> <lowest>
  local f=$1
  [[ $f == "*" ]] && { echo "*"; return; }
  f=${f//\*\//$2/}
  echo "${f//-/..}"
}
sd_days() {
  local spec=$1 out="" part a b
  set -- Sun Mon Tue Wed Thu Fri Sat Sun
  while IFS= read -r part; do
    case $part in
    *-*) a=${part%-*} b=${part#*-}; a=$((a + 1)) b=$((b + 1)); part="${!a}..${!b}" ;;
    *) a=$((part + 1)); part=${!a} ;;
    esac
    out="$out${out:+,}$part"
  done < <(printf '%s\n' "$spec" | tr ',' '\n')
  echo "$out"
}
on_calendar() { # mi h dom mon dow
  cron_values "$1" 0 59 >/dev/null && cron_values "$2" 0 23 >/dev/null && cron_values "$3" 1 31 >/dev/null &&
    cron_values "$4" 1 12 >/dev/null && cron_values "$5" 0 7 >/dev/null || return 1
  local days=""
  [[ $5 != "*" ]] && { [[ $5 == */* ]] && return 1; days="$(sd_days "$5") "; }
  echo "${days}*-$(sd_field "$4" 1)-$(sd_field "$3" 1) $(sd_field "$2" 0):$(sd_field "$1" 0):00 $TIMEZONE"
}

plist_job() { # key calendar-xml
  cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$CLIENT_SLUG.job.$1</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>$runner</string><string>$1</string></array>
<key>StartCalendarInterval</key><array>
$2
</array>
<key>StandardOutPath</key><string>$logs/timer-$1.out</string>
<key>StandardErrorPath</key><string>$logs/timer-$1.out</string>
<key>AbandonProcessGroup</key><true/>
</dict></plist>
EOF
}
plist_keeper() {
  cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$CLIENT_SLUG.keeper</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>$keeper</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>StandardOutPath</key><string>$logs/keeper.out</string>
<key>StandardErrorPath</key><string>$logs/keeper.out</string>
</dict></plist>
EOF
}
# AbandonProcessGroup (macOS) and KillMode=process (Linux): when a run ends, the closing workers
# the lead started with bin/workers.sh keep running; by default both would stop them (#464 fix 18).
unit_job_service() {
  cat <<EOF
[Unit]
Description=$CLIENT_SLUG coworker job $1

[Service]
Type=oneshot
ExecStart=/bin/bash $runner $1
KillMode=process
EOF
}
unit_job_timer() { # key on-calendar
  cat <<EOF
[Unit]
Description=$CLIENT_SLUG coworker job $1 timer

[Timer]
OnCalendar=$2
Unit=$CLIENT_SLUG-job-$1.service

[Install]
WantedBy=timers.target
EOF
}
# KillMode=process: stopping the keeper leaves the tmux server, and the lead inside it, running.
unit_keeper() {
  cat <<EOF
[Unit]
Description=$CLIENT_SLUG coworker keeper: the lead's Claude Code session in tmux

[Service]
ExecStart=/bin/bash $keeper
Restart=always
RestartSec=10
KillMode=process

[Install]
WantedBy=default.target
EOF
}

uid=$(id -u)
mac_load() { launchctl bootout "gui/$uid/$1" 2>/dev/null; launchctl bootstrap "gui/$uid" "$dest/$1.plist"; }
mac_unload() { launchctl bootout "gui/$uid/$1" 2>/dev/null; }
report_load() { if mac_load "$1"; then echo "  loaded"; else echo "  load failed"; bad=1; fi; }
# An unchanged, loaded agent is left alone: bootout stops its running job, and the medic's own run
# applies timers (timers-sync.sh).
install_plist() { # label, plist on stdin
  local f=$dest/$1.plist new
  new=$(cat)
  if ((load)) && [[ -f $f && $(<"$f") == "$new" ]] && launchctl print "gui/$uid/$1" >/dev/null 2>&1; then
    echo "  unchanged"; return
  fi
  printf '%s\n' "$new" >"$f"
  if ((load)); then report_load "$1"; fi
}

# --remove: every file this client's installer could have written.
if [[ $mode == remove ]]; then
  for f in "$dest/$CLIENT_SLUG".job.*.plist "$dest/$CLIENT_SLUG.keeper.plist" \
    "$dest/$CLIENT_SLUG"-job-*.timer "$dest/$CLIENT_SLUG"-job-*.service "$dest/$CLIENT_SLUG-keeper.service"; do
    [[ -e $f ]] || continue
    name=$(basename "$f")
    if ((load)); then
      case $name in
      *.plist) mac_unload "${name%.plist}" ;;
      *.timer | *-keeper.service) systemctl --user disable --now "$name" >/dev/null 2>&1 ;;
      esac
    fi
    rm -f "$f"; echo "removed $name"
  done
  ((load)) && [[ $platform == linux ]] && systemctl --user daemon-reload
  ((load)) && rm -f "$STATE_DIR/installed" "$STATE_DIR/medic-only"
  echo "The lead's tmux session is left running. Close its window yourself to stop it."
  exit 0
fi

[[ $mode == apply ]] && mkdir -p "$dest" "$logs"
# <state>/installed says a person ran the timers step of INSTALL.md on this machine. The medic
# repairs a missing timer or keeper only when this file exists, so no job turns the kit on by itself.
if [[ $mode == apply ]] && ((load)) && [[ ! -e $STATE_DIR/installed ]]; then
  printf '%s installed by %s with install-timers.sh --apply\n' "$(now_iso)" "$(id -un)" >"$STATE_DIR/installed"
fi
echo "platform: $platform; timers go in $dest; time zone $TIMEZONE"
kept=" "; paused=" "; bad=0

# The jobs.
while IFS= read -r f; do
  key=$(fm key "$f"); [[ -n $key ]] || continue
  # A job assigned to another machine gets no timer here, and a timer left from before is removed.
  job_machine_ok "$f" || { wanted "$key" && echo "$key: machine $(fm machine "$f"), not this machine (${MACHINE_KEY:-no MACHINE_KEY}), no timer"; continue; }
  # A paused job gets no timer, and a timer it had is removed below (#924).
  job_paused "$f" && { paused="$paused$key "; wanted "$key" && echo "$key: paused (enabled: false), no timer"; continue; }
  cron=$(fm schedule "$f")
  c1="" c2="" c3="" c4="" c5="" extra=""
  read -r c1 c2 c3 c4 c5 extra <<<"$cron"
  if [[ -z $c5 || -n $extra ]]; then
    wanted "$key" && echo "$key: no cron schedule, no timer"
    continue
  fi
  kept="$kept$key "
  wanted "$key" || continue
  if [[ $platform == macos ]]; then
    cal=$(calendar_xml "$c1" "$c2" "$c3" "$c4" "$c5") || { echo "$key: can't read schedule \"$cron\", no timer"; bad=1; continue; }
    echo "$key: $cron -> $CLIENT_SLUG.job.$key, $(printf '%s\n' "$cal" | grep -c .) start times"
    [[ $mode == apply ]] || continue
    install_plist "$CLIENT_SLUG.job.$key" < <(plist_job "$key" "$cal")
  else
    cal=$(on_calendar "$c1" "$c2" "$c3" "$c4" "$c5") || { echo "$key: can't read schedule \"$cron\", no timer"; bad=1; continue; }
    echo "$key: $cron -> $CLIENT_SLUG-job-$key.timer, OnCalendar=$cal"
    [[ $mode == apply ]] || continue
    unit_job_service "$key" >"$dest/$CLIENT_SLUG-job-$key.service"
    unit_job_timer "$key" "$cal" >"$dest/$CLIENT_SLUG-job-$key.timer"
  fi
done < <(job_files "$(kit_top)" "$KIT_DIR")

# The keeper.
if wanted keeper; then
  if [[ $platform == macos ]]; then
    echo "keeper: $CLIENT_SLUG.keeper, starts at login and is restarted if it stops"
    if [[ $mode == apply ]]; then
      install_plist "$CLIENT_SLUG.keeper" < <(plist_keeper)
    fi
  else
    echo "keeper: $CLIENT_SLUG-keeper.service, starts at boot and is restarted if it stops"
    [[ $mode == apply ]] && unit_keeper >"$dest/$CLIENT_SLUG-keeper.service"
  fi
fi

if [[ $mode == apply ]]; then
  # Reconcile: a timer of this client whose job file is gone or paused is removed.
  if [[ -z $only ]]; then
    for f in "$dest/$CLIENT_SLUG".job.*.plist "$dest/$CLIENT_SLUG"-job-*.timer "$dest/$CLIENT_SLUG"-job-*.service; do
      [[ -e $f ]] || continue
      name=$(basename "$f"); key=${name%.*}; key=${key#"$CLIENT_SLUG".job.}; key=${key#"$CLIENT_SLUG"-job-}
      [[ $kept == *" $key "* ]] && continue
      if ((load)); then
        case $name in *.plist) mac_unload "${name%.plist}" ;; *.timer) systemctl --user disable --now "$name" >/dev/null 2>&1 ;; esac
      fi
      why="no job $key"; [[ $paused == *" $key "* ]] && why="job $key is paused (enabled: false)"
      rm -f "$f"; echo "removed $name: $why"
    done
  fi
  if ((load)) && [[ $platform == linux ]]; then
    systemctl --user daemon-reload || bad=1
    for f in "$dest/$CLIENT_SLUG"-job-*.timer "$dest/$CLIENT_SLUG-keeper.service"; do
      [[ -e $f ]] || continue
      name=$(basename "$f"); key=${name#"$CLIENT_SLUG"-job-}; key=${key%.timer}
      [[ $name == *-keeper.service ]] && key=keeper
      wanted "$key" || continue
      if systemctl --user enable --now "$name" >/dev/null 2>&1; then echo "  enabled $name"; else echo "  enable failed: $name"; bad=1; fi
    done
  fi
else
  echo "Nothing was changed. Run with --apply to install."
fi
if [[ $platform == linux ]]; then
  echo "Linux: run \`loginctl enable-linger $(id -un)\` once, so timers and the keeper run with nobody logged in."
  echo "WSL2: set the distro to start when Windows boots, and keep systemd=true under [boot] in /etc/wsl.conf."
else
  echo "macOS: these agents load when this user logs in. Turn on automatic login, or log in after every restart."
fi
exit "$bad"
