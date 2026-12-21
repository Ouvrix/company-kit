#!/bin/bash
# Tests that the five real job files run through bin/run-job.sh --dry: each job's check command
# resolves from the job's worktree, reaches the work list only through bin/worklist, and gets the
# model, tools and timer its front matter asks for. No model is called.
# Run: bash test/jobs.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"

mkdir -p "$tmp/repo/kit" "$tmp/fake" "$tmp/fix"
cp -R "$kit_src/bin" "$kit_src/lib" "$kit_src/adapters" "$tmp/repo/kit/"
# A job's one home is 01-agents/<role>/jobs/<key>/CONTEXT.md, so the test repo carries 01-agents/
# beside kit/, as a company's repo does.
cp -R "$agents_src" "$tmp/repo/01-agents"
cp "$kit_src/doctor.sh" "$kit_src/goals.example.md" "$tmp/repo/kit/"
git init -q --bare "$tmp/origin.git"
git -C "$tmp/repo" init -q
git -C "$tmp/repo" checkout -q -b main
git -C "$tmp/repo" add -A
git -C "$tmp/repo" -c user.name=test -c user.email=test@example.com commit -q -m "kit"
git -C "$tmp/repo" remote add origin "$tmp/origin.git"
git -C "$tmp/repo" push -q origin main
export KIT_CONF=$tmp/repo/kit/kit.conf
write_conf "$KIT_CONF" "MODEL_LEAD=lead-model" "TEAMS=ops sales"
RUN=$tmp/repo/kit/bin/run-job.sh; LOG=$tmp/state/jobs/results.log

