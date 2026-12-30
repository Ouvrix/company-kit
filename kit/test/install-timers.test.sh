#!/bin/bash
# Tests for bin/install-timers.sh on both platforms' code paths. Every file is generated into a
# temporary folder with --out, which loads nothing. Run: bash test/install-timers.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export KIT_CONF=$tmp/kit.conf
write_conf "$KIT_CONF"
IT=$kit_src/bin/install-timers.sh
# The kit finds jobs in 01-agents/ under the repo's top folder; here that is a copy of the template's.
mkdir -p "$tmp/co"; std_agents "$tmp/co/01-agents"; export KIT_TOP=$tmp/co
count() { find "$1" -type f | grep -c .; }

# --- --print changes nothing.
mkdir "$tmp/print"
out=$(bash "$IT" --print --platform linux --out "$tmp/print"); rc=$?
check "print: exit 0" "$rc" "0"
check "print: writes no file" "$(count "$tmp/print")" "0"
has "print: says nothing was changed" "$out" "Nothing was changed. Run with --apply to install."
has "print: the plan lists a job" "$out" "medic: */5 * * * * -> acme-job-medic.timer"
out=$(bash "$IT" --platform macos --out "$tmp/print")
check "print is the default" "$(count "$tmp/print")" "0"
has "print, macOS: the plan counts start times" "$out" "medic: */5 * * * * -> acme.job.medic, 12 start times"

# --- macOS: launchd agents.
mkdir "$tmp/mac"
out=$(bash "$IT" --apply --platform macos --out "$tmp/mac"); rc=$?
check "macOS apply: exit 0" "$rc" "0"
# A client adds its own jobs beside the kit's five, so only the kit's own files are compared.
own() { grep -E '(lead-loop|medic|pm-pass|qa-gate|retro|seat-pass|keeper)\.' ; }
check "macOS: one agent per kit job and the keeper" "$(find "$tmp/mac" -type f | sed 's|.*/||' | own | sort | tr '\n' ' ')" \
  "acme.job.lead-loop.plist acme.job.medic.plist acme.job.pm-pass.plist acme.job.qa-gate.plist acme.job.retro.plist acme.job.seat-pass.plist acme.keeper.plist "
p=$(cat "$tmp/mac/acme.job.medic.plist")
has "macOS: label carries the client slug" "$p" "<key>Label</key><string>acme.job.medic</string>"
has "macOS: runs the job runner with the job key" "$p" "<string>/bin/bash</string><string>$kit_src/bin/run-job.sh</string><string>medic</string>"
has "macOS: a run that ends leaves its workers running (#464 fix 18)" "$p" "<key>AbandonProcessGroup</key><true/>"
check "macOS: every 5 minutes is 12 start times" "$(grep -c '^<dict>' <<<"$p")" "12"
has "macOS: minute 45 is one of them" "$p" "<dict><key>Minute</key><integer>45</integer></dict>"
has "macOS: output goes to the run-state logs" "$p" "<string>$tmp/state/logs/timer-medic.out</string>"
p=$(cat "$tmp/mac/acme.job.pm-pass.plist")
check "macOS: 6 hours on 5 weekdays is 30 start times" "$(grep -c '^<dict>' <<<"$p")" "30"
has "macOS: Monday 08:00" "$p" "<dict><key>Minute</key><integer>0</integer><key>Hour</key><integer>8</integer><key>Weekday</key><integer>1</integer></dict>"
has "macOS: Friday 18:00" "$p" "<dict><key>Minute</key><integer>0</integer><key>Hour</key><integer>18</integer><key>Weekday</key><integer>5</integer></dict>"
check "macOS: the lead loop has 3 x 10 x 5 start times" "$(grep -c '^<dict>' "$tmp/mac/acme.job.lead-loop.plist")" "150"
p=$(cat "$tmp/mac/acme.keeper.plist")
has "macOS keeper: label" "$p" "<key>Label</key><string>acme.keeper</string>"
has "macOS keeper: runs keeper.sh" "$p" "<string>$kit_src/bin/keeper.sh</string>"
has "macOS keeper: starts at load and is kept alive" "$p" "<key>RunAtLoad</key><true/>"
has "macOS keeper: kept alive" "$p" "<key>KeepAlive</key><true/>"
if command -v plutil >/dev/null 2>&1; then
  bad=0; for f in "$tmp"/mac/*.plist; do plutil -lint "$f" >/dev/null || bad=1; done
  check "macOS: every plist passes plutil -lint" "$bad" "0"
fi

# --- Linux: systemd user timers.
mkdir "$tmp/linux"
out=$(bash "$IT" --apply --platform linux --out "$tmp/linux"); rc=$?
check "Linux apply: exit 0" "$rc" "0"
check "Linux: a timer and a service per job, and the keeper" "$(find "$tmp/linux" -type f | sed 's|.*/||' | own | sort | tr '\n' ' ')" \
  "acme-job-lead-loop.service acme-job-lead-loop.timer acme-job-medic.service acme-job-medic.timer acme-job-pm-pass.service acme-job-pm-pass.timer acme-job-qa-gate.service acme-job-qa-gate.timer acme-job-retro.service acme-job-retro.timer acme-job-seat-pass.service acme-job-seat-pass.timer acme-keeper.service "
