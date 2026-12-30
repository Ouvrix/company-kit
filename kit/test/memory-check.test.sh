#!/bin/bash
# Tests bin/memory-check.sh (the memory-pass job's check) and the job file's dry run.
# Run: bash test/memory-check.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"

top=$tmp/top; mkdir -p "$top/04-memory/_inbox/archive" "$top/kit"
CHK=$kit_src/bin/memory-check.sh
export KIT_TOP=$top
# Fake gh: `pr list` answers from a fixture with the real jq. No fixture means gh is signed out.
mkdir -p "$tmp/fake"
cat >"$tmp/fake/gh" <<'F'
#!/bin/bash
[[ "$1 $2" == "pr list" && -f $PRS ]] || exit 1
q=; while (($#)); do [[ $1 == --jq ]] && q=$2; shift; done
jq -r "$q" "$PRS"
F
chmod +x "$tmp/fake/gh"
export GH=$tmp/fake/gh PRS=$tmp/prs.json
echo '[{"headRefName":"jonas/1-memory-work","url":"https://example.com/pull/1"}]' >"$PRS"

out=$(bash "$CHK"); rc=$?
check "no inbox files: notes 0, exit 0" "$(tr '\n' ';' <<<"$out") $rc" "notes: 0; 0"

printf '# Memory inbox\n2026-12-01 not a note, the README\n' >"$top/04-memory/_inbox/README.md"
printf '2026-12-19 Supplier A raised the price (source: email)\nfree text\n2026-12-20 Dana prefers short replies (source: chat)\n' >"$top/04-memory/_inbox/sales.md"
printf '2026-12-20 The shop closes at 17:00 (source: site)\n' >"$top/04-memory/_inbox/lead.md"
printf '2026-11-01 already folded (source: x)\n' >"$top/04-memory/_inbox/archive/sales.md"
out=$(bash "$CHK"); rc=$?
check "counts dated lines per agent, not the README or the archive" "$(tr '\n' ';' <<<"$out") $rc" "lead.md 1;sales.md 2;notes: 3; 1"

: >"$top/04-memory/_inbox/sales.md"; : >"$top/04-memory/_inbox/lead.md"
out=$(bash "$CHK"); rc=$?
check "all folded: notes 0, exit 0" "$(tr '\n' ';' <<<"$out") $rc" "notes: 0; 0"

# --- The night's own pull request (#557). A real repo: two notes on main, folded on a memory-* branch.
g() { git -C "$tmp/co" -c user.name=test -c user.email=test@example.com "$@"; }
mkdir -p "$tmp/co/04-memory/_inbox"
printf '2026-12-19 Supplier A raised the price (source: email)\n2026-12-20 Dana prefers short replies (source: chat)\n' >"$tmp/co/04-memory/_inbox/lead.md"
git init -q "$tmp/co"; g checkout -q -b main; g add -A; g commit -q -m notes
g worktree add -q -b memory-2026-12-25 "$tmp/pr" main
mkdir -p "$tmp/pr/04-memory/_inbox/archive"
mv "$tmp/pr/04-memory/_inbox/lead.md" "$tmp/pr/04-memory/_inbox/archive/lead.md"
git -C "$tmp/pr" -c user.name=test -c user.email=test@example.com add -A
git -C "$tmp/pr" -c user.name=test -c user.email=test@example.com commit -q -m folded
out=$(KIT_TOP=$tmp/pr bash "$CHK"); rc=$?
check "on the pull request's branch the folded notes count 0" "$(tr '\n' ';' <<<"$out") $rc" "notes: 0; 0"
out=$(KIT_TOP=$tmp/co bash "$CHK"); rc=$?
check "on main they still count, and with no memory-* pull request open the job runs" "$(tr '\n' ';' <<<"$out") $rc" "lead.md 2;notes: 2; 1"
echo '[{"headRefName":"memory-2026-12-25","url":"https://example.com/pull/2"}]' >"$PRS"
out=$(KIT_TOP=$tmp/co bash "$CHK"); rc=$?
has "open memory-* pull request: the count is still shown" "$out" "notes: 2"
has "open memory-* pull request: held, with its link" "$out" "held: an open memory pull request comes first: https://example.com/pull/2"
check "open memory-* pull request: exit 0, so no second run folds or sends the notes" "$rc" "0"
rm "$PRS"
out=$(KIT_TOP=$tmp/co bash "$CHK"); rc=$?
check "pull requests can't be listed: exit 2, so no model starts" "$rc" "2"

check "job: the check script is executable" "$([[ -x $CHK ]] && echo yes)" "yes"
check "kit.conf: HONCHO_WORKSPACE is a known key" "$(export KIT_CONF=$tmp/kit.conf; write_conf "$KIT_CONF" "HONCHO_WORKSPACE=acme"; . "$kit_src/lib/common.sh"; conf_load && echo "$HONCHO_WORKSPACE")" "acme"

# The job file is front-matter complete and its check exists. The template's has no schedule: a company adds
# it after its own proof night, so a company's own copy may have one.
if ((own_jobs)); then echo "skip: this company has its own jobs"; finish; exit; fi
job=$agents_src/lead/jobs/memory-pass/CONTEXT.md
front=$(awk 'NR==1 && /^---/ { f = 1; next } f && /^---/ { exit } f' "$job")
has "job: key" "$front" "key: memory-pass"
has "job: check" "$front" "check: \"bin/memory-check.sh\""
[[ $agents_src != */company-template/* ]] || hasnt "job: no schedule in the template" "$front" "schedule:"
check "job: tools are the kit's default list plus Honcho" "$(sed -n 's/^tools: "\(.*\)"$/\1/p' <<<"$front")" \
  "$(sed -n 's/^ALLOWED_TOOLS=//p' "$kit_src/kit.conf.example") mcp__plugin_honcho_honcho"
has "job: step 9 counts on the pull request's branch" "$(cat "$job")" 'KIT_TOP=<your worktree from step 2> bin/memory-check.sh'
steps=$(tr '\n' ' ' <"$job" | tr -s ' ')
# shellcheck disable=SC2016 # the backticks are the job file's own text
has "job: reads the Honcho workspace before the first write" "$steps" 'Before the first Honcho write, call `mcp__plugin_honcho_honcho__get_config`'
has "job: another workspace, or none named, gets nothing" "$steps" 'If they differ, or the line is empty or missing, write nothing to Honcho, leave every person note in the inbox'
# shellcheck disable=SC2016 # the backticks are the job file's own text
has "job: looks a note up before it sends it (#871)" "$steps" 'look each person note up before you send it: call `mcp__plugin_honcho_honcho__query_conclusions`'
has "job: a note already there is not sent again" "$steps" 'send nothing and count the note as already there'
fmt='- <fact> (source: <where>; learned <date>; review: <date>)'
has "job: the fact format labels the date learned" "$steps" "$fmt"
has "04-memory/README.md: the same fact format" "$(tr '\n' ' ' <"$agents_src/../04-memory/README.md")" "$fmt"
has "job: names Honcho and 04-memory" "$(cat "$job")" "04-memory/<topic>.md"
finish
