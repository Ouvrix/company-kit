#!/bin/bash
# Tests for bin/worklist and adapters/github.sh with a fake gh, and for the check scripts that
# read the results log. Run: bash test/worklist.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export KIT_CONF=$tmp/kit.conf
write_conf "$KIT_CONF"
WL=$kit_src/bin/worklist

# Fake gh: reads answer from JSON fixtures in $FIX with the real jq, and records every write.
mkdir -p "$tmp/fake" "$tmp/fix"
cat >"$tmp/fake/gh" <<'F'
#!/bin/bash
q=; for ((i = 1; i <= $#; i++)); do [[ ${!i} == --jq ]] && { j=$((i + 1)); q=${!j}; }; done
case "$1 $2" in
"issue list") f=issues ;;
"issue view") f=issue-$3 ;;
"label list") f=labels ;;
"issue comment") echo "$*" >>"$FIX/calls"; cat >"$FIX/stdin"; echo "https://github.com/example/work/issues/$3#issuecomment-99"; exit 0 ;;
"issue create") echo "$*" >>"$FIX/calls"; cat >"$FIX/stdin"; echo "https://github.com/example/work/issues/42"; exit 0 ;;
"issue close") echo "$*" >>"$FIX/calls"; echo "✓ Closed issue example/work#$3 (fake)" >&2; exit "${FAKE_WRITE_EXIT:-0}" ;;
"issue edit" | "label create") echo "$*" >>"$FIX/calls"; exit "${FAKE_WRITE_EXIT:-0}" ;;
*) echo "fake gh: unexpected $*" >&2; exit 1 ;;
esac
[[ -f $FIX/$f.json ]] || { echo "no fixture $f" >&2; exit 1; }
jq -r "$q" "$FIX/$f.json"
F
chmod +x "$tmp/fake/gh"
export GH=$tmp/fake/gh FIX=$tmp/fix
at() { jq -rn --arg t "$1" '$t|fromdateiso8601'; }
calls() { cat "$FIX/calls" 2>/dev/null; rm -f "$FIX/calls"; }
T=$'\t'

# Now is Monday 2026-12-14 17:00Z (12:00 Toronto); with ASK_DAYS=3 the cutoff is Wednesday 2026-12-09 17:00Z.
cat >"$FIX/issues.json" <<'J'
[{"number":1,"title":"plain work","labels":[{"name":"owner:kate"}],"comments":[]},
 {"number":2,"title":"never asked","labels":[{"name":"blocked"},{"name":"owner:kate"}],"comments":[{"body":"waiting on the vendor","createdAt":"2026-12-12T10:00:00Z"}]},
 {"number":3,"title":"asked Thursday","labels":[{"name":"blocked"},{"name":"owner:kate"}],"comments":[{"body":"Note.\nAsked: Dana, https://example.com/t/1\nmore","createdAt":"2026-12-10T15:00:00Z"}]},
 {"number":4,"title":"asked long ago","labels":[{"name":"blocked"},{"name":"owner:nora"}],"comments":[{"body":"Asked: Dana, id: 1765000000.000100","createdAt":"2026-12-01T15:00:00Z"}]},
 {"number":5,"title":"asked long ago, chased Friday","labels":[{"name":"blocked"},{"name":"owner:nora"}],"comments":[{"body":"Asked: Dana, id=abc123","createdAt":"2026-12-01T15:00:00Z"},{"body":"Chased: Dana, https://example.com/t/2","createdAt":"2026-12-11T15:00:00Z"}]},
 {"number":6,"title":"asked with no link","labels":[{"name":"blocked"},{"name":"owner:kate"}],"comments":[{"body":"Asked: Dana on the phone","createdAt":"2026-12-12T10:00:00Z"}]},
 {"number":7,"title":"asked in mid-line","labels":[{"name":"blocked"},{"name":"owner:kate"}],"comments":[{"body":"I Asked: https://example.com/t/3","createdAt":"2026-12-12T10:00:00Z"}]},
 {"number":8,"title":"parked with an owner","labels":[{"name":"parked"},{"name":"owner:kate"}],"comments":[]},
 {"number":9,"title":"parked with no owner","labels":[{"name":"parked"}],"comments":[]},
 {"number":10,"title":"no labels","labels":[],"comments":[]},
 {"number":11,"title":"done, not tested","labels":[{"name":"finished"},{"name":"owner:nora"}],"comments":[]},
 {"number":12,"title":"tested, not accepted","labels":[{"name":"finished"},{"name":"delivered"},{"name":"owner:kate"}],"comments":[]}]
