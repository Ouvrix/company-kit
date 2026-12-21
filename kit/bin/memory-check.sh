#!/bin/bash
# memory-check.sh: the check for the memory-pass job. Plain script, no model.
# Counts the notes agents left in 04-memory/_inbox/<agent>.md that no pass has folded yet: a line
# that starts with a date (YYYY-MM-DD). Prints one line per agent file (`<file> <n>`), then
# `notes: <n>`. Folded notes live in 04-memory/_inbox/archive/, which is not counted.
# Exit 0 when there are none, 1 when there are some. KIT_TOP can be set from the environment.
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
((total == 0))
