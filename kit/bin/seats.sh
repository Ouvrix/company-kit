#!/bin/bash
# seats.sh: the lead's duty to manage its company's Claude processes, scheduled jobs and seats (#600).
#   seats.sh list                    every Claude process (PID, seat, age, idle time, owner) and
#                                    every scheduled job with its seat; also timers outside the kit
#                                    that start claude (crontab, launchd)
#   seats.sh reap [--hours N]        stop each Claude process idle over N hours (default 24) that no
#                                    job, worker or keeper owns; one line each in logs/seats.log and
#                                    for-director.md
#   seats.sh room <seat> <percent>   record the room left on a seat (primary or backup), 0 to 100,
#                                    as read from the seat's usage screen
#   seats.sh balance                 move every scheduled job to the seat with the most room, when it
#                                    leads by 20 points or more; the other seat stays as backup
#   seats.sh move <key> <seat>       run one job on the primary or the backup seat
#   seats.sh check                   reap, then list: the check of the seat-pass job. Exit 1 always,
#                                    so the model run reports and balances every day
# A process is owned when it is the lead's session (the keeper's tmux pane), the PID in a job's lock,
# or a worker's PID in <state>/workers, or a process any of those started. The process that runs this script, and its parents, are never
# stopped. Idle time is the age of the newest transcript for the process's folder under its seat's
# projects/ folder, or its age when it has none.
# Test seams: KIT_CONF, KIT_TMUX, KIT_IDLE_SECS (the idle limit, in seconds), KIT_CLAUDE_PIDS (look only at these PIDs), KIT_SEAT_DIR (a file per PID holding its seat folder), KIT_CRONTAB, KIT_LAUNCH_DIR.
set -uo pipefail
# shellcheck source=../lib/common.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/common.sh"
conf_load || exit 2
J=$STATE_DIR/jobs; W=$STATE_DIR/workers; S=$STATE_DIR/seats; tm=${KIT_TMUX:-tmux}
mkdir -p "$J" "$S" "$STATE_DIR/logs"; unset TMUX
cbase=$(basename "$CLAUDE_BIN")
log() { printf '%s %s\n' "$(now_iso)" "$*" >>"$STATE_DIR/logs/seats.log"; }
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }

# etime_secs <[[dd-]hh:]mm:ss>
etime_secs() {
  local t=$1 d=0 h=0 m s
  [[ $t == *-* ]] && { d=${t%%-*}; t=${t#*-}; }
  IFS=: read -r a b c <<<"$t"
  if [[ -n ${c:-} ]]; then h=$a m=$b s=$c; else m=$a s=$b; fi
  echo $((10#$d * 86400 + 10#$h * 3600 + 10#$m * 60 + 10#$s))
}

# claude_procs: "pid etime-seconds" for each process that is the claude program.
claude_procs() {
  ps -axo pid=,etime=,command= 2>/dev/null | while read -r pid et cmd; do
    w1=${cmd%% *}; rest=${cmd#* }; w2=${rest%% *}
    [[ $pid != "$$" ]] || continue
    [[ -z ${KIT_CLAUDE_PIDS:-} || " $KIT_CLAUDE_PIDS " == *" $pid "* ]] || continue
    if [[ ${w1##*/} == "$cbase" || ( ${w1##*/} == node && ${w2##*/} == "$cbase" ) ]]; then
      echo "$pid $(etime_secs "$et")"
    fi
  done
}

# proc_seat <pid>: primary, backup, other:<folder>, or unknown when the process's environment can't
# be read (macOS hides some). An unknown seat is listed, never stopped: it may be a person's own session.
proc_seat() {
  local dir env
  if [[ -n ${KIT_SEAT_DIR:-} ]]; then # a test seam: macOS hides a system program's environment
    [[ -f $KIT_SEAT_DIR/$1 ]] || { echo unknown; return; }
    dir=$(cat "$KIT_SEAT_DIR/$1" 2>/dev/null)
  else
    env=$(ps eww -p "$1" 2>/dev/null | tail -n +2 | tr ' ' '\n')
    grep -qE '^(PATH|HOME)=' <<<"$env" || { echo unknown; return; }
    dir=$(sed -n 's/^CLAUDE_CONFIG_DIR=//p' <<<"$env" | head -n 1)
  fi
  if [[ $dir == "$CLAUDE_CONFIG_DIR" ]]; then echo primary
  elif [[ -n $CLAUDE_CONFIG_DIR_BACKUP && $dir == "$CLAUDE_CONFIG_DIR_BACKUP" ]]; then echo backup
  else echo "other:$dir"; fi
}

proc_idle() { # pid etime-secs seat: seconds since the last transcript write, else the age
  local seat=$3 dir cwd folder newest f m=0 utf=en_US.UTF-8
  case $seat in primary) dir=$CLAUDE_CONFIG_DIR ;; backup) dir=$CLAUDE_CONFIG_DIR_BACKUP ;; unknown) dir= ;; *) dir=${seat#other:} ;; esac
  [[ -n $dir ]] || dir=$HOME/.claude
  # A timer has no locale: lsof then prints an accent as \xc3\xa9 and sed counts it as two characters.
  [[ $(kit_platform) == linux ]] && utf=C.UTF-8
  cwd=$(LC_ALL=$utf lsof -a -p "$1" -d cwd -Fn 2>/dev/null | LC_ALL=$utf sed -n 's/^n//p' | head -n 1)
  if [[ -n $cwd ]]; then
    # shellcheck disable=SC2001 # bash 3.2's own substitution keeps accented letters; sed turns them into -
    folder=$(LC_ALL=$utf sed 's|[^A-Za-z0-9]|-|g' <<<"$cwd")
    for f in "$dir/projects/$folder"/*.jsonl; do
      [[ -f $f ]] || continue
      newest=$(mtime "$f"); [[ $newest =~ ^[0-9]+$ ]] && ((newest > m)) && m=$newest
    done
  fi
  if ((m > 0)); then echo $(($(date +%s) - m)); else echo "$2"; fi
}

# owners: "pid owner" lines for the lead, each job and each worker.
owners() {
  local p f k pid
  for p in $("$tm" list-panes -t "=${LEAD_SESSION:-$CLIENT_SLUG-lead}" -F '#{pane_pid}' 2>/dev/null); do echo "$p lead"; done
  for f in "$J"/locks/*/claude.pid; do
    [[ -f $f ]] || continue; k=$(basename "$(dirname "$f")"); echo "$(head -n 1 "$f") job:$k"
  done
  for f in "$W"/*.pid; do
    [[ -f $f ]] || continue; read -r pid _ <"$f"; echo "$pid worker:$(basename "$f" .pid)"
  done
}

ancestors() { local p=$$; while [[ $p =~ ^[0-9]+$ ]] && ((p > 1)); do echo "$p"; p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' '); done; }

limit_secs() { echo "${KIT_IDLE_SECS:-$((${hours:-24} * 3600))}"; }

# rows: one line per Claude process: pid seat age idle owner. Sets nothing; callers read the lines.
rows() {
  local own anc pid age seat idle who
  own=$(owners); anc=$(ancestors)
  while read -r pid age; do
    [[ -n $pid ]] || continue
    seat=$(proc_seat "$pid"); idle=$(proc_idle "$pid" "$age" "$seat")
    who=$(awk -v p="$pid" '$1 == p { print $2; exit }' <<<"$own")
    # a process started by an owned one (the lead's claude under its shell, a nested claude -p) is owned too
    pp=$pid
    while [[ -z $who && $pp =~ ^[0-9]+$ ]] && ((pp > 1)); do
      pp=$(ps -o ppid= -p "$pp" 2>/dev/null | tr -d ' ')
      who=$(awk -v p="$pp" '$1 == p { print $2; exit }' <<<"$own")
    done
    [[ -n $who ]] || { grep -qx "$pid" <<<"$anc" && who=self; }
    echo "$pid $seat $age $idle ${who:-none}"
  done < <(claude_procs)
}

cmd_list() {
  local pid seat age idle who f k sched off line
  echo "claude processes:"
  local n=0
  while read -r pid seat age idle who; do
    [[ -n $pid ]] || continue; n=$((n + 1))
    printf 'process %s seat=%s age=%sh idle=%sh owner=%s\n' "$pid" "$seat" "$((age / 3600))" "$((idle / 3600))" "$who"
  done < <(rows)
  ((n)) || echo "  none"
  echo "scheduled jobs:"
  n=0
  while IFS= read -r f; do
    k=$(fm key "$f"); sched=$(fm schedule "$f"); [[ -n $k && -n $sched ]] || continue; n=$((n + 1))
    off=on; [[ -f $J/off-$k || -f $J/off ]] || job_paused "$f" && off=off
    printf 'job %s schedule="%s" seat=%s %s\n' "$k" "$sched" "$(job_seat "$k")" "$off"
  done < <(job_files "$(kit_top)" "$KIT_DIR")
  ((n)) || echo "  none"
  echo "timers outside the kit that start $cbase:"
  n=0
  while IFS= read -r line; do echo "  cron: $line"; n=$((n + 1)); done < <(${KIT_CRONTAB:-crontab} -l 2>/dev/null | grep -v '^#' | grep -F "$cbase")
  for f in "${KIT_LAUNCH_DIR:-$HOME/Library/LaunchAgents}"/*.plist; do
    [[ -f $f ]] || continue
    case $(basename "$f") in "$CLIENT_SLUG".*) continue ;; esac
    grep -qF "$cbase" "$f" && { echo "  launchd: $f"; n=$((n + 1)); }
  done
  ((n)) || echo "  none"
  echo "seats: primary=${CLAUDE_CONFIG_DIR:-default} backup=${CLAUDE_CONFIG_DIR_BACKUP:-none}"
  for k in primary backup; do
    [[ -f $S/room-$k ]] && echo "room: $k $(cat "$S/room-$k")"
  done
}

cmd_reap() {
  local pid seat age idle who lim stopped=0
  lim=$(limit_secs)
  while read -r pid seat age idle who; do
    [[ -n $pid && $who == none ]] || continue
    [[ $seat == primary || $seat == backup ]] || continue # another kit's seat, or an unreadable one: list it, never stop it
    ((idle > lim)) || continue
    kill "$pid" 2>/dev/null || continue
    stopped=$((stopped + 1))
    printf 'stopped: pid %s seat=%s idle=%sh: no job, worker or keeper owns it\n' "$pid" "$seat" "$((idle / 3600))"
    log "stopped pid $pid seat=$seat idle=${idle}s age=${age}s"
    printf -- '- %s seats: stopped idle Claude session pid %s on the %s seat (idle %sh, no owner)\n' \
      "$(date '+%Y-%m-%d %H:%M %Z')" "$pid" "$seat" "$((idle / 3600))" >>"$STATE_DIR/for-director.md"
  done < <(rows)
  echo "stopped: $stopped"
}

cmd_move() {
  local key=${1:-} seat=${2:-}
  [[ $seat == primary || $seat == backup ]] || { echo "seats: the seat is primary or backup" >&2; return 2; }
  [[ $seat == backup && -z $CLAUDE_CONFIG_DIR_BACKUP ]] && { echo "seats: no CLAUDE_CONFIG_DIR_BACKUP in kit.conf" >&2; return 1; }
  [[ -n $(job_file "$(kit_top)" "$KIT_DIR" "$key" 2>/dev/null) ]] || { echo "seats: no job $key" >&2; return 1; }
  [[ $(job_seat "$key") == "$seat" ]] && { echo "unchanged: $key stays on $seat"; return 0; }
  echo "$seat" >"$J/seat-$key"; log "moved job $key to $seat"
  echo "moved: $key to $seat"
}

cmd_room() {
  local seat=${1:-} pct=${2:-}
  if ! { [[ $seat == primary || $seat == backup ]] && [[ $pct =~ ^[0-9]+$ ]] && ((pct <= 100)); }; then
    echo "usage: seats.sh room <primary|backup> <0-100>" >&2; return 2
  fi
  echo "$pct% at $(now_iso)" >"$S/room-$seat"; echo "room: $seat $pct%"
}

cmd_balance() {
  local p b best f k moved=0
  [[ -n $CLAUDE_CONFIG_DIR_BACKUP ]] || { echo "balance: one seat only, nothing to move"; return 0; }
  p=$(sed 's/%.*//' "$S/room-primary" 2>/dev/null); b=$(sed 's/%.*//' "$S/room-backup" 2>/dev/null)
  [[ $p =~ ^[0-9]+$ && $b =~ ^[0-9]+$ ]] || { echo "balance: record both rooms first (seats.sh room <seat> <percent>)"; return 0; }
  if ((p - b >= 20)); then best=primary; elif ((b - p >= 20)); then best=backup
  else echo "balance: rooms are $p% and $b%, within 20 points; nothing moved"; return 0; fi
  while IFS= read -r f; do
    k=$(fm key "$f"); [[ -n $k && -n $(fm schedule "$f") ]] || continue
    [[ $(job_seat "$k") == "$best" ]] && continue
    cmd_move "$k" "$best" && moved=$((moved + 1))
  done < <(job_files "$(kit_top)" "$KIT_DIR")
  echo "balance: rooms are primary $p%, backup $b%; $moved job(s) now on $best. The lead's own session stays where it is."
}

mode=${1:-}; shift || true
hours=24
case $mode in
list) cmd_list ;;
reap) [[ ${1:-} == --hours ]] && { hours=${2:?--hours needs a number}; [[ $hours =~ ^[0-9]+$ ]] || { echo "seats: --hours is a whole number" >&2; exit 2; }; }; cmd_reap ;;
move) cmd_move "$@" ;;
room) cmd_room "$@" ;;
balance) cmd_balance ;;
check) cmd_reap; echo; cmd_list; exit 1 ;;
*) sed -n '2,22p' "$0" >&2; exit 2 ;;
esac
