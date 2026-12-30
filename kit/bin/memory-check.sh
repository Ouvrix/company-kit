#!/bin/bash
# memory-check.sh: the check for the memory-pass job. Plain script, no model.
# Counts the notes agents left in 04-memory/_inbox/<agent>.md that no pass has folded yet: a line
# that starts with a date (YYYY-MM-DD). Prints one line per agent file (`<file> <n>`), then
# `notes: <n>`. Folded notes live in 04-memory/_inbox/archive/, which is not counted.
# While a pull request from a memory-* branch is open, the notes on main are already folded in it (and
# its person notes already sent to Honcho), so it adds `held: ...` and exits 0: no second run.
# Exit 0 when there are none or they are held, 1 when there are some, 2 when it can't list the pull
# requests. KIT_TOP sets the folder to count in: the job counts its own branch's worktree with it.
# GH names the gh program (the tests point it at a fake).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
# shellcheck source=../lib/common.sh
. "$here/../lib/common.sh"
top=$(kit_top)
total=0
for f in "$top"/04-memory/_inbox/*.md; do
  [[ -f $f && $(basename "$f") != README.md ]] || continue
  n=$(grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2} ' "$f")
  ((n > 0)) || continue
  printf '%s %s\n' "$(basename "$f")" "$n"
  total=$((total + n))
done
echo "notes: $total"
((total == 0)) && exit 0
open=$(cd "$top" && "${GH:-gh}" pr list --state open --limit 1000 --json headRefName,url \
  --jq '.[]|select(.headRefName|startswith("memory-"))|.url' 2>/dev/null) ||
  { echo "memory-check: can't list the open pull requests, so can't tell if these notes are already folded"; exit 2; }
[[ -n $open ]] || exit 1
echo "held: an open memory pull request comes first: $(tr '\n' ' ' <<<"$open")"
