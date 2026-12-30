#!/bin/bash
# Tests that the five real job files run through bin/run-job.sh --dry: each job's check command
# resolves from the job's worktree, reaches the work list only through bin/worklist, and gets the
# model, tools and timer its front matter asks for. No model is called.
# Run: bash test/jobs.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"

mkdir -p "$tmp/repo/kit"; cp -R "$kit_src/bin" "$kit_src/lib" "$tmp/repo/kit/"
if ((own_jobs)); then echo "skip: this company has its own jobs, so only job-lint is tested"; else
mkdir -p "$tmp/fake" "$tmp/fix"
cp -R "$kit_src/adapters" "$tmp/repo/kit/"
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
[[ "$1 $2" == "pr list" ]] && exec jq -r "$q" "$FIX/prs.json"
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

# --- memory-pass (#557): an open memory-* pull request holds the whole run, so no note is folded or sent twice.
mkdir -p "$tmp/repo/04-memory/_inbox"
echo '2026-12-20 Dana prefers short replies (source: chat)' >"$tmp/repo/04-memory/_inbox/lead.md"
git -C "$tmp/repo" add 04-memory
git -C "$tmp/repo" -c user.name=test -c user.email=test@example.com commit -q -m "a note"
git -C "$tmp/repo" push -q origin main
echo '[]' >"$FIX/prs.json"
out=$(bash "$RUN" memory-pass --dry)
has "memory-pass: the check hands the note to the model" "$out" "notes: 1"
has "memory-pass: the run may use Honcho" "$out" "tools: Bash Read Edit Write Grep Glob WebFetch mcp__plugin_honcho_honcho"
echo '[{"headRefName":"memory-2026-12-25","url":"https://example.com/pull/2"}]' >"$FIX/prs.json"
bash "$RUN" memory-pass; rc=$?
has "memory-pass: held while its pull request is open, no model run" "$(tail -n 1 "$LOG") $rc" \
  "memory-pass check ok, no model run: held: an open memory pull request comes first: https://example.com/pull/2"

# --- With an empty list: pm-pass and qa-gate start no model; the lead still starts, for the goals.
echo '[]' >"$FIX/issues.json"
bash "$RUN" pm-pass; rc=$?
has "empty list: pm-pass ends at its check" "$(tail -n 1 "$LOG") $rc" "pm-pass check ok, no model run: failed jobs: 0 0"
bash "$RUN" qa-gate; rc=$?
has "empty list: qa-gate ends at its check" "$(tail -n 1 "$LOG") $rc" "qa-gate check ok, no model run: count: 0 0"
out=$(bash "$RUN" lead-loop --dry)
has "empty list: the lead still starts" "$out" "open: 0"
check "no model was called in this file" "$(if [[ -e $tmp/fake/calls ]]; then echo called; else echo none; fi)" "none"
fi

# --- bin/job-lint.sh: the rule CI runs in the template and in a client's repo (S11.2).
LINT=$kit_src/bin/job-lint.sh
((own_jobs)) || { out=$(bash "$LINT" "$agents_src"/*/jobs/*/CONTEXT.md 2>&1); check "job-lint: the template's jobs pass" "$?" "0"; }
mkdir -p "$tmp/lint/a" "$tmp/lint/b" "$tmp/lint/c"
printf -- '---\nkey: a\nproof: p\n---\n' >"$tmp/lint/a/CONTEXT.md"
printf -- '---\nkey: b\nobjective: "  "\nproof: p\n---\n' >"$tmp/lint/b/CONTEXT.md"
printf -- '---\nkey: c\nobjective: o\nproof: p\nenabled: maybe\n---\n' >"$tmp/lint/c/CONTEXT.md"
out=$(bash "$LINT" "$tmp/lint/a/CONTEXT.md" 2>&1); rc=$?
check "job-lint: no objective is refused" "$rc" "1"; has "job-lint: names the job and field" "$out" "job a has no objective"
out=$(bash "$LINT" "$tmp/lint/b/CONTEXT.md" 2>&1); check "job-lint: a blank objective is refused" "$?" "1"
out=$(bash "$LINT" "$tmp/lint/c/CONTEXT.md" 2>&1); rc=$?
check "job-lint: enabled must be true or false" "$rc" "1"; has "job-lint: names enabled" "$out" "enabled: is maybe"
# A pause the kit can't read is refused, not run as if on (#924); an empty `enabled:` is unset.
for v in 'enabled : false' '  enabled: false' 'Enabled: false' 'enabled: False' 'enabled: false # Dana'; do
  printf -- '---\nkey: c\nobjective: o\nproof: p\n%s\n---\n' "$v" >"$tmp/lint/c/CONTEXT.md"
  bash "$LINT" "$tmp/lint/c/CONTEXT.md" >/dev/null 2>&1; check "job-lint: [$v] is refused" "$?" "1"
