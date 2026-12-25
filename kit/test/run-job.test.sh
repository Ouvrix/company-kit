#!/bin/bash
# Tests for bin/run-job.sh with a fake claude, a fake gh and small test jobs.
# Run: bash test/run-job.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"

# A client repo with the kit in kit/, pushed to a local bare origin.
mkdir -p "$tmp/repo/kit" "$tmp/fake"
cp -R "$kit_src/bin" "$kit_src/lib" "$kit_src/adapters" "$tmp/repo/kit/"
job() { job_at "$tmp/repo" tester "$@"; } # key, then front-matter lines, in 01-agents/tester/jobs/
mkdir "$tmp/repo/kit/jobs"
job t-ok 'check: "echo all quiet; exit 0"'
job t-work 'check: "echo 3 items wait; exit 1"' 'class: heavy' 'max_turns: 7' 'timeout: "1m"' 'tools: "Bash mcp__special"'
job t-plain 'class: routine'
job medic 'class: routine'
job lead-loop 'class: routine'
job t-money 'allowance: apollo-search' 'schedule: "0 9 * * *"'
job t-weekday 'allowance: apollo-search' 'schedule: "0 9 * * 1-5"'
job t-quiet 'allowance: apollo-search' 'schedule: "0 9 * * *"' 'check: "echo nothing to do; exit 0"'
job t-switched 'allowance: apollo-search' 'schedule: "0 9 * * *"'
job t-unscheduled 'allowance: apollo-search'
job t-spend 'allowance: apollo-search'
job t-mine 'machine: box-a'
job t-theirs 'machine: box-b'
job t-other 'allowance: some-other-pool'
# S11.2: a job with no objective or no proof is refused (job_at writes both, so these write their own).
mkdir -p "$tmp/repo/01-agents/tester/jobs/t-noobj" "$tmp/repo/01-agents/tester/jobs/t-noproof"
printf -- '---\nkey: t-noobj\nowner: tester\nproof: p\ncheck: "echo x; exit 1"\n---\nSteps.\n' >"$tmp/repo/01-agents/tester/jobs/t-noobj/CONTEXT.md"
printf -- '---\nkey: t-noproof\nowner: tester\nobjective: o\ncheck: "echo x; exit 1"\n---\nSteps.\n' >"$tmp/repo/01-agents/tester/jobs/t-noproof/CONTEXT.md"
# shellcheck disable=SC2016 # $SAME_OUT is expanded by the job's shell, not here
job t-same 'check: "cat $SAME_OUT; exit 1"'
# The old home, kit/jobs/<key>.md, still runs while client repos move (#508). A second role with a
# job of the same key makes that key fail.
printf -- '---\nkey: t-legacy\nowner: tester\nobjective: o\nproof: p\n---\nSteps for t-legacy.\n' >"$tmp/repo/kit/jobs/t-legacy.md"
printf -- '---\nkey: t-plain\nowner: tester\n---\nOld steps for t-plain.\n' >"$tmp/repo/kit/jobs/t-plain.md"
job_at "$tmp/repo" one t-twice; job_at "$tmp/repo" two t-twice
git init -q --bare "$tmp/origin.git"
git -C "$tmp/repo" init -q
git -C "$tmp/repo" checkout -q -b main
git -C "$tmp/repo" add -A
git -C "$tmp/repo" -c user.name=test -c user.email=test@example.com commit -q -m "kit"
git -C "$tmp/repo" remote add origin "$tmp/origin.git"
git -C "$tmp/repo" push -q origin main

# kit.conf is left uncommitted on purpose: a run must still find it from its worktree.
export KIT_CONF=$tmp/repo/kit/kit.conf
write_conf "$KIT_CONF"
S=$tmp/state; LOG=$S/jobs/results.log; RUN=$tmp/repo/kit/bin/run-job.sh