t=$(cat "$tmp/linux/acme-job-medic.timer")
has "Linux: every 5 minutes, with the time zone" "$t" "OnCalendar=*-*-* *:0/5:00 America/Toronto"
has "Linux: the timer names its service" "$t" "Unit=acme-job-medic.service"
has "Linux: the timer is wanted by timers.target" "$t" "WantedBy=timers.target"
has "Linux: weekdays at six hours" "$(cat "$tmp/linux/acme-job-pm-pass.timer")" "OnCalendar=Mon..Fri *-*-* 8,10,12,14,16,18:0:00 America/Toronto"
has "Linux: every 20 minutes in working hours" "$(cat "$tmp/linux/acme-job-lead-loop.timer")" "OnCalendar=Mon..Fri *-*-* 8..17:0/20:00 America/Toronto"
has "Linux: hourly at half past" "$(cat "$tmp/linux/acme-job-retro.timer")" "OnCalendar=*-*-* *:30:00 America/Toronto"
s=$(cat "$tmp/linux/acme-job-medic.service")
has "Linux: the service runs the job runner with the job key" "$s" "ExecStart=/bin/bash $kit_src/bin/run-job.sh medic"
has "Linux: a job is a oneshot service" "$s" "Type=oneshot"
has "Linux: a run that ends leaves its workers running (#464 fix 18)" "$s" "KillMode=process"
s=$(cat "$tmp/linux/acme-keeper.service")
has "Linux keeper: runs keeper.sh" "$s" "ExecStart=/bin/bash $kit_src/bin/keeper.sh"
has "Linux keeper: restarted if it stops" "$s" "Restart=always"
has "Linux keeper: stopping it leaves the tmux server running" "$s" "KillMode=process"
has "Linux keeper: starts at boot" "$s" "WantedBy=default.target"
has "Linux: lingering is noted" "$out" "loginctl enable-linger"
has "Linux: WSL boot is noted" "$out" "WSL2: set the distro to start when Windows boots"

# --- Reconcile: this client's timer for a job that is gone is removed; another client's is kept.
: >"$tmp/linux/acme-job-gone.timer"; : >"$tmp/linux/acme-job-gone.service"; : >"$tmp/linux/other-job-medic.timer"
out=$(bash "$IT" --apply --platform linux --out "$tmp/linux")
has "reconcile: says what it removed" "$out" "removed acme-job-gone.timer: no job gone"
check "reconcile: the gone job's files are removed" "$(find "$tmp/linux" -name 'acme-job-gone.*' | grep -c .)" "0"
check "reconcile: another client's timer is kept" "$(find "$tmp/linux" -name 'other-job-medic.timer' | grep -c .)" "1"

# --- --only.
mkdir "$tmp/only"
bash "$IT" --apply --platform linux --out "$tmp/only" --only medic,keeper >/dev/null
check "--only: just the named pieces" "$(find "$tmp/only" -type f | sed 's|.*/||' | sort | tr '\n' ' ')" \
  "acme-job-medic.service acme-job-medic.timer acme-keeper.service "

# --- --remove.
out=$(bash "$IT" --remove --platform linux --out "$tmp/linux")
check "remove, Linux: only another client's file is left" "$(find "$tmp/linux" -type f | sed 's|.*/||' | tr '\n' ' ')" "other-job-medic.timer "
bash "$IT" --remove --platform macos --out "$tmp/mac" >/dev/null
check "remove, macOS: nothing is left" "$(count "$tmp/mac")" "0"