J
export WL_NOW; WL_NOW=$(at 2026-12-14T17:00:00Z)

# --- stuck
out=$(bash "$WL" stuck); rc=$?
check "stuck: one line per item, id reason title, count last" "$out" \
  "2${T}no-ask${T}never asked
4${T}stale-ask${T}asked long ago
6${T}no-ask${T}asked with no link
7${T}no-ask${T}asked in mid-line
9${T}no-owner${T}parked with no owner
10${T}no-owner${T}no labels
count: 6"
check "stuck: exit 1 above 0" "$rc" "1"

# --- finished
out=$(bash "$WL" finished); rc=$?
check "finished: delivered items are left out" "$out" "11${T}done, not tested
count: 1"
check "finished: exit 1 above 0" "$rc" "1"

# --- open-count
out=$(bash "$WL" open-count); rc=$?
check "open-count: one line" "$out" "open: 12"
check "open-count: exit 0" "$rc" "0"

# --- list
out=$(bash "$WL" list blocked); rc=$?
check "list blocked: ids" "$(cut -f1 <<<"$out" | tr '\n' ' ')" "2 3 4 5 6 7 count: 6 "
check "list: exit 0 whatever the count" "$rc" "0"
check "list: id state owner title" "$(bash "$WL" list delivered)" "12${T}delivered${T}kate${T}tested, not accepted
count: 1"
check "list all nora: by owner" "$(bash "$WL" list all nora | cut -f1,2 | tr '\t\n' ' ;')" "4 blocked;5 blocked;11 finished;count: 3;"
check "list all -: items with no owner" "$(bash "$WL" list all - | cut -f1 | tr '\n' ' ')" "9 10 count: 2 "
check "list open: no state label" "$(bash "$WL" list open | cut -f1 | tr '\n' ' ')" "1 10 count: 2 "

# --- an empty list
cp "$FIX/issues.json" "$FIX/full.json"; echo '[]' >"$FIX/issues.json"
out=$(bash "$WL" stuck); rc=$?
check "stuck at 0: count line and exit 0" "$out $rc" "count: 0 0"
out=$(bash "$WL" finished); rc=$?
check "finished at 0: count line and exit 0" "$out $rc" "count: 0 0"
check "open-count at 0" "$(bash "$WL" open-count)" "open: 0"

# --- show
cat >"$FIX/issue-3.json" <<'J'
{"title":"asked Thursday","body":"Please confirm the price.\n**Done when:** the price is on the page.","state":"OPEN","author":{"login":"dana"},
 "labels":[{"name":"blocked"},{"name":"owner:kate"}],
 "comments":[{"author":{"login":"alex"},"createdAt":"2026-12-10T15:00:00Z","body":"Asked: Dana, https://example.com/t/1"}]}
J
check "show: header, body, then comments" "$(bash "$WL" show 3)" "title: asked Thursday
state: blocked
owner: kate
requester: dana

Please confirm the price.
**Done when:** the price is on the page.

--- alex 2026-12-10T15:00:00Z
Asked: Dana, https://example.com/t/1"

# --- comment
out=$(bash "$WL" comment 3 "QA pass: opened the page, the price shows."); rc=$?
check "comment: prints the comment's link" "$out" "commented: 3 https://github.com/example/work/issues/3#issuecomment-99"
check "comment: the gh call" "$(calls)" "issue comment 3 -R example/work --body-file -"
check "comment: the text reaches gh" "$(cat "$FIX/stdin")" "QA pass: opened the page, the price shows."
printf 'line one\nline two\n' | bash "$WL" comment 3 - >/dev/null
check "comment -: text from standard input" "$(cat "$FIX/stdin")" "line one
line two"
calls >/dev/null

# --- set-state
check "set-state: prints" "$(bash "$WL" set-state 3 finished)" "state: 3 finished"
check "set-state: one state at a time" "$(calls)" "issue edit 3 -R example/work --remove-label blocked,parked,delivered --add-label finished"
bash "$WL" set-state 3 open >/dev/null
check "set-state open: removes the four state labels" "$(calls)" "issue edit 3 -R example/work --remove-label blocked,parked,finished,delivered"