# Fake claude: records its arguments and folder, can sleep, can write the job's result line.
cat >"$tmp/fake/claude" <<'F'
#!/bin/bash
echo run >>"$FAKE/calls"
printf '%s\n' "$@" >"$FAKE/args"
echo $$ >"$FAKE/pid"
pwd -P >"$FAKE/cwd"
if [[ -n ${GH_TOKEN:-} ]]; then echo present >"$FAKE/gh-token"; else echo absent >"$FAKE/gh-token"; fi
[[ -n ${FAKE_SLEEP:-} ]] && exec sleep "$FAKE_SLEEP"
[[ -n ${FAKE_RESULT:-} ]] && echo "$FAKE_RESULT" >>"$FAKE_RES"
exit "${FAKE_EXIT:-0}"
F
# Fake gh: the work list has 7 open items.
printf '#!/bin/bash\necho 7\n' >"$tmp/fake/gh"
chmod +x "$tmp/fake/claude" "$tmp/fake/gh"
export FAKE=$tmp/fake GH=$tmp/fake/gh
export KIT_POLL=1 # the runner looks at the model's process every second, so the tests run fast
calls() { if [[ -f $FAKE/calls ]]; then grep -c . "$FAKE/calls"; else echo 0; fi; }
last() { tail -n 1 "$LOG"; }
reset() { rm -f "$FAKE/calls" "$FAKE/args"; }
pass_line() { echo "2026-01-05T10:00:00Z $1 proof_before=1 proof_after=0 pass"; }

# --- S11.3: a job assigned to another machine is refused; the machine named in kit.conf.local runs its own.
printf 'MACHINE_KEY=box-a\n' >"$KIT_CONF.local"
reset; bash "$RUN" t-theirs; rc=$?
check "machine: another machine's job exits non-zero" "$([[ $rc -ne 0 ]] && echo nonzero)" "nonzero"
check "machine: another machine's job starts no model" "$(calls)" "0"
has "machine: the refusal is logged" "$(last)" "t-theirs fail: job is assigned to machine box-b, this is box-a"
bash "$RUN" t-mine --dry >/dev/null; rc=$?
check "machine: this machine's own job runs" "$rc" "0"
rm -f "$KIT_CONF.local"
bash "$RUN" t-mine --dry >/dev/null; rc=$?
check "machine: no MACHINE_KEY refuses an assigned job" "$([[ $rc -ne 0 ]] && echo nonzero)" "nonzero"
# An empty key means the lower-case host name, as heartbeat.sh reads it.
mkdir -p "$tmp/hn"; printf '#!/bin/bash\necho Box-A\n' >"$tmp/hn/hostname"; chmod +x "$tmp/hn/hostname"
PATH=$tmp/hn:$PATH bash "$RUN" t-mine --dry >/dev/null; rc=$?
check "machine: no MACHINE_KEY falls back to the host name" "$rc" "0"

# --- The check-first rule.
bash "$RUN" t-ok; rc=$?
check "check passes: exit 0" "$rc" "0"
check "check passes: no model call" "$(calls)" "0"

# --- S11.2: the refusal rule. No objective or no proof: exit 1, a refused line, no check, no model.
for k in t-noobj t-noproof; do
  reset; out=$(bash "$RUN" $k --dry 2>&1); rc=$?
  check "$k: --dry is refused, exit 1" "$rc" "1"
  has "$k: the refusal names the missing field" "$out" "has no ${k#t-no}"
  has "$k: logged as refused" "$(last)" "$k refused:"
  reset; bash "$RUN" $k >/dev/null 2>&1; rc=$?
  check "$k: a real run is refused too, no model call" "$rc $(calls)" "1 0"
done
reset; bash "$RUN" t-ok --dry >/dev/null 2>&1; check "a job with both fields passes the rule" "$?" "0"
has "check passes: logged" "$(last)" "t-ok check ok, no model run: all quiet"

