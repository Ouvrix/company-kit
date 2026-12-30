#!/bin/bash
# run-job.sh <job-key> [--dry]: run one job, 01-agents/<role>/jobs/<key>/CONTEXT.md, with a fresh
# `claude -p`.
#
# Every machine fact comes from kit.conf. In order, a run:
#  1. stops at an off switch: <state>/jobs/off stops every job, <state>/jobs/off-<key> stops one;
#  2. waits when the disk has under 5 GB free (the medic job is never held, so it can free space);
#  3. takes the job's lock, so one run per job goes at a time;
#  4. reads the job file from the repo's main branch, in the job's own worktree <state>/wt/<key>,
#     so a run never depends on what is checked out or half-edited in the shared clone;
#  4b. stops when the job file says `enabled: false`, and refuses one with no `objective:`, no `proof:`
#     or an `enabled:` that is not true or false (bin/job-lint.sh), before any model;
#  5. runs the job's `check:` command first, with no model. Exit 0 ends the run with no model call.
#     Exit 2 means the check could not read what it counts: the run fails with no model call.
#     When the check's output is the same as at the last run, and that run made no progress, no
#     model starts either (except with --dry): the run logs `skipped: unchanged since <time>`. A run
#     made progress when it passed and moved its proof number or the open count. New output, a run
#     that made progress, or 24 hours since that run, and the model runs again;
#  6. holds the run while the money job (MONEY_JOB) is due today and has not had its turn, when both
#     jobs spend the same shared allowance (`allowance:`); and holds it when the day's usage cap
#     (MAX_MODEL_RUNS_PER_DAY) is reached;
#  7. starts the model with the job's tools, and stops it by PID at the job's timeout;
#  8. reads the job's result line: `<UTC> <key> proof_before=<n> proof_after=<n> pass|fail <why>`.
#     No line means fail. Every run adds one line to <state>/jobs/results.log; its `exit=` is this
#     script's exit code and `model_exit=` is claude's.
# A model run also tells the Board it started and how it ended, with its result line, through
# bin/heartbeat.sh on this machine's token (S11.5). Nothing about the post changes the run: a refused or
# failed one is a line in <state>/logs/heartbeat.log, and a slow one is stopped after KIT_BEAT_SECS (30).
# While the medic runs, this script also sends the machine's heartbeat every 5 minutes: the timer starts no
# second medic meanwhile, so a long pass would leave the machine silent and read Late on the Board (#561).
# --dry does steps 1 to 5, then prints the prompt and settings and starts no model.
# Test seams: KIT_CONF, KIT_FREE_GB, KIT_TIMEOUT_SECS, KIT_POLL, KIT_KILL_WAIT, KIT_BEAT_SECS, KIT_PULSE_SECS.
set -uo pipefail
key=${1:?usage: run-job.sh <job-key> [--dry]}; dry=0; [[ ${2:-} == --dry ]] && dry=1
[[ $key =~ ^[a-z][a-z0-9-]*$ ]] || { echo "run-job: a job key is lower-case letters, digits and hyphens" >&2; exit 2; }
# shellcheck source=../lib/common.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/common.sh"
# shellcheck source=../lib/run-tmp.sh
. "$KIT_DIR/lib/run-tmp.sh"
conf_load || exit 2
J=$STATE_DIR/jobs; mkdir -p "$J/locks" "$J/runs" "$STATE_DIR/logs" "$STATE_DIR/wt" "$STATE_DIR/work"
log() { printf '%s %s %s\n' "$(now_iso)" "$key" "$*" >>"$J/results.log"; }

# 1. Off switches. The file's first line says who turned it off and why.
# The keeper's pause stops the lead loop too: a paused lead is not driven by its loop (#469 fix 4).
switches=("$J/off" "$J/off-$key"); [[ $key == lead-loop ]] && switches+=("$STATE_DIR/keeper/pause")
for f in "${switches[@]}"; do
  [[ -f $f ]] && { log "skipped: $(basename "$f") present ($(head -n 1 "$f" | cut -c1-80))"; exit 0; }
done

# 2. Disk hold, only under 5 GB.
gb=$(free_gb "$STATE_DIR"); [[ $gb =~ ^[0-9]+$ ]] || gb=999
if [[ $key != medic ]] && ((gb < 5)); then log "held: $gb GB free, under 5"; exit 0; fi

