#!/bin/bash
# run-workers.sh: a thin wrapper over the kit's bin/workers.sh. It adds one thing, the worker's own
# git worktree; starting, the cap, the seat, the log and stopping are all workers.sh's. Works on
# macOS and Linux (WSL). Run from inside the company's repo, where the kit is at kit/.
#   run-workers.sh start <name> <brief-file> [routine|heavy] [--seat primary|backup]
#                                new worktree + branch worker/<name> beside the repo, then
#                                `workers.sh start ... --dir <worktree>`; refused at MAX_WORKERS
#   run-workers.sh list          the running workers
#   run-workers.sh show <name>   running or finished, then the end of its log (its result)
#   run-workers.sh stop <name>   stop it and what it started; the worktree stays
#   run-workers.sh remove <name> [--force]   delete the worktree (the branch stays); refuses
#                                uncommitted work unless --force
# Seats are named in kit.conf (CLAUDE_CONFIG_DIR, CLAUDE_CONFIG_DIR_BACKUP); no token is passed down.
# Exit codes are workers.sh's. Test seam: WORKERS_SH.
set -uo pipefail
top=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "run from inside the company's git clone" >&2; exit 2; }
WK=${WORKERS_SH:-$top/kit/bin/workers.sh}
[[ -r $WK ]] || { echo "no kit at $WK" >&2; exit 2; }
repo=$(basename "$top")
valid() { [[ ${1:-} =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; }
wt_of() { echo "$(dirname "$top")/$repo-worker-$1"; }

cmd=${1:-}; shift || true
case $cmd in
start)
  name=${1:-} brief=${2:-}
  valid "$name" && [[ -r $brief ]] || { echo "usage: run-workers.sh start <name> <brief-file> [routine|heavy] [--seat primary|backup]" >&2; exit 2; }
  brief=$(cd "$(dirname "$brief")" && pwd -P)/$(basename "$brief"); shift 2
  wt=$(wt_of "$name")
  [[ -e $wt ]] && { echo "refused: $wt exists (remove $name first)" >&2; exit 1; }
  # A branch kept from an earlier worker of this name is continued; otherwise a new one from HEAD.
  newbranch=0
  if git -C "$top" show-ref -q --verify "refs/heads/worker/$name"; then add=("$wt" "worker/$name"); else newbranch=1; add=(-b "worker/$name" "$wt" HEAD); fi
  git -C "$top" worktree add -q "${add[@]}" >/dev/null 2>&1 || { echo "refused: could not make the worktree $wt" >&2; exit 1; }
  bash "$WK" start "$name" "$brief" "$@" --dir "$wt"; rc=$?
  if ((rc != 0)); then
    git -C "$top" worktree remove --force "$wt" 2>/dev/null
    ((newbranch)) && git -C "$top" branch -D "worker/$name" >/dev/null 2>&1
    exit "$rc"
  fi
  echo "worktree: $wt (branch worker/$name)" ;;
list) bash "$WK" list ;;
show) valid "${1:-}" || { echo "usage: run-workers.sh show <name>" >&2; exit 2; }; bash "$WK" show "$1" ;;
stop) valid "${1:-}" || { echo "usage: run-workers.sh stop <name>" >&2; exit 2; }; bash "$WK" stop "$1" ;;
remove)
  valid "${1:-}" || { echo "usage: run-workers.sh remove <name> [--force]" >&2; exit 2; }
  wt=$(wt_of "$1")
  [[ -d $wt ]] || { echo "unknown worker worktree: $wt" >&2; exit 1; }
  if [[ $(bash "$WK" show "$1" 2>/dev/null | head -n 1) == running ]]; then echo "refused: $1 is running, stop it first" >&2; exit 1; fi
  if [[ -n $(git -C "$wt" status --porcelain 2>/dev/null) && ${2:-} != --force ]]; then
    echo "refused: $wt has uncommitted work; commit it, or run remove $1 --force to throw it away" >&2; exit 1
  fi
  git -C "$top" worktree remove --force "$wt" && echo "removed: $1 (branch worker/$1 kept)" ;;
*) echo "usage: run-workers.sh start <name> <brief-file> [routine|heavy] [--seat primary|backup] | list | show <name> | stop <name> | remove <name> [--force]" >&2; exit 2 ;;
esac
