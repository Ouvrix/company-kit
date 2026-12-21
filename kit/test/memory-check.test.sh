#!/bin/bash
# Tests bin/memory-check.sh (the memory-pass job's check) and the job file's dry run.
# Run: bash test/memory-check.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"

top=$tmp/top; mkdir -p "$top/04-memory/_inbox/archive" "$top/kit"
CHK=$kit_src/bin/memory-check.sh
export KIT_TOP=$top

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

# The job file is front-matter complete, has no schedule (no timer before its proof test), and its check exists.
job=$agents_src/lead/jobs/memory-pass/CONTEXT.md
front=$(awk 'NR==1 && /^---/ { f = 1; next } f && /^---/ { exit } f' "$job")
has "job: key" "$front" "key: memory-pass"
has "job: check" "$front" "check: \"bin/memory-check.sh\""
hasnt "job: no schedule until the proof test passes" "$front" "schedule:"
has "job: names Honcho and 04-memory" "$(cat "$job")" "04-memory/<topic>.md"
check "job: the check script is executable" "$([[ -x $CHK ]] && echo yes)" "yes"
finish
