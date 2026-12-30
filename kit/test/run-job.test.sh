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
job memory-pass 'class: routine'
job t-money 'allowance: apollo-search' 'schedule: "0 9 * * *"'
job t-weekday 'allowance: apollo-search' 'schedule: "0 9 * * 1-5"'
job t-quiet 'allowance: apollo-search' 'schedule: "0 9 * * *"' 'check: "echo nothing to do; exit 0"'
job t-switched 'allowance: apollo-search' 'schedule: "0 9 * * *"'
job t-unscheduled 'allowance: apollo-search'
# shellcheck disable=SC2016 # $FAKE is expanded by the job's shell, not here
job t-paused 'enabled: false' 'allowance: apollo-search' 'schedule: "0 9 * * *"' 'check: "touch $FAKE/checked; exit 1"'
job t-enabled 'enabled: true'
# shellcheck disable=SC2016
job t-maybe 'enabled: maybe' 'check: "touch $FAKE/checked; exit 1"'
# shellcheck disable=SC2016
job t-spaced 'enabled : false' 'check: "touch $FAKE/checked; exit 1"'
job t-spend 'allowance: apollo-search'
job t-mine 'machine: box-a'
job t-theirs 'machine: box-b'
job t-role 'role: project manager'
job t-ok2
job t-other 'allowance: some-other-pool'
job t-beat 'check: "bin/heartbeat.sh; echo beat exit=$?"'
cp "$kit_src/.gitignore" "$tmp/repo/kit/"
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
cat kit.conf.local >"$FAKE/local" 2>/dev/null || echo none >"$FAKE/local"
echo "$TMPDIR" >"$FAKE/tmpdir"; mktemp -d >"$FAKE/made"
if [[ -n ${GH_TOKEN:-} ]]; then echo present >"$FAKE/gh-token"; else echo absent >"$FAKE/gh-token"; fi
[[ -n ${FAKE_SLEEP:-} ]] && exec sleep "$FAKE_SLEEP"
[[ -n ${FAKE_RESULT:-} ]] && echo "$FAKE_RESULT" >>"$FAKE_RES"
exit "${FAKE_EXIT:-0}"
F
# Fake gh: the work list has 7 open items.
printf '#!/bin/bash\necho 7\n' >"$tmp/fake/gh"
chmod +x "$tmp/fake/claude" "$tmp/fake/gh"
export FAKE=$tmp/fake GH=$tmp/fake/gh
export KIT_POLL=0.2 # the runner looks at the model's process five times a second, so the tests run fast
calls() { if [[ -f $FAKE/calls ]]; then grep -c . "$FAKE/calls"; else echo 0; fi; }
last() { tail -n 1 "$LOG"; }
reset() { rm -f "$FAKE/calls" "$FAKE/args"; }
tmp_left() { find "$S/tmp" -mindepth 1 -maxdepth 1 ! -name bin 2>/dev/null | grep -c .; }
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

# --- `role:` names who the run works as when `owner:` is the Board coworker's key; without it, `owner` does.
has "role: the run works as the role" "$(bash "$RUN" t-role --dry)" "You are the project manager on "
has "role: and signs as it" "$(bash "$RUN" t-role --dry)" "Sign anything you post as \"project manager,"
has "role: without it, the owner" "$(bash "$RUN" t-ok2 --dry)" "You are the tester on "

# --- The model reads this machine's kit.conf.local in its working folder, the job's worktree (#629: the
# medic reads MACHINE_ROLE there).
printf 'MACHINE_ROLE=always-on\n' >"$KIT_CONF.local"
bash "$RUN" t-plain
check "kit.conf.local: the model finds it in its working folder" "$(cat "$FAKE/local")" "MACHINE_ROLE=always-on"
rm -f "$KIT_CONF.local"
bash "$RUN" t-plain
check "kit.conf.local: gone from the worktree once the machine drops it" "$(cat "$FAKE/local")" "none"
reset

# --- The heartbeat in a job's check, started as the medic's timer starts it, with no KIT_CONF (#629). It
# reads the clone's kit.conf.local, because lib/common.sh exports KIT_CONF to the check.
# shellcheck disable=SC2016 # expanded by the fake curl, not here
printf '#!/bin/bash\ncat >/dev/null; printf "%%s\\n" "$@" >"$FAKE/curl-args"\n' >"$FAKE/curl"; chmod +x "$FAKE/curl"
echo not-a-real-token >"$tmp/token"
env -u KIT_CONF CURL="$FAKE/curl" bash "$RUN" t-beat
check "heartbeat: no Board address or token set, nothing is sent" "$([[ -e $FAKE/curl-args ]] && echo sent || echo none)" "none"
printf '%s\n' MACHINE_KEY=box-a BOARD_URL=https://app.example.test "MACHINE_TOKEN_FILE=$tmp/token" >"$KIT_CONF.local"
env -u KIT_CONF CURL="$FAKE/curl" bash "$RUN" t-beat
has "heartbeat: the check ran clean" "$(last)" "t-beat check ok, no model run: beat exit=0"
has "heartbeat: sent with the settings in kit.conf.local" "$(cat "$FAKE/curl-args" 2>/dev/null)" "https://app.example.test/api/machines/heartbeat"
has "heartbeat: logged for this machine" "$(cat "$S/logs/heartbeat.log" 2>/dev/null)" "ok: box-a"
rm -f "$KIT_CONF.local"

