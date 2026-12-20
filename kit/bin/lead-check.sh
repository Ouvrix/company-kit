#!/bin/bash
# lead-check.sh: the check for the lead-loop job. Plain script, no model.
# It reads the live numbers the lead starts from, so the model spends no turn fetching them:
# `open: <n>`, the stuck items, the finished items and the delivered items waiting to be accepted.
# It exits 1 on every working-hours run, so the lead always starts: with open items it closes
# them, and with an empty list it works the standing goals in goals.md.
# Exit 2 when the work list can't be read.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
"$here/worklist" open-count || exit 2
echo "stuck items:"; "$here/worklist" stuck
echo "finished items, waiting for QA:"; "$here/worklist" finished
echo "delivered items, waiting for their requester to accept:"; "$here/worklist" list delivered
exit 1