# --- set-owner
check "set-owner: prints" "$(bash "$WL" set-owner 3 nora)" "owner: 3 nora"
check "set-owner: makes the label, then swaps it" "$(calls)" "label create owner:nora -R example/work
issue edit 3 -R example/work --remove-label owner:kate --add-label owner:nora"
bash "$WL" set-owner 3 kate >/dev/null
check "set-owner to the same owner: adds only" "$(calls | tail -n 1)" "issue edit 3 -R example/work --add-label owner:kate"

# --- close and create
check "close: prints one line, and not gh's own (#464 fix 9)" "$(bash "$WL" close 3 "duplicate of 2" 2>&1)" "closed: 3"
check "close: the reason is posted with the close" "$(calls)" "issue close 3 -R example/work --comment duplicate of 2"
check "create: prints the new id" "$(bash "$WL" create "Machine health" "Where the medic reports.")" "created: 42"
check "create: the gh call" "$(calls)" "issue create -R example/work --title Machine health --body-file -"
check "create: the body reaches gh" "$(cat "$FIX/stdin")" "Where the medic reports."

# --- setup
echo '[{"name":"blocked"},{"name":"parked"},{"name":"finished"},{"name":"delivered"},{"name":"bug"}]' >"$FIX/labels.json"
check "setup: ok when the four labels exist" "$(bash "$WL" setup)" "setup: ok"
check "setup: tries to make each label" "$(calls | grep -c '^label create')" "4"
echo '[{"name":"blocked"}]' >"$FIX/labels.json"
out=$(bash "$WL" setup 2>&1); rc=$?
check "setup: exit 2 when a label is missing" "$rc" "2"
has "setup: names the missing label" "$out" "worklist: github: label parked is missing"
calls >/dev/null

# --- refusals: exit 2, one line on standard error, and gh is never called with a bad value
for bad in 'comment 3;ls text' 'comment 3' 'set-state 3 done' 'set-owner 3 a/b' 'show' 'list nowhere' 'frobnicate' 'stuck extra'; do
  # shellcheck disable=SC2086 # the words of each case are split on purpose
  out=$(bash "$WL" $bad 2>&1 >/dev/null); rc=$?
  check "refused: worklist $bad" "$rc $(grep -c '^worklist: ' <<<"$out")" "2 1"
done
check "refused calls never reach gh" "$(calls | grep -c .)" "0"
out=$(bash "$WL" 2>&1); rc=$?
check "no command: usage and exit 2" "$rc $(grep -c 'worklist <command>' <<<"$out")" "2 1"
out=$(bash "$WL" help); rc=$?
check "help: exit 0 and names every command" "$rc $(grep -oE '^  (stuck|finished|open-count|list|show|comment|set-state|set-owner|close|create|setup) ' <<<"$out" | sort -u | grep -c .)" "0 11"
out=$(FAKE_WRITE_EXIT=1 bash "$WL" set-state 3 parked 2>&1); rc=$?
check "gh refuses a write: exit 2" "$rc" "2"
has "gh refuses a write: says what failed" "$out" "worklist: github: can't set #3 to parked"
calls >/dev/null
rm "$FIX/issues.json"
out=$(bash "$WL" stuck 2>&1); rc=$?
check "gh can't list: exit 2" "$rc" "2"
has "gh can't list: one line that names the adapter" "$out" "worklist: github: can't list example/work"
out=$(bash "$WL" open-count 2>/dev/null); rc=$?
check "open-count when gh can't list: exit 2, nothing printed" "${rc}[$out]" "2[]"
write_conf "$KIT_CONF" "WORKLIST_ADAPTER=trello"
out=$(bash "$WL" open-count 2>&1); rc=$?
check "an adapter with only a spec: exit 2" "$rc" "2"
has "an adapter with only a spec: says so" "$out" "worklist: no adapter adapters/trello.sh"
write_conf "$KIT_CONF"