export FAKE_RES=$S/logs/t-work.result
export GH_TOKEN=not-a-real-value
FAKE_RESULT="2026-01-05T10:00:00Z t-work proof_before=3 proof_after=0 pass closed three" bash "$RUN" t-work; rc=$?
unset GH_TOKEN
args=$(tr '\n' ' ' <"$FAKE/args")
check "check fails: the model is called once" "$(calls)" "1"
check "check fails, result says pass: exit 0" "$rc" "0"
has "model by class" "$args" "--model heavy-model "
has "max turns from the job file" "$args" "--max-turns 7 "
has "tools from the job file" "$args" "--allowedTools Bash mcp__special --disallowedTools"
has "a run can't schedule itself" "$args" "ScheduleWakeup CronCreate"
has "prompt carries the check's output" "$args" "3 items wait"
has "prompt names the Director" "$args" "Dana T."
has "result logged with the open count" "$(last)" "open=7->7"
has "result line logged" "$(last)" "proof_before=3 proof_after=0 pass closed three"
check "the GitHub token variable is not handed to the model" "$(cat "$FAKE/gh-token")" "absent"
check "the model runs in the job's own worktree" "$(cat "$FAKE/cwd")" "$S/wt/t-work/kit"

# --- Tools from kit.conf, and the result line.
reset; export FAKE_RES=$S/logs/t-plain.result
FAKE_RESULT=$(pass_line t-plain) bash "$RUN" t-plain; rc=$?
args=$(tr '\n' ' ' <"$FAKE/args")
has "tools from kit.conf" "$args" "--allowedTools Bash Read mcp__orders --disallowedTools"
has "model for a routine job" "$args" "--model routine-model "
# An absolute path in a permission rule starts with //. With one slash the deny blocks nothing (#875).
has "deny: ~/.ssh by an absolute-path rule" "$args" " Read(/$HOME/.ssh/**) "
has "deny: <state>/secrets by an absolute-path rule" "$args" " Read(/$S/secrets/**) "
check "result line ending in pass: exit 0" "$rc" "0"
bash "$RUN" t-plain; rc=$?
check "no result line: exit 1" "$rc" "1"
has "no result line: logged as a fail" "$(last)" "no result line written: fail"
FAKE_RESULT="2026-01-05T10:00:00Z t-plain proof_before=2 proof_after=2 fail nothing moved" bash "$RUN" t-plain; rc=$?
check "result line says fail: exit 1" "$rc" "1"
FAKE_EXIT=3 FAKE_RESULT=$(pass_line t-plain) bash "$RUN" t-plain; rc=$?
check "model exits non-zero: exit 1 even with a pass line" "$rc" "1"
has "model exit code logged" "$(last)" "model_exit=3"
has "the runner's own exit code is logged as exit= (#464 fix 9)" "$(last)" " exit=1 model_exit=3 "
reset; FAKE_RESULT="2026-01-05T10:00:00Z t-plain proof_before=2 proof_after=2 fail nothing moved" bash "$RUN" t-plain; rc=$?
has "a failed run with a clean model exit logs exit=1, as the runner exits" "$rc $(last)" "1 $(date -u +%F)"
has "  and the line says exit=1 model_exit=0" "$(last)" " exit=1 model_exit=0 "