done
for v in 'enabled: false' 'enabled: "true"' 'enabled:' 'name: what enabled: means'; do
  printf -- '---\nkey: c\nobjective: o\nproof: p\n%s\n---\nenabled : x\n' "$v" >"$tmp/lint/c/CONTEXT.md"
  bash "$LINT" "$tmp/lint/c/CONTEXT.md" >/dev/null 2>&1; check "job-lint: [$v] passes" "$?" "0"
done
# S11.7: a job's `spec:` must name a file in the repo and a heading in it.
mkdir -p "$tmp/repo/00-company/specs" "$tmp/lint/d" "$tmp/lint/e" "$tmp/lint/f"
printf '# Lead\n\n## Morning Brief\n' >"$tmp/repo/00-company/specs/lead.md"
for x in "d:lead.md#morning-brief" "e:nobody.md#x" "f:lead.md#no-such"; do
  printf -- '---\nkey: %s\nobjective: o\nproof: p\nspec: 00-company/specs/%s\n---\n' "${x%%:*}" "${x#*:}" >"$tmp/lint/${x%%:*}/CONTEXT.md"
done
bash "$tmp/repo/kit/bin/job-lint.sh" "$tmp/lint/d/CONTEXT.md" >/dev/null 2>&1; check "job-lint: a spec: that resolves passes" "$?" "0"
out=$(bash "$tmp/repo/kit/bin/job-lint.sh" "$tmp/lint/e/CONTEXT.md" 2>&1); check "job-lint: a missing spec file is refused" "$?" "1"; has "job-lint: names the spec file" "$out" "nobody.md is not a file"
out=$(bash "$tmp/repo/kit/bin/job-lint.sh" "$tmp/lint/f/CONTEXT.md" 2>&1); check "job-lint: a missing section is refused" "$?" "1"; has "job-lint: names the section" "$out" "no section #no-such"
# A note after the section, and a job that follows no spec.
sl() { printf -- '---\nkey: g\nobjective: o\nproof: p\nspec: "%s"\n---\n' "$1" >"$2"; bash "$tmp/repo/kit/bin/job-lint.sh" "$2" 2>&1; }
mkdir -p "$tmp/lint/g" "$tmp/wt/00-company/specs" "$tmp/wt/01-agents/lead/jobs/g"; g=$tmp/lint/g/CONTEXT.md
sl "00-company/specs/lead.md#morning-brief (weekdays) and #later: first pass" "$g" >/dev/null; check "job-lint: a note after the section is allowed" "$?" "0"
sl "00-company/specs/lead.md#no-such (weekdays)" "$g" >/dev/null; check "job-lint: a wrong section with a note is still refused" "$?" "1"
sl "none: kit machinery, not a staff job" "$g" >/dev/null; check "job-lint: none with a reason passes" "$?" "0"
sl "none yet: the Director has not agreed one" "$g" >/dev/null; check "job-lint: none yet with a reason passes" "$?" "0"
sl "none:" "$g" >/dev/null; check "job-lint: none with no reason is refused" "$?" "1"
printf '# Lead\n\n**What good looks like (day/night):**\nCalm.\n\n**The job:** answer mail.\nA **note:** in a line\n' >"$tmp/repo/00-company/specs/bold.md"
sl "00-company/specs/bold.md#what-good-looks-like" "$g" >/dev/null; check "job-lint: a bold label is a section, its brackets left out" "$?" "0"
sl "00-company/specs/bold.md#the-job" "$g" >/dev/null; check "job-lint: a bold label with its text on the same line" "$?" "0"
sl "00-company/specs/bold.md#note" "$g" >/dev/null; check "job-lint: a bold word inside a line is no section" "$?" "1"
printf '# New\n\n## Only On Main\n' >"$tmp/wt/00-company/specs/new.md"
sl "00-company/specs/new.md#only-on-main" "$tmp/wt/01-agents/lead/jobs/g/CONTEXT.md" >/dev/null; check "job-lint: the spec is read in the job's own repo, not the kit's" "$?" "0"

finish
