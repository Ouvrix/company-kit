#!/bin/bash
# timers-sync.sh: timers follow `main` with no person (one-folder-every-agent S11.4). The medic job's
# check runs it every 5 minutes, with no model: it fetches, and when a job file under 01-agents/ changed
# since the last applied commit it fast-forwards this clone and re-runs `bin/install-timers.sh --apply`.
#   - Does nothing, exit 0, until <state>/installed exists (a person turned the timers on first).
#   - First run (no <state>/jobs/applied-commit): records HEAD as the baseline and applies nothing.
#   - A fetch is tried at most once per FETCH_EVERY seconds (default 600, so a change lands within 15 min).
#   - The fast-forward is `--ff-only` and only when the clone is on BRANCH. When git refuses it (local commits,
#     or unsaved changes to a file the update brings), the clone is not touched. Unsaved changes to other files
#     are kept as they are and do not stop it. A refusal, another branch, or a diff that errors (the applied
#     commit is gone after a force-push) writes one `fail:` line to <state>/logs/timers-sync.log, exit 1.
#   - A successful run after a `fail:` line writes an `ok:` line, so doctor.sh's FAIL (8c) clears.
# Prints nothing (the medic's check output stays the doctor's). `origin/main` wins; `off-<key>` files
# are read by the timers themselves (S11.6), not here.
# Test seams: KIT_CONF, KIT_TOP, FETCH_EVERY, INSTALL_TIMERS.
set -uo pipefail
# shellcheck source=../lib/common.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/common.sh"
conf_load || exit 2
[[ -f $STATE_DIR/installed ]] || exit 0
# The medic job runs this from its own detached worktree (run-job.sh step 4). Timers follow the shared
# clone, so hand over to the clone's copy.
here=$(git -C "$KIT_DIR" rev-parse --show-toplevel 2>/dev/null)
if [[ -z ${KIT_TOP:-} && -n $here && $here == "$(cd "$STATE_DIR" && pwd -P)/wt/"* ]]; then
  exec bash "$REPO_DIR/${KIT_DIR#"$here"/}/bin/timers-sync.sh"
fi
top=$(kit_top); J=$STATE_DIR/jobs; mkdir -p "$J" "$STATE_DIR/logs"
L=$STATE_DIR/logs/timers-sync.log
log() { printf '%s %s\n' "$(now_iso)" "$(tr '\n' ' ' <<<"$*")" >>"$L"; }
# A run that ends well: when the log's last line is a fail, say it recovered, so the doctor's FAIL clears.
done_ok() { [[ -f $L && $(tail -n 1 "$L") == *" fail: "* ]] && log "ok: in sync at ${1:0:10}"; exit 0; }
git -C "$top" rev-parse --git-dir >/dev/null 2>&1 || exit 0
applied=$J/applied-commit
[[ -s $applied ]] || { git -C "$top" rev-parse HEAD >"$applied" 2>/dev/null; log "baseline: $(cat "$applied")"; exit 0; }

# Fetch, rate-limited.
stamp=$J/last-fetch; now=$(date +%s); last=0
[[ -f $stamp ]] && read -r last <"$stamp"; [[ $last =~ ^[0-9]+$ ]] || last=0
if ((now - last >= ${FETCH_EVERY:-600})); then
  if err=$(git -C "$top" fetch --quiet origin "$BRANCH" 2>&1); then echo "$now" >"$stamp"
  else log "fail: git fetch: ${err:0:200}"; exit 1; fi
fi
remote=$(git -C "$top" rev-parse "origin/$BRANCH" 2>/dev/null) || exit 0
base=$(cat "$applied")
[[ $base == "$remote" ]] && done_ok "$remote"
# Did a job file change between what the timers were applied from and origin/main?
# The clone must sit on BRANCH, or the fast-forward below would move some other branch.
cur=$(git -C "$top" symbolic-ref --short HEAD 2>/dev/null)
if [[ $cur != "$BRANCH" ]]; then log "fail: $top is on '${cur:-detached HEAD}', not $BRANCH"; exit 1; fi
if ! changed=$(git -C "$top" diff --name-only "$base" "$remote" -- ':(glob)01-agents/**/jobs/**' 2>&1); then
  log "fail: git diff ${base:0:10}..${remote:0:10}: ${changed:0:200}"; exit 1
fi
if [[ -z $changed ]]; then
  # No schedule change: still follow, so the next diff is small. A refused fast-forward is a fail here too.
  if ! err=$(git -C "$top" merge --ff-only --quiet "$remote" 2>&1); then
    log "fail: can't fast-forward $top to origin/$BRANCH: ${err:0:200}"; exit 1
  fi
  echo "$remote" >"$applied"; done_ok "$remote"
fi
if ! err=$(git -C "$top" merge --ff-only --quiet "$remote" 2>&1); then
  log "fail: can't fast-forward $top to origin/$BRANCH: ${err:0:200}"; exit 1
fi
if err=$(bash "${INSTALL_TIMERS:-$KIT_DIR/bin/install-timers.sh}" --apply 2>&1); then
  echo "$remote" >"$applied"; log "applied: ${remote:0:10}, $(wc -l <<<"$changed" | tr -d ' ') job file(s) changed"
else
  log "fail: install-timers --apply: ${err:0:200}"; exit 1
fi