# Fake gh answers `issue list` from a fixture with the real jq. Fake tmux has no session.
cat >"$tmp/fake/gh" <<'F'
#!/bin/bash
q=; for ((i = 1; i <= $#; i++)); do [[ ${!i} == --jq ]] && { j=$((i + 1)); q=${!j}; }; done
[[ "$1 $2" == "issue list" ]] || { echo "fake gh: unexpected $*" >&2; exit 1; }
jq -r "$q" "$FIX/issues.json"
F
printf '#!/bin/bash\nexit 1\n' >"$tmp/fake/tmux"
printf '#!/bin/bash\necho run >>"%s/fake/calls"\n' "$tmp" >"$tmp/fake/claude"
chmod +x "$tmp/fake/gh" "$tmp/fake/tmux" "$tmp/fake/claude"
export GH=$tmp/fake/gh FIX=$tmp/fix KIT_TMUX=$tmp/fake/tmux KIT_PLATFORM=linux
cat >"$FIX/issues.json" <<'J'
[{"number":2,"title":"waiting on the supplier","labels":[{"name":"blocked"},{"name":"owner:alex"}],"comments":[]},
 {"number":5,"title":"new price list","labels":[{"name":"finished"},{"name":"owner:alex"}],"comments":[]}]
J

# --- Every job file names itself and has what the runner and the installer read.
check "the six standard jobs are in 01-agents/" "$(find "$agents_src" -path '*/jobs/*/CONTEXT.md' | sed 's|.*/jobs/||; s|/CONTEXT.md||' | grep -xE 'lead-loop|medic|pm-pass|qa-gate|retro|seat-pass' | sort | tr '\n' ' ')" \
  "lead-loop medic pm-pass qa-gate retro seat-pass "
check "no job file is a link" "$(find "$agents_src" -type l | grep -c .)" "0"
check "the kit has no jobs/ folder of its own" "$([[ -e $kit_src/jobs ]] && echo present || echo none)" "none"
for f in "$agents_src"/*/jobs/*/CONTEXT.md; do
  k=${f%/CONTEXT.md}; k=${k##*/}
  front=$(awk 'NR==1 && /^---/ { f = 1; next } f && /^---/ { exit } f' "$f")
  check "$k: key matches the file name" "$(sed -n 's/^key: //p' <<<"$front")" "$k"
  # memory-pass has no schedule until its proof test passes (S5.2), so it gets no timer.
  for field in name owner objective used_by enabled schedule check class max_turns timeout proof fail_when; do
    [[ $k == memory-pass && $field == schedule ]] && continue
    grep -q "^$field: " <<<"$front" || { echo "FAIL $k: no $field: line"; fails=$((fails + 1)); }
  done
  hasnt "$k: reaches the work list only through bin/worklist" "$(cat "$f")" "gh issue"
  check "$k: front matter on line 1" "$(head -n 1 "$f")" "---"
done

# --- With work on the list, each job's check finds it and the prompt carries it.
out=$(bash "$RUN" pm-pass --dry)
has "pm-pass: the check lists the stuck item" "$out" "2	no-ask	waiting on the supplier"
has "pm-pass: routine model" "$out" "model: routine-model"
has "pm-pass: tools from kit.conf" "$out" "tools: Bash Read mcp__orders"
has "pm-pass: prompt points at the job file in its worktree" "$out" "$tmp/state/wt/pm-pass/01-agents/lead/jobs/pm-pass/CONTEXT.md"
out=$(bash "$RUN" qa-gate --dry)
has "qa-gate: the check lists the finished item" "$out" "5	new price list"
out=$(bash "$RUN" lead-loop --dry)
has "lead-loop: the check gives the live open count" "$out" "open: 2"
has "lead-loop: lead model" "$out" "model: lead-model"
has "lead-loop: its own tools" "$out" "tools: Bash Read Edit Write Grep Glob WebFetch"
hasnt "lead-loop: no Agent tool, so no worker dies with the run (#464 fix 18)" "$out" "Agent"
has "lead-loop: 18-minute timeout, under its 20-minute timer" "$out" "timeout: 18 minutes"
has "lead-loop: prompt names the teams" "$out" "Teams: ops sales."
out=$(bash "$RUN" retro --dry)
has "retro: due, never run" "$out" "weekly: last retro run was never"
has "retro: heavy model" "$out" "model: heavy-model"
# The worker check passed an hour ago, so the medic's doctor --fails starts no model (#464 fix 16).
mkdir -p "$tmp/state/jobs"; echo "$(($(date +%s) - 3600)) earlier" >"$tmp/state/jobs/worker-ok"
out=$(bash "$RUN" medic --dry)
has "medic: the check is doctor's FAIL lines" "$out" "FAIL  lead: no live window 0 in tmux session acme-lead"
hasnt "medic: no ok lines are handed to the model" "$out" "ok    kit.conf"

# --- With an empty list: pm-pass and qa-gate start no model; the lead still starts, for the goals.
echo '[]' >"$FIX/issues.json"
bash "$RUN" pm-pass; rc=$?
has "empty list: pm-pass ends at its check" "$(tail -n 1 "$LOG") $rc" "pm-pass check ok, no model run: failed jobs: 0 0"
bash "$RUN" qa-gate; rc=$?
has "empty list: qa-gate ends at its check" "$(tail -n 1 "$LOG") $rc" "qa-gate check ok, no model run: count: 0 0"
out=$(bash "$RUN" lead-loop --dry)
has "empty list: the lead still starts" "$out" "open: 0"
check "no model was called in this file" "$(if [[ -e $tmp/fake/calls ]]; then echo called; else echo none; fi)" "none"

# --- bin/job-lint.sh: the rule CI runs in the template and in a client's repo (S11.2).
LINT=$kit_src/bin/job-lint.sh
out=$(bash "$LINT" "$agents_src"/*/jobs/*/CONTEXT.md 2>&1); check "job-lint: the template's jobs pass" "$?" "0"
mkdir -p "$tmp/lint/a" "$tmp/lint/b" "$tmp/lint/c"
printf -- '---\nkey: a\nproof: p\n---\n' >"$tmp/lint/a/CONTEXT.md"
printf -- '---\nkey: b\nobjective: "  "\nproof: p\n---\n' >"$tmp/lint/b/CONTEXT.md"
printf -- '---\nkey: c\nobjective: o\nproof: p\nenabled: maybe\n---\n' >"$tmp/lint/c/CONTEXT.md"
out=$(bash "$LINT" "$tmp/lint/a/CONTEXT.md" 2>&1); rc=$?
check "job-lint: no objective is refused" "$rc" "1"; has "job-lint: names the job and field" "$out" "job a has no objective"
out=$(bash "$LINT" "$tmp/lint/b/CONTEXT.md" 2>&1); check "job-lint: a blank objective is refused" "$?" "1"
out=$(bash "$LINT" "$tmp/lint/c/CONTEXT.md" 2>&1); rc=$?
check "job-lint: enabled must be true or false" "$rc" "1"; has "job-lint: names enabled" "$out" "enabled: is maybe"

finish