# --- failed-jobs.sh: alpha's last run fails by its result line, beta's by its exit code, gamma
# has no result line, delta can't make its worktree; epsilon failed and then passed, zeta's fail
# is followed by a quiet check, eta's by a dry line that is skipped; theta has no job file.
export KIT_TOP=$tmp/co RESULTS=$tmp/results.log
jf() { echo "$KIT_TOP/01-agents/r/jobs/$1/CONTEXT.md"; }
for j in alpha beta gamma delta epsilon zeta eta retro; do mkdir -p "$(dirname "$(jf "$j")")"; : >"$(jf "$j")"; done
cat >"$RESULTS" <<'L'
2026-12-14T10:00:00Z alpha check failed (1), starting the model: count: 2
2026-12-14T10:01:00Z alpha exit=0 secs=60 open=5->5 run=/r/alpha-1 :: 2026-12-14T10:01Z alpha proof_before=2 proof_after=2 fail nothing moved
2026-12-14T10:02:00Z beta exit=143 secs=1800 open=5->5 run=/r/beta-1 :: 2026-12-14T09:00Z beta proof_before=1 proof_after=0 pass old line
2026-12-14T10:03:00Z gamma exit=0 secs=40 open=5->5 run=/r/gamma-1 :: no result line written: fail
2026-12-14T10:04:00Z delta fail: worktree /s/wt/delta
2026-12-14T10:05:00Z epsilon exit=1 secs=10 open=5->5 run=/r/epsilon-1 :: no result line written: fail
2026-12-14T12:05:00Z epsilon exit=0 secs=50 open=5->4 run=/r/epsilon-2 :: 2026-12-14T12:05Z epsilon proof_before=1 proof_after=0 pass fixed
2026-12-14T10:06:00Z zeta exit=1 secs=10 open=5->5 run=/r/zeta-1 :: no result line written: fail
2026-12-14T12:06:00Z zeta check ok, no model run: count: 0
2026-12-14T10:07:00Z eta exit=0 secs=30 open=5->5 run=/r/eta-1 :: 2026-12-14T10:07Z eta proof_before=3 proof_after=3 fail stuck
2026-12-14T12:07:00Z eta dry: model=sonnet turns=40 timeout=30m tools=Bash
2026-12-14T12:08:00Z eta held: usage cap, 60 model runs today (cap 60)
2026-12-14T10:08:00Z theta exit=1 secs=10 open=5->5 run=/r/theta-1 :: no result line written: fail
L
FJ=$kit_src/bin/failed-jobs.sh
out=$(bash "$FJ"); rc=$?
check "failed-jobs: jobs whose last run failed" "$(sed -n 's/^job \([a-z]*\) last run failed: .*/\1/p' <<<"$out" | tr '\n' ' ')" "alpha beta delta eta gamma "
check "failed-jobs: count last, exit 1" "$(tail -n 1 <<<"$out") $rc" "failed jobs: 5 1"
out=$(bash "$FJ" --twice); rc=$?
check "failed-jobs --twice: one failed run is not two" "$out $rc" "failed jobs: 0 0"
cat >>"$RESULTS" <<'L'
2026-12-14T14:01:00Z alpha exit=0 secs=60 open=5->5 run=/r/alpha-2 :: 2026-12-14T14:01Z alpha proof_before=2 proof_after=2 fail nothing moved
2026-12-14T14:05:00Z epsilon exit=1 secs=10 open=4->4 run=/r/epsilon-3 :: no result line written: fail
L
out=$(bash "$FJ" --twice); rc=$?
check "failed-jobs --twice: alpha failed twice running; epsilon's pass sits between its fails" "$(sed -n 's/^job \([a-z]*\) failed twice running: .*/\1/p' <<<"$out" | tr '\n' ' ')$rc" "alpha 1"
out=$(bash "$FJ" --twice --since 2026-12-14T12:00:00Z); rc=$?
check "failed-jobs --twice --since: only runs after that time count" "$out $rc" "failed jobs: 0 0"
out=$(RESULTS=$tmp/none.log bash "$FJ"); rc=$?
check "failed-jobs: no log yet" "$out $rc" "failed jobs: 0 0"
# A drafts-only hand run and a check waiting on an answer are not faults.
cat >"$tmp/handrun.log" <<'L'
2026-12-21T14:04:39Z alpha exit=1 model_exit=2 secs=5 open=3->3 run=/r/alpha-h1 :: no result line written: fail
2026-12-21T14:06:18Z alpha exit=1 model_exit=0 secs=36 open=3->3 run=/r/alpha-h2 :: 2026-12-21T14:06:11Z alpha proof_before=1 proof_after=1 fail drafts-only hand run: page saved as draft
2026-12-21T14:11:23Z beta fail: check can't run, no model run: waiting on an answer: /s/coworkers/x is not set (see the job's open question)
2026-12-21T14:12:23Z beta fail: check can't run, no model run: waiting on an answer: /s/coworkers/x is not set (see the job's open question)
L
out=$(RESULTS=$tmp/handrun.log bash "$FJ" --twice); rc=$?
check "failed-jobs --twice: a drafts-only run and a waiting check are not fails" "$(tail -n 1 <<<"$out") $rc" "failed jobs: 0 0"
check "failed-jobs: a job waiting on a person stays visible, not ok" "$(grep -c '^job beta waiting on a person: ' <<<"$out") $(grep '^waiting jobs:' <<<"$out")" "1 waiting jobs: 1"
out=$(RESULTS=$tmp/handrun.log bash "$FJ"); rc=$?
check "failed-jobs: the hand run's broken start still counts once" "$(sed -n 's/^job \([a-z]*\) last run failed: .*/\1/p' <<<"$out" | tr '\n' ' ')$rc" "alpha 1"
{ cat "$tmp/handrun.log"; echo "2026-12-21T15:00:00Z beta check ok, no model run: count: 0"; } >"$tmp/handrun2.log"
out=$(RESULTS=$tmp/handrun2.log bash "$FJ")
check "failed-jobs: a good run ends the wait" "$(grep -c waiting <<<"$out")" "0"
{ cat "$tmp/handrun.log"; echo "2026-12-21T15:00:00Z beta fail: worktree /s/wt/beta"; } >"$tmp/handrun2.log"
out=$(RESULTS=$tmp/handrun2.log bash "$FJ")
check "failed-jobs: a real fail ends the wait and is listed as failed" "$(grep -c waiting <<<"$out") $(grep -c '^job beta last run failed' <<<"$out")" "0 1"
# A real fail and then a wait is a wait, until the next real run. The wait doesn't wipe the fails before it.
cat >"$tmp/failwait.log" <<'L'
2026-12-21T10:00:00Z beta fail: worktree /s/wt/beta
2026-12-21T11:00:00Z beta exit=1 secs=10 open=5->5 run=/r/beta-1 :: no result line written: fail
2026-12-21T12:00:00Z beta fail: check can't run, no model run: waiting on an answer: x is not set
L
for a in "" --twice; do
  out=$(RESULTS=$tmp/failwait.log bash "$FJ" ${a:+"$a"}); rc=$?
  check "failed-jobs ${a:-(last run)}: failed, then waiting on a person, is only waiting" "$(cut -d: -f1 <<<"$out" | tr '\n' ' ')$(tail -n 1 <<<"$out") $rc" "job beta waiting on a person waiting jobs failed jobs failed jobs: 0 0"