# --- No model run on an unchanged failing set (#462 fix 1).
reset; export FAKE_RES=$S/logs/t-same.result SAME_OUT=$tmp/same-out
echo "blocked: 4 and 9" >"$SAME_OUT"
FAKE_RESULT="2026-01-05T10:00:00Z t-same proof_before=2 proof_after=2 fail nothing moved" bash "$RUN" t-same
check "unchanged: the first run starts the model" "$(calls)" "1"
bash "$RUN" t-same; rc=$?
check "unchanged: the second identical run starts no model, exit 0" "$rc $(calls)" "0 1"
has "unchanged: logged with the time of the last run" "$(last)" "t-same skipped: unchanged since 20"
out=$(bash "$RUN" t-same --dry); rc=$?
check "unchanged: --dry still starts no model, exit 0" "$rc $(calls)" "0 1"
has "unchanged: --dry still prints the prompt, for the PM's diagnosis" "$out" 'running the scheduled job "t-same"'
echo "blocked: 4 and 9; new: 12" >"$SAME_OUT"
FAKE_RESULT="2026-01-05T10:00:00Z t-same proof_before=3 proof_after=2 pass closed 4" bash "$RUN" t-same
check "changed output: the model runs again" "$(calls)" "2"
FAKE_RESULT="2026-01-05T10:00:00Z t-same proof_before=3 proof_after=2 pass closed 9" bash "$RUN" t-same
check "after a run that passed, the same output still runs the model" "$(calls)" "3"
# A pass that moved neither its proof nor the open count made no progress: the same output skips (#467 fix 19).
echo "medic: disk 4 GB" >"$SAME_OUT"
FAKE_RESULT="2026-01-05T10:00:00Z t-same proof_before=4 proof_after=4 pass nothing fixed" bash "$RUN" t-same
check "pass without progress: the model ran" "$(calls)" "4"
FAKE_RESULT="2026-01-05T10:00:00Z t-same proof_before=4 proof_after=4 pass nothing fixed" bash "$RUN" t-same
check "pass without progress: the same output skips the model" "$(calls)" "4"
has "pass without progress: logged as unchanged" "$(last)" "t-same skipped: unchanged since 20"
FAKE_RESULT="2026-01-05T10:00:00Z t-same proof_before=2 proof_after=2 fail nothing" bash "$RUN" t-same
read -r sg _ iso <"$S/jobs/unchanged/t-same"; echo "$sg $(($(date +%s) - 86401)) $iso" >"$S/jobs/unchanged/t-same"
FAKE_RESULT="2026-01-05T10:00:00Z t-same proof_before=2 proof_after=2 fail nothing" bash "$RUN" t-same
check "24 hours after the last run, the same output runs the model" "$(calls)" "5"
export FAKE_RES=$S/logs/t-plain.result

# --- Dry run.
reset
out=$(bash "$RUN" t-plain --dry); rc=$?
check "dry: no model call" "$(calls)" "0"
has "dry: prints the prompt" "$out" 'running the scheduled job "t-plain"'
has "dry: prints the tools" "$out" "tools: Bash Read mcp__orders"
has "dry: logged" "$(last)" "t-plain dry: model=routine-model"

# --- Off switches.
echo "dana: testing the switch" >"$S/jobs/off-t-plain"
bash "$RUN" t-plain; rc=$?
check "off-<key>: exit 0, no model call" "$rc $(calls)" "0 0"
has "off-<key>: logged with who and why" "$(last)" "skipped: off-t-plain present (dana: testing the switch)"
rm "$S/jobs/off-t-plain"; echo "dana: all stop" >"$S/jobs/off"
bash "$RUN" t-work; bash "$RUN" medic
check "off: no job starts a model" "$(calls)" "0"
has "off: logged" "$(last)" "medic skipped: off present (dana: all stop)"
rm "$S/jobs/off"

# --- The keeper's pause stops the lead loop and no other job (#469 fix 4).
mkdir -p "$S/keeper"; echo "kate: captain paused for the migration" >"$S/keeper/pause"
bash "$RUN" lead-loop; rc=$?
check "pause: the lead loop starts no model" "$rc $(calls)" "0 0"
has "pause: logged with who and why" "$(last)" "lead-loop skipped: pause present (kate: captain paused for the migration)"
bash "$RUN" t-plain >/dev/null
check "pause: another job still runs" "$(calls)" "1"
rm "$S/keeper/pause"; : >"$FAKE/calls"