# --- The company's Honcho key goes to memory-pass and to no other job (#871), whatever the caller's environment holds.
cat >"$FAKE/claude-honcho" <<'F'
#!/bin/bash
printf '%s\n' "ws=$HONCHO_WORKSPACE tenant=$HONCHO_TENANT peer=$HONCHO_PEER_NAME key=$HONCHO_API_KEY own=$HONCHO_ACME_CO_API_KEY" >"$FAKE/honcho"
printf '%s\n' "$@" >"$FAKE/args"
F
chmod +x "$FAKE/claude-honcho"; cp "$KIT_CONF" "$tmp/conf.bak"
printf 'test-honcho-key\n' >"$tmp/honcho.key"
printf '%s\n' "CLAUDE_BIN=$FAKE/claude-honcho" HONCHO_WORKSPACE=acme-co "HONCHO_KEY_FILE=$tmp/honcho.key" >>"$KIT_CONF"
hrun() { rm -f "$FAKE/honcho"; HONCHO_WORKSPACE=other HONCHO_PEER_NAME=someone HONCHO_ACME_CO_API_KEY=inherited bash "$RUN" "$1" >"$tmp/hout" 2>&1; cat "$FAKE/honcho"; }
check "honcho: memory-pass gets the company's key, workspace and the lead as peer" "$(hrun memory-pass)" \
  "ws=acme-co tenant=acme-co peer=alex key=test-honcho-key own=test-honcho-key"
check "honcho: the key is in no argument, output or log" "$(cat "$FAKE/args" "$tmp/hout" "$LOG" "$S"/jobs/runs/memory-pass-*/* | grep -c test-honcho-key)" "0"
for k in t-plain medic lead-loop; do
  check "honcho: $k gets no key, not even an inherited one" "$(hrun $k | sed 's/.* key=/key=/')" "key= own="
done
: >"$tmp/honcho.key"
check "honcho: an empty key file gives memory-pass no key" "$(hrun memory-pass | sed 's/.* key=/key=/')" "key= own="
has "honcho: and the log says so" "$(cat "$LOG")" "memory-pass warn: no Honcho key in $tmp/honcho.key"
has "honcho: every job is denied the key file, by an absolute-path rule" "$(cat "$FAKE/args")" "Read(/$tmp/honcho.key)"
# The plugin reads HONCHO_API_KEY: a job other than memory-pass must not inherit the company's key in it.
printf 'test-honcho-key\n' >"$tmp/honcho.key"
apikey() { HONCHO_API_KEY=$1 hrun "$2" | sed 's/.* key=//; s/ own=.*//'; }
check "honcho: another job loses an inherited HONCHO_API_KEY that is the company's" "$(apikey test-honcho-key t-plain)" ""
check "honcho: and keeps one that is another company's" "$(apikey other-co-key t-plain)" "other-co-key"
# No key file: memory-pass uses the plugin's own sign-in, under the same workspace and peer.
printf '%s\n' HONCHO_KEY_FILE= >>"$KIT_CONF"
check "honcho: with no key file, memory-pass still gets the workspace and peer" "$(apikey own-sign-in memory-pass >/dev/null; sed 's/ key=.*//' "$FAKE/honcho")" \
  "ws=acme-co tenant=acme-co peer=alex"
check "honcho: and keeps its own sign-in" "$(apikey own-sign-in memory-pass)" "own-sign-in"
cp "$tmp/conf.bak" "$KIT_CONF"
reset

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
has "tmp: the model gets the run's own TMPDIR (#877)" "$(cat "$FAKE/tmpdir")" "$S/tmp/t-work."
has "tmp: its plain mktemp -d lands there" "$(cat "$FAKE/made")" "$(cat "$FAKE/tmpdir")/tmp."
check "tmp: a run that passed leaves no folder" "$(tmp_left)" "0"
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