done
echo "2026-12-21T13:00:00Z beta fail: worktree /s/wt/beta" >>"$tmp/failwait.log"
out=$(RESULTS=$tmp/failwait.log bash "$FJ" --twice); rc=$?
check "failed-jobs --twice: failing again after the wait counts" "$(grep -c '^job beta failed twice running' <<<"$out") $(grep -c waiting <<<"$out") $rc" "1 0 1"

# --- retro-check.sh
RC=$kit_src/bin/retro-check.sh
out=$(NOW=$(at 2026-12-14T15:00:00Z) bash "$RC"); rc=$?
check "retro: never run, so the weekly retro is due" "$(head -n 1 <<<"$out") $rc" "weekly: last retro run was never 1"
echo "2026-12-14T15:30:00Z retro exit=0 secs=300 open=5->5 run=/r/retro-1 :: 2026-12-14T15:30Z retro proof_before=0 proof_after=3 pass" >>"$RESULTS"
out=$(NOW=$(at 2026-12-14T16:00:00Z) bash "$RC"); rc=$?
check "retro: ran half an hour ago, not due" "$out $rc" "retro not due: last run 2026-12-14T15:30:00Z 0"
cat >>"$RESULTS" <<'L'
2026-12-15T10:00:00Z beta exit=1 secs=10 open=5->5 run=/r/beta-2 :: no result line written: fail
2026-12-15T12:00:00Z beta exit=1 secs=10 open=5->5 run=/r/beta-3 :: no result line written: fail
L
out=$(NOW=$(at 2026-12-15T13:00:00Z) bash "$RC"); rc=$?
check "retro: a job failed twice, but the last retro is under 24 hours old" "$rc" "0"
out=$(NOW=$(at 2026-12-15T16:00:00Z) bash "$RC"); rc=$?
check "retro: a job failed twice running since the last retro, over 24 hours ago" "$(head -n 1 <<<"$out" | cut -c1-41) $rc" "job beta failed twice running: 2026-12-15 1"
out=$(NOW=$(at 2026-12-22T16:00:00Z) bash "$RC"); rc=$?
check "retro: a week later the weekly retro is due" "$(head -n 1 <<<"$out") $rc" "weekly: last retro run was 2026-12-14T15:30:00Z 1"
# A job waiting on a person never makes the retro due, even beside a cause the last retro read.
cat >"$tmp/wait.log" <<'L'
2026-12-14T15:00:00Z beta fail: worktree /s/wt/beta
2026-12-14T15:30:00Z retro exit=0 secs=300 open=5->5 run=/r/retro-1 :: 2026-12-14T15:30Z retro proof_before=0 proof_after=3 pass
2026-12-15T10:00:00Z beta fail: worktree /s/wt/beta
2026-12-15T11:00:00Z beta fail: worktree /s/wt/beta
2026-12-15T12:00:00Z alpha fail: check can't run, no model run: waiting on an answer: x is not set
L
out=$(RESULTS=$tmp/wait.log NOW=$(at 2026-12-16T16:00:00Z) bash "$RC"); rc=$?
check "retro: a job waiting on a person is not a new failure" "$out $rc" "retro not due: last run 2026-12-14T15:30:00Z 0"
# A scheduled job that has written nothing for a week raises an alarm (#464 fix 11).
printf -- '---\nkey: delta\nschedule: "0 9 * * 1-5"\n---\n' >"$(jf delta)"
printf -- '---\nkey: gamma\nschedule: "0 9 * * 1-5"\n---\n' >"$(jf gamma)"
echo "2026-12-23T10:00:00Z gamma check ok, no model run: quiet" >>"$RESULTS"
echo "2026-12-23T16:00:00Z retro exit=0 secs=300 open=5->5 run=/r/retro-2 :: 2026-12-23T16:00Z retro proof_before=0 proof_after=1 pass" >>"$RESULTS"
out=$(NOW=$(at 2026-12-25T16:00:00Z) bash "$RC"); rc=$?
check "retro: a silent scheduled job raises an alarm and makes the retro due" "$(head -n 1 <<<"$out" | cut -c1-61) $rc" "alarm: job delta has written nothing to the results log since 1"
hasnt "retro: a job that ran this week raises no alarm" "$out" "job gamma"
hasnt "retro: a job with no schedule raises no alarm" "$out" "job alpha"
out=$(NOW=$(at 2026-12-23T18:00:00Z) bash "$RC"); rc=$?
check "retro: the alarm waits 24 hours after the last retro" "$rc" "0"
echo "off: Dana, on holiday" >"$tmp/off-delta"
out=$(NOW=$(at 2026-12-25T16:00:00Z) bash "$RC"); rc=$?
check "retro: a job switched off raises no alarm" "$out $rc" "retro not due: last run 2026-12-23T16:00:00Z 0"
rm "$tmp/off-delta"
printf -- '---\nkey: delta\nschedule: "0 9 * * 1-5"\nenabled: false\n---\n' >"$(jf delta)"
out=$(NOW=$(at 2026-12-25T16:00:00Z) bash "$RC"); rc=$?
check "retro: a job paused in its file raises no alarm" "$out $rc" "retro not due: last run 2026-12-23T16:00:00Z 0"
: >"$(jf delta)"; : >"$(jf gamma)"
# A failure the last retro already read waits on its fix, not on a new retro (retro 2026-12-19).
cat >"$tmp/rc2.log" <<'L'
2026-12-18T10:00:00Z beta fail: check can't run, no model run: mail: app control timed out
2026-12-18T11:00:00Z beta fail: check can't run, no model run: mail: app control timed out
2026-12-18T12:00:00Z retro exit=0 secs=300 open=5->5 run=/r/retro-3 :: 2026-12-18T12:00Z retro proof_before=0 proof_after=2 pass
2026-12-18T19:00:00Z beta fail: check can't run, no model run: mail: app control timed out
2026-12-18T20:00:00Z beta fail: check can't run, no model run: mail: app control timed out
L
out=$(RESULTS=$tmp/rc2.log NOW=$(at 2026-12-19T13:00:00Z) bash "$RC"); rc=$?
check "retro: the same failure the last retro read makes no retro due" "$out $rc" "retro not due: last run 2026-12-18T12:00:00Z 0"
{ for _ in $(seq 1 300); do echo "2026-12-17T10:00:00Z beta fail: check can't run, no model run: mail: app control timed out, a long line that fills the pipe on a long results log"; done; cat "$tmp/rc2.log"; } >"$tmp/rc3.log"
out=$(RESULTS=$tmp/rc3.log NOW=$(at 2026-12-19T13:00:00Z) bash "$RC"); rc=$?
check "retro: the same failure is still matched on a long log" "$out $rc" "retro not due: last run 2026-12-18T12:00:00Z 0"
echo "2026-12-19T09:00:00Z beta fail: check can't run, no model run: disk full" >>"$tmp/rc2.log"
echo "2026-12-19T10:00:00Z beta fail: check can't run, no model run: disk full" >>"$tmp/rc2.log"
out=$(RESULTS=$tmp/rc2.log NOW=$(at 2026-12-19T13:00:00Z) bash "$RC"); rc=$?
check "retro: a new failure reason makes the retro due" "$(cut -c1-30 <<<"$out") $rc" "job beta failed twice running: 1"
unset RESULTS KIT_TOP