# --- One run per job.
sleep 60 &
holder=$!
mkdir -p "$S/jobs/locks/t-plain"; echo "$holder" >"$S/jobs/locks/t-plain/pid"
bash "$RUN" t-plain; rc=$?
check "lock held by a live run: exit 0, no model call" "$rc $(calls)" "0 0"
has "lock held: logged" "$(last)" "skipped: run $holder still going"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
FAKE_RESULT=$(pass_line t-plain) bash "$RUN" t-plain; rc=$?
check "lock of a dead run is replaced: the model runs" "$rc $(calls)" "0 1"
check "lock removed after the run" "$(find "$S/jobs/locks" -mindepth 1 | grep -c .)" "0"

# --- Timeout watchdog, by PID.
reset; t0=$(date +%s)
KIT_TIMEOUT_SECS=1 KIT_KILL_WAIT=1 FAKE_SLEEP=120 bash "$RUN" t-plain; rc=$?
check "timeout: exit 1" "$rc" "1"
has "timeout: watchdog logged the PID it stopped" "$(grep watchdog "$LOG" | tail -n 1)" "watchdog: stopping pid $(cat "$FAKE/pid")"
if kill -0 "$(cat "$FAKE/pid")" 2>/dev/null; then alive=yes; else alive=no; fi
check "timeout: the run's process is gone" "$alive" "no"
check "timeout: stopped in seconds, not minutes" "$(($(date +%s) - t0 < 30))" "1"

# --- Disk hold, only under 5 GB.
reset
KIT_FREE_GB=4 bash "$RUN" t-plain; rc=$?
check "4 GB free: held, exit 0, no model call" "$rc $(calls)" "0 0"
has "4 GB free: logged" "$(last)" "held: 4 GB free, under 5"
KIT_FREE_GB=5 FAKE_RESULT=$(pass_line t-plain) bash "$RUN" t-plain
check "5 GB free: the job runs" "$(calls)" "1"
reset; export FAKE_RES=$S/logs/medic.result
KIT_FREE_GB=1 FAKE_RESULT=$(pass_line medic) bash "$RUN" medic
check "1 GB free: the medic is never held" "$(calls)" "1"

# --- The job file comes from the main branch, not from the working copy.
reset
sed -i.bak 's/exit 0/exit 1/' "$tmp/repo/01-agents/tester/jobs/t-ok/CONTEXT.md"
bash "$RUN" t-ok
check "an uncommitted edit to a job file is not run" "$(calls)" "0"
bash "$RUN" t-missing; rc=$?
check "no such job: exit 1" "$rc" "1"
has "no such job: logged" "$(last)" "fail: no job t-missing on main (01-agents/<role>/jobs/t-missing/CONTEXT.md)"
out=$(bash "$RUN" t-plain --dry)
has "a job's home is 01-agents/<role>/jobs/<key>/CONTEXT.md" "$out" "$S/wt/t-plain/01-agents/tester/jobs/t-plain/CONTEXT.md"
hasnt "  and the old kit/jobs/ file of the same key is not read" "$out" "kit/jobs/t-plain.md"
out=$(bash "$RUN" t-legacy --dry)
has "a job still in the old kit/jobs/<key>.md runs until its repo moves (#508)" "$out" "$S/wt/t-legacy/kit/jobs/t-legacy.md"
bash "$RUN" t-twice; rc=$?
check "two roles with the same job key: exit 1" "$rc" "1"
has "two roles with the same job key: logged, no model" "$(last) $(calls)" "fail: kit: two job folders named t-twice: 01-agents/one/jobs/t-twice/CONTEXT.md and 01-agents/two/jobs/t-twice/CONTEXT.md"

