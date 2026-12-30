#!/bin/bash
# workers.sh: the lead loop's closing workers, as processes that outlive the lead's run (#464 fix 18).
# A worker started with the Agent tool dies when the run that started it ends, and a count of
# workers by a name pattern once said 4 when there were 0. So each worker here is its own detached
# `claude -p`, its PID is recorded in <state>/workers/<name>.pid, and only those PIDs are counted.
#   workers.sh start <name> <brief-file> [routine|heavy] [--seat primary|backup] [--dir <folder>]
#                                          start one worker on the brief, on MODEL_HEAVY unless
#                                          `routine` says MODEL_ROUTINE; refused at MAX_WORKERS or
#                                          when MAX_MODEL_RUNS_PER_DAY is reached. --seat runs it on
#                                          kit.conf's backup seat (default primary); --dir runs it
#                                          in that folder, such as a git worktree (default the kit)
#   workers.sh stop <name>                 stop one worker and what it started
#   workers.sh stop-late                   stop every worker past WORKER_TIMEOUT (count does it too)
#   workers.sh count                       `workers: <n>`, the live recorded PIDs
#   workers.sh list                        one line per live worker: name, PID, start time, log
#   workers.sh show <name>                 `running` or `finished`, then the end of its log
# A worker's output goes to <state>/workers/<name>.log. A PID whose process has ended is dropped.
# Each start is one model run: it adds `<UTC> worker-<name> model-run pid <n>` to
# <state>/jobs/results.log, which the job runner's daily cap counts too (#472). The PID file holds
# `<pid> <UTC start> <epoch start>`. Every count, list and start first stops, by its PID, each worker
# running longer than WORKER_TIMEOUT (kit.conf, default 90m), with one line in for-director.md.
# Exit 0 on success, 1 when refused or unknown, 2 on a usage or config error.
# Test seams: KIT_CONF.
set -uo pipefail
# shellcheck source=../lib/common.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/common.sh"
# shellcheck source=../lib/run-tmp.sh
. "$KIT_DIR/lib/run-tmp.sh"
conf_load || exit 2
W=$STATE_DIR/workers; J=$STATE_DIR/jobs; mkdir -p "$W" "$J"
limit=$((${WORKER_TIMEOUT%m} * 60))
log() { printf '%s %s\n' "$(now_iso)" "$*" >>"$J/results.log"; }

