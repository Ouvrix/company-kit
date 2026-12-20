#!/bin/bash
# pm-check.sh: the check for the pm-pass job. Plain script, no model.
# Prints what `bin/worklist stuck` prints (one line per stuck item, then `count: <n>`), then what
# bin/failed-jobs.sh prints (one line per job whose last run failed, then `failed jobs: <n>`).
# Exit 0 when both numbers are 0, 1 when either is above 0, 2 when the work list can't be read.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
"$here/worklist" stuck; s=$?
"$here/failed-jobs.sh"; f=$?
((s == 2)) && exit 2
((s == 0 && f == 0))