# --- A schedule that can't be read gets no timer and a non-zero exit; a job with none is skipped.
mkdir -p "$tmp/kit/jobs" "$tmp/bad"
job_at "$tmp/co2" ops bad 'schedule: "61 * * * *"'
job_at "$tmp/co2" ops sunday 'schedule: "5 7 1-15/7 */6 0,7"'
# A job still in the old kit/jobs/<key>.md is read until its repo moves (#508).
printf -- '---\nkey: on-demand\n---\n' >"$tmp/kit/jobs/on-demand.md"
out=$(KIT_TOP=$tmp/co2 KIT_DIR=$tmp/kit bash "$IT" --apply --platform linux --out "$tmp/bad"); rc=$?
check "bad schedule: exit 1" "$rc" "1"
has "bad schedule: named" "$out" 'bad: can'"'"'t read schedule "61 * * * *", no timer'
has "no schedule: no timer" "$out" "on-demand: no cron schedule, no timer"
has "Linux: steps, ranges and Sunday as 0 or 7" "$(cat "$tmp/bad/acme-job-sunday.timer")" "OnCalendar=Sun,Sun *-1/6-1..15/7 7:5:00 America/Toronto"
mkdir "$tmp/bad-mac"
KIT_TOP=$tmp/co2 KIT_DIR=$tmp/kit bash "$IT" --apply --platform macos --out "$tmp/bad-mac" >/dev/null
p=$(cat "$tmp/bad-mac/acme.job.sunday.plist")
check "macOS: days 1, 8, 15 in months 1 and 7, Sunday twice: 12 start times" "$(grep -c '^<dict>' <<<"$p")" "12"
has "macOS: weekday 7 is written as 0" "$p" "<key>Day</key><integer>15</integer><key>Month</key><integer>7</integer><key>Weekday</key><integer>0</integer>"
check "macOS: a bad schedule writes no agent" "$(find "$tmp/bad-mac" -name 'acme.job.bad.plist' | grep -c .)" "0"