# --- pm-check.sh: the stuck items and the failed jobs together
cp "$FIX/full.json" "$FIX/issues.json"; mkdir -p "$tmp/state/jobs"
out=$(bash "$kit_src/bin/pm-check.sh"); rc=$?
check "pm-check: both numbers, exit 1" "$(grep -E '^(count|failed jobs):' <<<"$out" | tr '\n' ';') $rc" "count: 6;failed jobs: 0; 1"
echo '[]' >"$FIX/issues.json"
out=$(bash "$kit_src/bin/pm-check.sh"); rc=$?
check "pm-check: nothing stuck, nothing failed: exit 0" "$(tr '\n' ';' <<<"$out") $rc" "count: 0;failed jobs: 0; 0"
rm "$FIX/issues.json"
bash "$kit_src/bin/pm-check.sh" >/dev/null 2>&1; rc=$?
check "pm-check: exit 2 when the work list can't be read" "$rc" "2"

# --- lead-check.sh always starts the lead
cp "$FIX/full.json" "$FIX/issues.json"
out=$(bash "$kit_src/bin/lead-check.sh"); rc=$?
check "lead-check: open count first, exit 1" "$(head -n 1 <<<"$out") $rc" "open: 12 1"
has "lead-check: lists what waits to be accepted" "$out" "12${T}delivered${T}kate${T}tested, not accepted"
echo '[]' >"$FIX/issues.json"
out=$(bash "$kit_src/bin/lead-check.sh"); rc=$?
check "lead-check: an empty list still starts the lead, for the goals" "$(head -n 1 <<<"$out") $rc" "open: 0 1"

# GH in kit.conf names the gh program the adapter runs (#578): the work list reads the right account.
mkdir -p "$tmp/other"; sed 's/fake gh/other gh/' "$tmp/fake/gh" >"$tmp/other/gh"; chmod +x "$tmp/other/gh"
echo '[{"number":1,"title":"a","labels":[],"comments":[]}]' >"$FIX/issues.json"
check "GH: absent from kit.conf, the caller's GH is kept" "$(bash "$WL" open-count)" "open: 1"
write_conf "$KIT_CONF" "GH=$tmp/nowhere/gh"
has "GH: kit.conf's value is the program run (a missing one fails the list)" "$(bash "$WL" open-count 2>&1)" "$tmp/nowhere/gh: No such file"
write_conf "$KIT_CONF" "GH=$tmp/other/gh"
GH=$tmp/nowhere/gh check "GH: kit.conf wins over the environment" "$(bash "$WL" open-count 2>&1 | head -n 1)" "open: 1"
write_conf "$KIT_CONF"

finish