# --- S11.5: a model run tells the Board it started and how it ended. No answer changes the run.
cat >"$FAKE/curl" <<'F'
#!/bin/bash
cat >/dev/null
for a in "$@"; do [[ $a == '{'* ]] && printf '%s\n' "$a" >>"$FAKE/posts"; done
[[ -f $FAKE/calls ]] && echo "after the model" >>"$FAKE/posts"
[[ -n ${FAKE_HANG:-} ]] && sleep 60
[[ -n ${FAKE_REFUSE:-} ]] && exit 22
echo '{"ok":true,"job_run":{}}'
F
export CURL=$FAKE/curl; export FAKE_RES=$S/logs/t-plain.result
printf '%s\n' MACHINE_KEY=box-a BOARD_URL=https://app.example.test "MACHINE_TOKEN_FILE=$tmp/token" >"$KIT_CONF.local"
posts() { grep '^{' "$FAKE/posts" 2>/dev/null | jq -c .job_run; }
breset() { reset; rm -f "$FAKE/posts"; }
breset; l=$(pass_line t-plain); FAKE_RESULT=$l bash "$RUN" t-plain; rc=$?
check "board: a passing run sends its start, then its end with the result line" "$rc $(posts | tr '\n' ' ')" \
  "0 {\"coworker\":\"tester\",\"job\":\"t-plain\",\"event\":\"start\"} {\"coworker\":\"tester\",\"job\":\"t-plain\",\"event\":\"end\",\"status\":\"ok\",\"result\":\"$l\"} "
check "board: the end goes out after the model ended" "$(tail -n 1 "$FAKE/posts")" "after the model"
breset; bash "$RUN" t-plain; rc=$?
check "board: no result line is a fail with none sent" "$rc $(posts | tail -n 1)" '1 {"coworker":"tester","job":"t-plain","event":"end","status":"fail"}'
breset; FAKE_EXIT=3 FAKE_RESULT=$l bash "$RUN" t-plain; rc=$?
check "board: a pass line from a model that failed is sent as fail" "$rc $(posts | tail -n 1 | jq -r .status)" "1 fail"
breset; FAKE_REFUSE=1 FAKE_RESULT=$l bash "$RUN" t-plain; rc=$?
check "board: a refused post leaves the run passed" "$rc $(calls)" "0 1"
has "board: and the results log says so" "$(last)" "t-plain exit=0 model_exit=0"
has "board: the refusal is in heartbeat.log" "$(tail -n 1 "$S/logs/heartbeat.log")" "fail: job-end t-plain"
breset; t0=$(date +%s); FAKE_HANG=1 KIT_BEAT_SECS=2 FAKE_RESULT=$l bash "$RUN" t-plain; rc=$?
check "board: a post that hangs is stopped and the run still passes" "$rc $(calls) $(posts | grep -c .)" "0 1 2"
check "board: in seconds, not a minute" "$(($(date +%s) - t0 < 20))" "1"
has "board: the stop is logged" "$(tail -n 1 "$S/logs/heartbeat.log")" "fail: job-end t-plain stopped after 2s"
check "board: nothing of it is left running" "$(pgrep -f "$FAKE/curl" | grep -c .)" "0"
breset; bash "$RUN" t-plain --dry >/dev/null; bash "$RUN" t-ok
check "board: a dry run and a check that passes send no run" "$(posts | grep -c .)" "0"
breset; bash "$RUN" t-paused; rc=$?
check "board: a job with enabled: false starts no model and sends no run" "$rc $(calls) $(posts | grep -c .)" "0 0 0"
# The Board knows a job by its coworker's key, the file's owner:. role: is only the name the run works as.
breset; l=$(pass_line t-role); FAKE_RES=$S/logs/t-role.result FAKE_RESULT=$l bash "$RUN" t-role; rc=$?
check "board: a job with a role: reports under its owner:, start and end" "$rc $(posts | jq -r '.coworker + " " + .event + " " + (.status // "-")' | tr '\n' ' ')" \
  "0 tester start - tester end ok "
breset; FAKE_RES=$S/logs/t-role.result bash "$RUN" t-role; rc=$?
check "board: and so does a run that fails" "$rc $(posts | tail -n 1 | jq -r '.coworker + " " + .status')" "1 tester fail"

# --- A long medic run keeps the machine's heartbeat going (#561): its timer starts no second run meanwhile.
beats() { grep '^{' "$FAKE/posts" 2>/dev/null | jq -c 'select(.job_run == null)' | grep -c .; }
pulses() { pgrep -f "$RUN medic" | grep -c .; }
breset; export FAKE_RES=$S/logs/medic.result
KIT_PULSE_SECS=1 FAKE_SLEEP=6 bash "$RUN" medic
check "pulse: a 6-second medic run with a 1-second pulse sends several heartbeats" "$(($(beats) >= 3))" "1"
check "pulse: the model ran once" "$(calls)" "1"
# A post already under way when the run ended may still land, so wait until the count holds for 3 seconds
# (three pulses). A pulse that goes on never lets it hold, and after 30 seconds that is a failure.
n=$(beats) held=0
for _ in $(seq 1 30); do
  sleep 1; now=$(beats)
  if [[ $now == "$n" ]]; then held=$((held + 1)); else n=$now held=0; fi
  ((held < 3)) || break