# alive <name>: the recorded PID is running and is still the worker we started (not a reused PID).
alive() {
  local pid _ f=$W/$1.pid
  [[ -r $f ]] || return 1
  read -r pid _ <"$f"
  [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null &&
    ps -p "$pid" -o command= 2>/dev/null | grep -qF -- "$(basename "$CLAUDE_BIN")"
}
# stop_late: stop each live worker that has run past WORKER_TIMEOUT. A PID file without a start
# epoch (written before #472) is left alone.
stop_late() {
  local f n pid started since mins
  for f in "$W"/*.pid; do
    [[ -e $f ]] || continue
    n=$(basename "$f" .pid)
    alive "$n" || continue
    read -r pid started since _ <"$f"
    [[ $since =~ ^[0-9]+$ ]] || continue
    (($(date +%s) - since > limit)) || continue
    kill "$pid" 2>/dev/null
    rm -f "$f"
    mins=$((($(date +%s) - since) / 60))
    log "worker-$n stopped: past WORKER_TIMEOUT $WORKER_TIMEOUT, pid $pid ran ${mins}m"
    printf '%s  Worker %s (pid %s) was stopped after %s minutes, past the %s limit (WORKER_TIMEOUT). Its log: %s\n' \
      "$(date '+%Y-%m-%d %H:%M %Z')" "$n" "$pid" "$mins" "$WORKER_TIMEOUT" "$W/$n.log" >>"$STATE_DIR/for-director.md"
    echo "stopped: $n pid $pid, past $WORKER_TIMEOUT"
  done
}
# killtree <pid>: end the process and everything it started, children first.
killtree() { local c; for c in $(pgrep -P "$1" 2>/dev/null); do killtree "$c"; done; kill "$1" 2>/dev/null; }
live_names() {
  local f n
  for f in "$W"/*.pid; do
    [[ -e $f ]] || continue
    n=$(basename "$f" .pid)
    if alive "$n"; then echo "$n"; else rm -f "$f"; fi
  done
}

cmd=${1:-}; shift || true
case $cmd in
start)
  usage="usage: workers.sh start <name> <brief-file> [routine|heavy] [--seat primary|backup] [--dir <folder>]"
  name=${1:-} brief=${2:-} class=heavy seat=primary dir=$KIT_DIR
  shift 2 2>/dev/null || { echo "$usage" >&2; exit 2; }
  while (($#)); do
    case $1 in
    routine | heavy) class=$1 ;;
    --seat) seat=${2:-}; shift ;;
    --dir) dir=${2:-}; shift ;;
    *) echo "$usage" >&2; exit 2 ;;
    esac
    shift
  done
  [[ $name =~ ^[A-Za-z0-9._-]+$ && -r $brief && ($seat == primary || $seat == backup) && -d $dir ]] ||
    { echo "$usage" >&2; exit 2; }
  if [[ $seat == backup && -z $CLAUDE_CONFIG_DIR_BACKUP ]]; then echo "refused: kit.conf names no backup seat (CLAUDE_CONFIG_DIR_BACKUP)" >&2; exit 1; fi
  # Read the brief here, before the cd below, so a relative path still works.
  text=$(cat "$brief"); [[ -n $text ]] || { echo "refused: the brief $brief is empty" >&2; exit 1; }
  model=$MODEL_HEAVY; [[ $class == routine ]] && model=$MODEL_ROUTINE
  pause=$STATE_DIR/keeper/pause
  if [[ -e $pause ]]; then echo "refused: the lead is paused ($(head -n 1 "$pause" | cut -c1-80))" >&2; exit 1; fi
  stop_late >&2
  n=$(live_names | grep -c .)
  if alive "$name"; then echo "refused: worker $name is still running" >&2; exit 1; fi
  if ((n >= MAX_WORKERS)); then echo "refused: $n workers running, the most is $MAX_WORKERS" >&2; exit 1; fi
  runs=$(model_runs_today)
  if ((runs >= MAX_MODEL_RUNS_PER_DAY)); then
    log "worker-$name held: usage cap, $runs model runs today (cap $MAX_MODEL_RUNS_PER_DAY)"
    echo "refused: usage cap, $runs model runs today (cap $MAX_MODEL_RUNS_PER_DAY)" >&2; exit 1
  fi
  tool_list=(); read -r -a tool_list <<<"$ALLOWED_TOOLS"
  deny_list=(); [[ -n $DENIED_TOOLS ]] && read -r -a deny_list <<<"$DENIED_TOOLS"
  CLAUDE_CONFIG_DIR=$(seat_dir "$seat")
  [[ -n $CLAUDE_CONFIG_DIR ]] && export CLAUDE_CONFIG_DIR
  cd "$dir" || exit 2
  # Its own TMPDIR, because it outlives the run that starts it; the next run or worker to start after
  # it ends removes the folder (#877).
  run_tmp_start "$STATE_DIR/tmp" "worker-$name" || log "worker-$name warn: no temp folder of its own"
  # nohup and a closed stdin: the worker ignores the hangup sent when the lead's run ends.
  nohup env -u GH_TOKEN -u GITHUB_TOKEN -u OP_SERVICE_ACCOUNT_TOKEN -u CLAUDECODE \
    "$CLAUDE_BIN" -p "$text" --model "$model" --max-turns 60 --output-format text \
    --allowedTools "${tool_list[@]}" \
    --disallowedTools "Read(/$HOME/.ssh/**)" "Read(/$STATE_DIR/secrets/**)" "Bash(pkill:*)" "Bash(killall:*)" ScheduleWakeup CronCreate ${deny_list[@]+"${deny_list[@]}"} \
    </dev/null >"$W/$name.log" 2>&1 &
  pid=$!; run_tmp_own "$pid"; disown "$pid" 2>/dev/null
  printf '%s %s %s\n' "$pid" "$(now_iso)" "$(date +%s)" >"$W/$name.pid"
  log "worker-$name model-run pid $pid model $model seat $seat"
  echo "started: $name pid $pid seat $seat" ;;
stop)
  name=${1:-}
  [[ $name =~ ^[A-Za-z0-9._-]+$ ]] || { echo "usage: workers.sh stop <name>" >&2; exit 2; }
  if alive "$name"; then
    read -r pid _ <"$W/$name.pid"
    killtree "$pid"; rm -f "$W/$name.pid"
    log "worker-$name stopped by the lead, pid $pid"
    echo "stopped: $name"
  else echo "not running: $name"; fi ;;
count) stop_late >&2; echo "workers: $(live_names | grep -c .)" ;;
stop-late) stop_late ;;
list)
  stop_late >&2
  live_names | while read -r n; do
    read -r pid started _ <"$W/$n.pid"; echo "$n pid $pid since $started log $W/$n.log"
  done ;;
show)
  name=${1:?usage: workers.sh show <name>}
  [[ -e $W/$name.pid || -e $W/$name.log ]] || { echo "unknown worker: $name" >&2; exit 1; }
  if alive "$name"; then echo running; else rm -f "$W/$name.pid"; echo finished; fi
  tail -n 40 "$W/$name.log" 2>/dev/null ;;
*) echo "usage: workers.sh start <name> <brief-file> [routine|heavy] [--seat primary|backup] [--dir <folder>] | stop <name> | count | list | show <name> | stop-late" >&2; exit 2 ;;
esac