# --- A shared allowance: the money job gets first claim (#464 fix 12).
reset; write_conf "$KIT_CONF" "MONEY_JOB=t-money"
export FAKE_RES=$S/logs/t-spend.result
FAKE_RESULT=$(pass_line t-spend) bash "$RUN" t-spend; rc=$?
check "allowance: another job waits for the money job's first run of the day, no model call" "$rc $(calls)" "0 0"
has "allowance: logged" "$(last)" "held: allowance apollo-search, t-money has first claim"
FAKE_RESULT=$(pass_line t-other) FAKE_RES=$S/logs/t-other.result bash "$RUN" t-other
check "allowance: a job on a different allowance is not held" "$(calls)" "1"
reset; FAKE_RESULT=$(pass_line t-money) FAKE_RES=$S/logs/t-money.result bash "$RUN" t-money
check "allowance: the money job itself runs" "$(calls)" "1"
reset; FAKE_RESULT=$(pass_line t-spend) bash "$RUN" t-spend
check "allowance: after the money job's run, the other job runs" "$(calls)" "1"
reset; write_conf "$KIT_CONF"
FAKE_RESULT=$(pass_line t-spend) bash "$RUN" t-spend
check "allowance: with no MONEY_JOB, nothing is held" "$(calls)" "1"
# The hold ends when the money job's check finds no work: that is its turn, with no model run.
reset; write_conf "$KIT_CONF" "MONEY_JOB=t-quiet"
FAKE_RESULT=$(pass_line t-spend) bash "$RUN" t-spend
check "allowance: held before the money job's check has run" "$(calls)" "0"
bash "$RUN" t-quiet
has "allowance: the money job's check ran clean" "$(last)" "t-quiet check ok, no model run"
FAKE_RESULT=$(pass_line t-spend) bash "$RUN" t-spend
check "allowance: after the money job's clean check, the other job runs" "$(calls)" "1"
# No hold on a day the money job's schedule has no run (a weekday-only job on a Saturday).
reset; write_conf "$KIT_CONF" "MONEY_JOB=t-weekday"
FAKE_RESULT=$(pass_line t-spend) KIT_TODAY="19 12 6" bash "$RUN" t-spend
check "allowance: not held when the money job has no run scheduled today" "$(calls)" "1"
reset; FAKE_RESULT=$(pass_line t-spend) KIT_TODAY="18 12 5" bash "$RUN" t-spend
check "allowance: held on a day the money job is scheduled" "$(calls)" "0"
reset; FAKE_RESULT=$(pass_line t-spend) KIT_TODAY="20 12 0" bash "$RUN" t-spend
check "allowance: not held on a Sunday either" "$(calls)" "1"
# No hold when the money job is switched off, or has no schedule at all.
reset; write_conf "$KIT_CONF" "MONEY_JOB=t-switched"; echo "test: off" >"$S/jobs/off-t-switched"
FAKE_RESULT=$(pass_line t-spend) bash "$RUN" t-spend
check "allowance: not held when the money job is switched off" "$(calls)" "1"
rm -f "$S/jobs/off-t-switched"
reset; FAKE_RESULT=$(pass_line t-spend) bash "$RUN" t-spend
check "allowance: held again once the money job is switched back on" "$(calls)" "0"
reset; write_conf "$KIT_CONF" "MONEY_JOB=t-unscheduled"
FAKE_RESULT=$(pass_line t-spend) bash "$RUN" t-spend
check "allowance: not held when the money job has no schedule" "$(calls)" "1"
reset; write_conf "$KIT_CONF"

# --- Usage cap.
reset; write_conf "$KIT_CONF" "MAX_MODEL_RUNS_PER_DAY=1"
bash "$RUN" t-plain; rc=$?
check "usage cap reached: held, exit 0, no model call" "$rc $(calls)" "0 0"
has "usage cap: logged" "$(last)" "held: usage cap"
bash "$RUN" t-ok
has "usage cap: a check that passes still runs" "$(last)" "check ok, no model run"

# --- kit.conf is read as text.
printf 'LEAD_NAME=%s(touch %s/ran)\n' '$' "$tmp" >>"$KIT_CONF"
bash "$RUN" t-ok 2>/dev/null; rc=$?
check "a value with a dollar sign is refused: exit 2" "$rc" "2"
check "and nothing in it ran" "$(if [[ -e $tmp/ran ]]; then echo ran; else echo no; fi)" "no"

finish