# --- S11.3: a machine installs only its own jobs. Two machine keys on one repo print disjoint sets.
mkdir "$tmp/mk"
# --- macOS load: an unchanged, loaded agent is left alone (the medic applies from inside its own run).
# HOME is a temporary folder and launchctl is a fake that logs its calls, so no real timer is touched.
mkdir -p "$tmp/lc/bin" "$tmp/lc/home" "$tmp/lc/loaded"
cat >"$tmp/lc/bin/launchctl" <<F
#!/bin/bash
echo "\$*" >>"$tmp/lc/calls"
case \$1 in
print) [[ -e "$tmp/lc/loaded/\${2##*/}" ]] ;;
bootout) rm -f "$tmp/lc/loaded/\${2##*/}" ;;
bootstrap) n=\${3##*/}; : >"$tmp/lc/loaded/\${n%.plist}" ;;
esac
F
chmod +x "$tmp/lc/bin/launchctl"
apply() { : >"$tmp/lc/calls"; HOME=$tmp/lc/home PATH=$tmp/lc/bin:$PATH KIT_CONF=$tmp/lc.conf bash "$IT" --apply --platform macos --only medic,keeper; }
touched() { grep -E '^(bootout|bootstrap) ' "$tmp/lc/calls" | grep -c "$1"; }
write_conf "$tmp/lc.conf"; sed -i.bak "s#^STATE_DIR=.*#STATE_DIR=$tmp/lc/state#" "$tmp/lc.conf"
apply >/dev/null; rc=$?
check "load: first apply loads both" "$rc|$(touched acme.job.medic)|$(touched acme.keeper)" "0|2|2"
out=$(apply); rc=$?
check "load: unchanged and loaded: no bootout, no bootstrap" "$rc|$(touched acme)" "0|0"
has "load: says unchanged" "$out" "unchanged"
rm -f "$tmp/lc/loaded/acme.job.medic"; apply >/dev/null
check "load: unchanged but not loaded: loaded again, the other left alone" "$(touched acme.job.medic)|$(touched acme.keeper)" "2|0"
echo stale >>"$tmp/lc/home/Library/LaunchAgents/acme.job.medic.plist"; apply >/dev/null
check "load: a changed plist is reloaded, the other left alone" "$(touched acme.job.medic)|$(touched acme.keeper)" "2|0"

# A pause unloads the job's agent, not only its file (#924).
job_at "$tmp/lc/co" ops night 'schedule: "0 2 * * *"'
full() { : >"$tmp/lc/calls"; HOME=$tmp/lc/home PATH=$tmp/lc/bin:$PATH KIT_CONF=$tmp/lc.conf KIT_TOP=$tmp/lc/co bash "$IT" --apply --platform macos; }
full >/dev/null; check "load: the job's agent is loaded" "$([[ -e $tmp/lc/loaded/acme.job.night ]] && echo loaded)" "loaded"
job_at "$tmp/lc/co" ops night 'schedule: "0 2 * * *"' 'enabled: false'; full >/dev/null
check "load: a paused job's agent is unloaded and its file removed" \
  "$([[ -e $tmp/lc/loaded/acme.job.night ]] && echo loaded)|$(find "$tmp/lc/home" -name 'acme.job.night.plist' | grep -c .)" "|0"

job_at "$tmp/co3" ops on-a 'schedule: "0 9 * * *"' 'machine: box-a'
job_at "$tmp/co3" ops on-b 'schedule: "0 10 * * *"' 'machine: box-b'
cp "$KIT_CONF" "$tmp/kit-a.conf"; cp "$KIT_CONF" "$tmp/kit-b.conf"
printf 'MACHINE_KEY=box-a\n' >"$tmp/kit-a.conf.local"; printf 'MACHINE_KEY=box-b\n' >"$tmp/kit-b.conf.local"
plan() { KIT_CONF=$tmp/kit-$1.conf KIT_TOP=$tmp/co3 bash "$IT" --print --platform linux | grep -E '^on-[ab]: [0-9]' | cut -d: -f1 | sed 's/$/: /' | tr -d '\n'; }
check "machine: box-a prints only its job" "$(plan a)" "on-a: "
check "machine: box-b prints only its job" "$(plan b)" "on-b: "
mkdir "$tmp/mk-a"
KIT_CONF=$tmp/kit-a.conf KIT_TOP=$tmp/co3 bash "$IT" --apply --platform linux --out "$tmp/mk-a" >/dev/null
check "machine: apply writes box-a's timer only" "$(find "$tmp/mk-a" -name 'acme-job-on-*.timer' | sed 's|.*/||' | tr '\n' ' ')" "acme-job-on-a.timer "
: >"$tmp/mk-a/acme-job-on-b.timer"
out=$(KIT_CONF=$tmp/kit-a.conf KIT_TOP=$tmp/co3 bash "$IT" --apply --platform linux --out "$tmp/mk-a")
has "machine: another machine's leftover timer is removed" "$out" "removed acme-job-on-b.timer: no job on-b"
out=$(KIT_TOP=$tmp/co3 bash "$IT" --print --platform linux)
hasnt "machine: no MACHINE_KEY installs no assigned job" "$out" "on-a: 0 9"

# --- A job paused in its file, `enabled: false`, gets no timer, and loses the one it had (#924).
export KIT_TOP=$tmp/co4
for p in linux macos; do
  d=$tmp/paused-$p; mkdir "$d"
  job_at "$tmp/co4" ops one 'schedule: "0 9 * * *"' 'enabled: true'; job_at "$tmp/co4" ops two 'schedule: "0 9 * * *"'
  timers() { find "$d" -type f | sed 's|.*/||' | grep -E '(one|two)\.(timer|service|plist)$' | sort | tr '\n' ' '; }
  if [[ $p == linux ]]; then two="acme-job-two.service acme-job-two.timer "; both="acme-job-one.service acme-job-one.timer $two"
  else two="acme.job.two.plist "; both="acme.job.one.plist $two"; fi
  bash "$IT" --apply --platform $p --out "$d" >/dev/null
  check "$p: enabled: true and no enabled line both get a timer" "$(timers)" "$both"
  job_at "$tmp/co4" ops one 'schedule: "0 9 * * *"' 'enabled: false'
  out=$(bash "$IT" --apply --platform $p --out "$d"); rc=$?
  check "$p: paused: its timer is removed, the other stays, exit 0" "$rc $(timers)" "0 $two"
  has "$p: paused: says so" "$out" "one: paused (enabled: false), no timer"
  has "$p: paused: the removal says why" "$out" ": job one is paused (enabled: false)"
  bash "$IT" --apply --platform $p --out "$d" --only one >/dev/null
  check "$p: paused: --only installs nothing" "$(timers)" "$two"
done

finish