done
check "pulse: it stops with the run" "$((held >= 3)) $(pulses)" "1 0"
breset; KIT_PULSE_SECS=1 FAKE_REFUSE=1 FAKE_SLEEP=3 bash "$RUN" medic
has "pulse: a refused one doesn't touch the run, which ends as the model did" "$(last)" "medic exit=1 model_exit=0"
breset; KIT_PULSE_SECS=1 FAKE_SLEEP=3 bash "$RUN" t-plain
check "pulse: no other job sends the machine's heartbeat" "$(beats)" "0"
# A runner killed outright runs no trap: its pulse finds it gone and stops by itself.
breset; (KIT_PULSE_SECS=1 FAKE_SLEEP=20 exec bash "$RUN" medic) & runner=$!
for _ in $(seq 1 100); do (($(beats) > 0)) && break; sleep 0.2; done
kill -9 "$runner"; wait "$runner" 2>/dev/null; kill "$(cat "$FAKE/pid")" 2>/dev/null; sleep 3
check "pulse: a killed runner's pulse stops too" "$(pulses)" "0"
rm -rf "$S/jobs/locks/medic"
rm -f "$KIT_CONF.local"; unset CURL; reset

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
check "tmp: a run that failed leaves no folder (#877)" "$(tmp_left)" "0"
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

# --- `enabled:` in the job file (#924). The timer and a person start a job by the same command.
reset; rm -f "$FAKE/checked"
bash "$RUN" t-paused; rc=$?
check "enabled: false: exit 0, no check, no model" "$rc $([[ -e $FAKE/checked ]] && echo checked) $(calls)" "0  0"
has "enabled: false: the log says why" "$(last)" "t-paused skipped: paused, enabled: false in 01-agents/tester/jobs/t-paused/CONTEXT.md on main"
check "enabled: false: --dry prints no prompt" "$(bash "$RUN" t-paused --dry)" ""
for k in t-maybe t-spaced; do
  bash "$RUN" $k 2>/dev/null; rc=$?
  check "$k, unreadable: exit 1, no check, no model" "$rc $([[ -e $FAKE/checked ]] && echo checked) $(calls)" "1  0"
  has "$k, unreadable: logged as refused" "$(last)" "$k refused: "
done
FAKE_RESULT=$(pass_line t-enabled) FAKE_RES=$S/logs/t-enabled.result bash "$RUN" t-enabled; rc=$?
check "enabled: true: runs" "$rc $(calls)" "0 1"
reset; echo "dana: not today" >"$S/jobs/off-t-enabled"
bash "$RUN" t-enabled; rc=$?
check "enabled: true with an off switch: the switch wins" "$rc $(calls)" "0 0"
has "enabled: true with an off switch: logged as off" "$(last)" "skipped: off-t-enabled present"
rm "$S/jobs/off-t-enabled"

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
check "timeout: the run's temp folder is gone (#877)" "$(tmp_left)" "0"
has "timeout: watchdog logged the PID it stopped" "$(grep watchdog "$LOG" | tail -n 1)" "watchdog: stopping pid $(cat "$FAKE/pid")"
if kill -0 "$(cat "$FAKE/pid")" 2>/dev/null; then alive=yes; else alive=no; fi
check "timeout: the run's process is gone" "$alive" "no"
check "timeout: stopped in seconds, not minutes" "$(($(date +%s) - t0 < 30))" "1"

# --- A killed run (#877).
# A runner killed outright leaves its folder while its model still works; the next run after both end removes it.
(FAKE_SLEEP=60 exec bash "$RUN" t-work) & runner=$!
for _ in $(seq 1 100); do grep -q . "$S/tmp"/t-work.*/.pids 2>/dev/null && break; sleep 0.2; done
kill -9 "$runner"; wait "$runner" 2>/dev/null; model=$(cat "$S/tmp"/t-work.*/.pids)
bash "$RUN" t-plain
check "tmp: a killed run's folder stays while its model is alive" "$(tmp_left)" "1"
kill "$model"; for _ in $(seq 1 50); do kill -0 "$model" 2>/dev/null || break; sleep 0.1; done
bash "$RUN" t-plain
check "tmp: and the next run removes it once the model ended" "$(tmp_left)" "0"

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
write_conf "$KIT_CONF" "MONEY_JOB=t-switched"
reset; FAKE_RESULT=$(pass_line t-spend) bash "$RUN" t-spend
check "allowance: held again once the money job is switched back on" "$(calls)" "0"
reset; write_conf "$KIT_CONF" "MONEY_JOB=t-paused"
FAKE_RESULT=$(pass_line t-spend) bash "$RUN" t-spend
check "allowance: not held when the money job is paused in its file" "$(calls)" "1"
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
