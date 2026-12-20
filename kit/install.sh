#!/bin/bash
# install.sh: prepare this machine for the kit. Safe to run again.
# It writes only inside the kit folder (kit.conf, goals.md) and the run-state folder. It checks the
# programs the kit needs, shows the timers it would install, and prints the next commands. It
# loads no timer and starts no session: you do that with the commands it prints.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
# shellcheck source=lib/common.sh
. "$here/lib/common.sh"

if [[ ! -e $KIT_CONF ]]; then
  cp "$here/kit.conf.example" "$KIT_CONF"
  echo "Wrote $KIT_CONF from the example."
  echo "Fill in every line of it, then run this again."
  exit 0
fi
conf_load || exit 2
[[ -e $here/goals.md ]] || { cp "$here/goals.example.md" "$here/goals.md"; echo "Wrote $here/goals.md from the example: fill in the client's goals."; }

missing=0
tool=""; [[ $WORKLIST_ADAPTER == github ]] && tool=${GH:-gh}
for p in "$CLAUDE_BIN" git tmux jq $tool; do
  if command -v "$p" >/dev/null 2>&1; then echo "ok    $p"; else echo "FAIL  $p is not installed or not on the PATH"; missing=1; fi
done
[[ -f $here/adapters/$WORKLIST_ADAPTER.sh ]] ||
  { echo "FAIL  adapters/$WORKLIST_ADAPTER.sh is not built yet: only its written spec exists. Use github, or build the adapter from the spec."; missing=1; }
((missing)) && { echo "Install what failed, then run this again."; exit 1; }

mkdir -p "$STATE_DIR/jobs" "$STATE_DIR/logs" "$STATE_DIR/keeper" "$STATE_DIR/work" "$STATE_DIR/wt"
echo "Run state is in $STATE_DIR."
echo
"$here/bin/install-timers.sh" --print
cat <<EOF

Next, in this order (INSTALL.md explains each step and its check):
  1. $here/bin/worklist setup
  2. $here/bin/worklist open-count
  3. $here/bin/run-job.sh medic --dry        then each other job with --dry
  4. $here/bin/run-job.sh medic              then each other job once by hand; fix what breaks
  5. $here/bin/install-timers.sh --apply
  6. $here/doctor.sh
  7. Restart the machine, wait two minutes, and run $here/doctor.sh again.
EOF