# 3. One run per job.
lock=$J/locks/$key
take_lock "$lock" || { log "skipped: run $(cat "$lock/pid" 2>/dev/null) still going"; exit 0; }
pulse=""
trap '[[ -z $pulse ]] || kill -KILL -- "-$pulse" 2>/dev/null; run_tmp_end; rm -rf "$lock"' EXIT
# The medic's check sends the first heartbeat; this sends the next ones for as long as the run lasts,
# whatever step it is in. In its own process group, so the trap stops its sleep and any post with it; a runner
# killed outright leaves it at most one more sleep, because it looks for the runner before each post.
if [[ $key == medic ]] && ((!dry)); then
  set -m
  while sleep "${KIT_PULSE_SECS:-300}" && kill -0 $$ 2>/dev/null; do "$KIT_DIR/bin/heartbeat.sh"; done </dev/null >/dev/null 2>&1 &
  pulse=$!; set +m
fi
# The run's own TMPDIR, removed at its end; a killed run's is removed by the next run (#877).
run_tmp_start "$STATE_DIR/tmp" "$key" || log "warn: this run has no temp folder of its own"

# 4. The job file, from the main branch, in the job's own worktree.
repo=$(cd "$REPO_DIR" 2>/dev/null && pwd -P) || { log "fail: no repo at $REPO_DIR"; exit 1; }
# The kit folder's place in the repo. A job that runs another job (the project manager's --dry of a
# failed job) calls this script from its own worktree, so the place is read from the kit folder's
# own checkout, which must be a checkout of the same repo.
gitdir() { (cd "$1" 2>/dev/null && cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P); }
top=$(git -C "$KIT_DIR" rev-parse --show-toplevel 2>/dev/null) && top=$(cd "$top" && pwd -P)
if [[ -n ${top:-} && $KIT_DIR == "$top"/* && -n $(gitdir "$repo") && $(gitdir "$top") == "$(gitdir "$repo")" ]]; then rel=${KIT_DIR#"$top"/}
else log "fail: the kit folder is not inside $REPO_DIR"; exit 1; fi
# Two jobs can start in the same minute, so the fetch and the worktree set-up wait on a short lock.
n=0
until take_lock "$J/locks/.fetch"; do
  ((++n > 120)) && { log "fail: fetch lock held 2 min"; exit 1; }
  sleep 1
done
git -C "$repo" fetch -q origin "$BRANCH" 2>/dev/null || log "warn: fetch failed, using the last fetched $BRANCH"
wt=$STATE_DIR/wt/$key; ok=1
if [[ ! -e $wt/.git ]]; then
  git -C "$repo" worktree prune
  git -C "$repo" worktree add -q --detach "$wt" "origin/$BRANCH" 2>/dev/null || ok=0
fi
# A job's worktree is its own: anything a previous run left uncommitted is dropped.
if ((ok)); then
  git -C "$wt" reset -q --hard && git -C "$wt" clean -fdq &&
    git -C "$wt" -c advice.detachedHead=false checkout -q --detach "origin/$BRANCH" || ok=0
fi
rm -rf "$J/locks/.fetch"
((ok)) || { log "fail: worktree $wt"; exit 1; }
kit=$wt/$rel
# The kit's scripts read this machine's untracked kit.conf.local through KIT_CONF, which lib/common.sh
# exports. The model reads files in its working folder, this worktree, which holds only main's
# kit.conf (the medic reads MACHINE_ROLE there): copy the machine's file in, and drop the copy once
# the machine's own file is gone.
if [[ ! $KIT_CONF.local -ef $kit/kit.conf.local ]]; then
  rm -f "$kit/kit.conf.local"
  [[ ! -f $KIT_CONF.local ]] || cp "$KIT_CONF.local" "$kit/kit.conf.local" || { log "fail: can't copy kit.conf.local to $kit"; exit 1; }
fi
job=$(job_file "$wt" "$kit" "$key" 2>&1); jrc=$?
((jrc == 2)) && { log "fail: $job"; exit 1; }
[[ -n $job ]] || { log "fail: no job $key on $BRANCH (01-agents/<role>/jobs/$key/CONTEXT.md)"; exit 1; }

# 4b. A job assigned to another machine is refused here (S11.3).
job_machine_ok "$job" || { log "fail: job is assigned to machine $(fm machine "$job"), this is ${MACHINE_KEY:-a machine with no MACHINE_KEY}"; exit 1; }

# A job paused in its file, `enabled: false`, never starts, by timer or by hand (#924). The off switches
# in step 1 come first, so a switch on this machine stops a job whose file says `enabled: true`.
job_paused "$job" && { log "skipped: paused, enabled: false in ${job#"$wt"/} on $BRANCH"; exit 0; }

# 4c. The job record's refusal rule (S11.2): no objective or no proof, no run, and no model.
if ! refused=$("$KIT_DIR/bin/job-lint.sh" "$job" 2>&1); then
  log "refused: $(printf '%s' "$refused" | head -n 1 | cut -c1-200)"; echo "$refused" >&2; exit 1
fi

# 5. The check-first rule: a plain script before any model call.
chk=$(fm check "$job"); checked=""
if [[ -n $chk ]]; then
  checked=$(cd "$kit" && bash -c "$chk" 2>&1); crc=$?
  if ((crc == 0)); then log "check ok, no model run: $(printf '%s' "$checked" | tail -n 1 | cut -c1-200)"; exit 0; fi
  # Exit 2 means the check could not read what it counts (a sign-in, a connector, the work list).
  # A model run can't fix that and would cost a run every time, so the run fails here with the
  # check's last line, which names what is unreachable.
  if ((crc == 2)); then log "fail: check can't run, no model run: $(printf '%s' "$checked" | tail -n 1 | cut -c1-200)"; exit 1; fi
  # The same failing set as last time, after a run that made no progress, needs no new model run:
  # a model that changed nothing at 10:00 changes nothing at 10:20 either. --dry never skips here:
  # it starts no model anyway, and the project manager reads its prompt to diagnose such a job.
  seen=$J/unchanged/$key; sig=$(printf '%s' "$checked" | cksum | awk '{print $1 "-" $2}')
  if ((!dry)) && [[ -f $seen ]]; then
    read -r s_sig s_epoch s_iso <"$seen"
    if [[ $s_sig == "$sig" && $s_epoch =~ ^[0-9]+$ ]] && (($(date +%s) - s_epoch < 86400)); then
      log "skipped: unchanged since $s_iso"; exit 0
    fi
  fi
  log "check failed ($crc), starting the model: $(printf '%s' "$checked" | head -n 3 | tr '\n' ';' | cut -c1-300)"
fi

# 6a. A shared vendor allowance (a daily search limit, a credit pool): a job that spends one says so
# with `allowance: <name>`. MONEY_JOB in kit.conf gets first claim: another job with the same
# allowance is held until the money job has had its turn today (UTC), so a routine job can't spend
# what the money job needs (#464 fix 12). The money job's turn counts as had when it made a model
# run, its check found no work or could not run, or it was skipped as unchanged. The hold never
# applies when the money job is switched off or paused, or its schedule has no run today, so the allowance
# is not lost on those days.
money_claim_open() {
  local sched
  [[ -n $mj && ! -f $J/off-$MONEY_JOB ]] && ! job_paused "$mj" || return 1
  sched=$(fm schedule "$mj")
  [[ -n $sched ]] && cron_runs_today "$sched" || return 1
  ! grep -qE "^$(date -u +%F)T[^ ]* $MONEY_JOB (exit=|check ok|fail: check can't run|skipped: unchanged)" "$J/results.log" 2>/dev/null
}
allow=$(fm allowance "$job" | awk '{print $1}')
mj=""; [[ -n $MONEY_JOB ]] && mj=$(job_file "$wt" "$kit" "$MONEY_JOB" 2>/dev/null)
if ((!dry)) && [[ -n $allow && -n $MONEY_JOB && $key != "$MONEY_JOB" ]] &&
  [[ -n $mj && $(fm allowance "$mj" 2>/dev/null | awk '{print $1}') == "$allow" ]] && money_claim_open; then
  log "held: allowance $allow, $MONEY_JOB has first claim and has not had its turn today"; exit 0
fi

# 6. Usage cap: model runs started today (UTC), job runs and workers both, from the results log.
runs=$(model_runs_today)
if ((!dry && runs >= MAX_MODEL_RUNS_PER_DAY)); then log "held: usage cap, $runs model runs today (cap $MAX_MODEL_RUNS_PER_DAY)"; exit 0; fi

# 7. Settings: the model by job class, the tools from the job file or kit.conf.
case $(fm class "$job" | awk '{print $1}') in
heavy) model=$MODEL_HEAVY ;; lead) model=$MODEL_LEAD ;; *) model=$MODEL_ROUTINE ;;
esac
turns=$(fm max_turns "$job" | grep -oE '^[0-9]+'); [[ -n $turns ]] || turns=80
mins=$(fm timeout "$job" | grep -oE '^[0-9]+'); [[ -n $mins ]] || mins=45
limit=${KIT_TIMEOUT_SECS:-$((mins * 60))}
tools=$(fm tools "$job"); [[ -n $tools ]] || tools=$ALLOWED_TOOLS
read -r -a tool_list <<<"$tools"
deny_list=(); [[ -n $DENIED_TOOLS ]] && read -r -a deny_list <<<"$DENIED_TOOLS"
# owner: is the coworker's key on the Board, so runs are reported under it; role: is the name the run works as.
owner=$(fm owner "$job"); [[ -n $owner ]] || owner=worker
role=$(fm role "$job"); [[ -n $role ]] || role=$owner
run=$J/runs/$key-$(date -u +%Y%m%dT%H%M%SZ); mkdir -p "$run"
res=$STATE_DIR/logs/$key.result; touch "$res"
before=$(wc -l <"$res")

prompt="You are the $role on $LEAD_NAME's team, the AI coworkers of $CLIENT_SLUG, running the scheduled job \"$key\" at $(now_iso). Nobody is watching this run.
Do the job: follow the steps in $job in order. Decide and act; report what you did. If a sign-in or a tool is refused, write that on the work-list item and carry on with the next item.
Your working folder is the kit folder, $kit. The run-state folder is $STATE_DIR. The Director of the AI, who accepts work, is $DIRECTOR. The lead is $LEAD_NAME. Teams: ${TEAMS:-one team, the whole list}. At most $MAX_WORKERS workers at once.
Reach the work list only through bin/worklist (run \`bin/worklist help\` for its commands), so the job works whatever tool the client keeps its list in.
Change files in the repo only in a git worktree under $STATE_DIR/work/, on a branch, and land the change through a pull request, so the Director can review it and undo it.
Keep every token, password and key where it is stored: hand it to the tool that needs it, and keep it out of every message, comment, file and command output.
Read the time from \`date -u\`.
Before you stop, append exactly one line to $res:
<UTC time> $key proof_before=<n> proof_after=<n> pass|fail <reason in a few words>
The job file's fail_when line says when the run is a fail. Sign anything you post as \"$role, $LEAD_NAME's team\"."
[[ -n $checked ]] && prompt="$prompt

The job's check script (\`$chk\`) ran first and found work. Its output:
$checked"

if ((dry)); then
  log "dry: model=$model turns=$turns timeout=${mins}m tools=$tools"
  printf 'model: %s\nmax turns: %s\ntimeout: %s minutes\ntools: %s\ndenied tools: %s\n\n%s\n' "$model" "$turns" "$mins" "$tools" "${DENIED_TOOLS:-none}" "$prompt"
  exit 0
fi

# The open count is read before and after every model run and logged beside the result.
open_count() { local o; o=$(cd "$kit" && bin/worklist open-count 2>/dev/null | sed -n 's/^open: //p'); echo "${o:-?}"; }
open_before=$(open_count)

# honcho_env: the company's own Honcho key (HONCHO_KEY_FILE in kit.conf) goes to the memory-pass job and
# to no other (#871). It runs in the model's own subshell, so the key is never an argument or a log line.
# A timer's environment can name another workspace and peer, so memory-pass gets both set, with or
# without a key file. The peer is always the lead's name: the job looks a note up under the peer it was
# filed under, by hand or on the timer. HONCHO_API_KEY is what the plugin reads; HONCHO_TENANT and
# HONCHO_<WORKSPACE>_API_KEY are what a build that serves several companies reads. Any other job loses
# the company's variable, and HONCHO_API_KEY too when it holds the company's key.
honcho_env() {
  local var k="" held
  [[ -n $HONCHO_WORKSPACE ]] || return 0
  var=HONCHO_$(printf '%s' "$HONCHO_WORKSPACE" | tr '[:lower:]' '[:upper:]' | tr -c 'A-Z0-9' _)_API_KEY
  held=${!var:-}
  unset "$var"
  [[ -z $HONCHO_KEY_FILE ]] || k=$(tr -d '[:space:]' 2>/dev/null <"$HONCHO_KEY_FILE")
  if [[ $key != memory-pass ]]; then
    [[ -n ${HONCHO_API_KEY:-} && (${HONCHO_API_KEY} == "$k" || ${HONCHO_API_KEY} == "$held") ]] && unset HONCHO_API_KEY
    return 0
  fi
  export HONCHO_WORKSPACE HONCHO_TENANT=$HONCHO_WORKSPACE
  HONCHO_PEER_NAME=$(printf '%s' "$LEAD_NAME" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9' -); export HONCHO_PEER_NAME
  [[ -n $HONCHO_KEY_FILE ]] || return 0 # the plugin's own sign-in
  unset HONCHO_API_KEY
  [[ -n $k ]] || { log "warn: no Honcho key in $HONCHO_KEY_FILE, notes about people will wait"; return 0; }
  export HONCHO_API_KEY="$k" "$var=$k"
}

# beat <heartbeat.sh arguments>: post in the background, in its own process group so a token lookup that
# hangs is stopped with it. beat_wait: give it until KIT_BEAT_SECS after its start, then stop it.
bpid="" bwhat=""
beat() {
  bwhat=${1#--}
  set -m; "$KIT_DIR/bin/heartbeat.sh" "$@" </dev/null >/dev/null 2>&1 & bpid=$!; set +m
  bstart=$(date +%s)
}
beat_wait() {
  [[ -n $bpid ]] || return 0
  while kill -0 "$bpid" 2>/dev/null; do
    if (($(date +%s) - bstart >= ${KIT_BEAT_SECS:-30})); then
      kill -KILL -- "-$bpid" 2>/dev/null
      printf '%s fail: %s %s stopped after %ss\n' "$(now_iso)" "$bwhat" "$key" "${KIT_BEAT_SECS:-30}" >>"$STATE_DIR/logs/heartbeat.log"
      break
    fi
    sleep 0.2
  done
  wait "$bpid" 2>/dev/null; bpid=""
  return 0
}

# A permission rule writes an absolute path with //: with one slash it is relative to the project and
# blocks nothing (#875). No job's model reads ~/.ssh, <state>/secrets or the key file.
[[ $HONCHO_KEY_FILE != /* ]] || deny_list+=("Read(/$HONCHO_KEY_FILE)")

cd "$kit" || exit 1
CLAUDE_CONFIG_DIR=$(seat_dir "$(job_seat "$key")") # the seat this job runs on (#600)
[[ -n $CLAUDE_CONFIG_DIR ]] && export CLAUDE_CONFIG_DIR
beat --job-start "$owner" "$key"
(honcho_env; exec env -u GH_TOKEN -u GITHUB_TOKEN -u OP_SERVICE_ACCOUNT_TOKEN -u CLAUDECODE \
  "$CLAUDE_BIN" -p "$prompt" --model "$model" --max-turns "$turns" --output-format text \
  --allowedTools "${tool_list[@]}" \
  --disallowedTools "Read(/$HOME/.ssh/**)" "Read(/$STATE_DIR/secrets/**)" "Bash(pkill:*)" "Bash(killall:*)" ScheduleWakeup CronCreate ${deny_list[@]+"${deny_list[@]}"}) \
  </dev/null >"$run/out.txt" 2>"$run/err.txt" &
cpid=$!; run_tmp_own "$cpid"; printf '%s\n' "$cpid" >"$lock/claude.pid"; start=$(date +%s)
while kill -0 "$cpid" 2>/dev/null; do
  if (($(date +%s) - start > limit)); then
    log "watchdog: stopping pid $cpid after ${limit}s"
    kill -TERM "$cpid" 2>/dev/null; sleep "${KIT_KILL_WAIT:-10}"; kill -KILL "$cpid" 2>/dev/null
    break
  fi
  sleep "${KIT_POLL:-5}"
done
rc=0; wait "$cpid" || rc=$?

# 8. The result line decides pass or fail.
after=$(wc -l <"$res")
if ((after > before)); then line=$(tail -n 1 "$res"); else line="no result line written: fail"; fi
passed=0; [[ $rc == 0 && ($line == *" pass "* || $line == *" pass") ]] && passed=1
# exit= is this runner's own exit code, the one the timer sees; model_exit= is claude's (#464 fix 9).
open_after=$(open_count)
log "exit=$((1 - passed)) model_exit=$rc secs=$(($(date +%s) - start)) open=$open_before->$open_after run=$run :: $line"
# Progress: a pass that moved its proof number or the open count. A pass with neither moved changed
# nothing, like a fail, so the same check output skips the model next time (#467 fix 19).
pb=$(sed -n 's/.* proof_before=\([0-9][0-9]*\) .*/\1/p' <<<"$line"); pa=$(sed -n 's/.* proof_after=\([0-9][0-9]*\) .*/\1/p' <<<"$line")
progress=$passed
((passed)) && [[ -n $pb && $pb == "$pa" && $open_before == "$open_after" ]] && progress=0
# Remember the check's output of a run that made no progress, so the same output skips the model.
if [[ -n ${sig:-} ]] && ((!progress)); then
  mkdir -p "$J/unchanged"; printf '%s %s %s\n' "$sig" "$(date +%s)" "$(now_iso)" >"$J/unchanged/$key"
else rm -f "$J/unchanged/$key"; fi
# The Board hears last, when everything local is written. The start's post goes first, so they land in order.
beat_wait
sent=""; ((after > before)) && sent=$line
if ((passed)); then beat --job-end "$owner" "$key" ok "$sent"; else beat --job-end "$owner" "$key" fail "$sent"; fi
beat_wait
((passed))
