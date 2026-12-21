#!/bin/bash
# test/run-all.sh: run every kit test. No network, no timers, no tmux session; each test works in
# its own temporary folder. Usage: bash test/run-all.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
bad=0
for t in "$here"/*.test.sh; do
  echo "== $(basename "$t")"
  bash "$t" || bad=$((bad + 1))
  echo
done
if ((bad == 0)); then echo "kit tests: all files passed"; else echo "kit tests: $bad file(s) failed"; exit 1; fi
