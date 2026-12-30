#!/bin/bash
# retro-check.sh: the check for the retro job. Plain script, no model.
# The retro is due when either is true:
#   - weekly: no retro model run is in the results log for the last 7 days;
#   - a job has failed twice running since the last retro, that retro is over 24 hours old, and
#     the failure's reason is new (one the log showed before that retro was already read);
#   - a scheduled job has written nothing to the results log for 7 days (its timer may be gone),
#     the log itself is over 7 days old, and the last retro is over 24 hours old (#464 fix 11).
#     A job with an off switch (<state>/jobs/off-<key>, or <state>/jobs/off) or `enabled: false` is left out.
# Prints one line per reason; a silent job's line starts `alarm:`. Exit 1 when the retro is due, 0 when it is not.
# RESULTS, KIT_TOP and NOW (epoch seconds) can be set from the environment (the tests do).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
# shellcheck source=../lib/common.sh
. "$here/../lib/common.sh"
if [[ -z ${RESULTS:-} ]]; then conf_load || exit 2; RESULTS=$STATE_DIR/jobs/results.log; fi
export RESULTS
now=${NOW:-$(date -u +%s)}
top=$(kit_top)
week_ago=$(iso_from_epoch $((now - 604800)))
# Silent jobs: scheduled, not switched off, and no line in the log for a week.
silent() {
  [[ -r $RESULTS ]] || return 0
  local first f key sched lastrun offdir
  first=$(head -n 1 "$RESULTS" | awk '{print $1}')
  [[ -n $first && $first < $week_ago ]] || return 0
  offdir=$(dirname "$RESULTS")
  [[ -f $offdir/off ]] && return 0
  while IFS= read -r f; do
    [[ -f $f ]] || continue
    key=$(fm key "$f"); sched=$(fm schedule "$f")
    [[ -n $key && -n $sched && ! -f $offdir/off-$key ]] || continue
    job_paused "$f" && continue
    lastrun=$(awk -v k="$key" '$2 == k && $1 > t { t = $1 } END { print t }' "$RESULTS")
    [[ -n $lastrun && ! $lastrun < $week_ago ]] && continue
    printf 'alarm: job %s has written nothing to the results log since %s; check its timer (doctor.sh)\n' "$key" "${lastrun:-the log began}"
  done < <(job_files "$top" "$KIT_DIR")
}
silent_jobs=$(silent)
last=""
[[ -r $RESULTS ]] && last=$(awk '$2 == "retro" && $3 ~ /^exit=/ { t = $1 } END { print t }' "$RESULTS")
if [[ -z $last || $last < $(iso_from_epoch $((now - 604800))) ]]; then
  echo "weekly: last retro run was ${last:-never}"
  [[ -n $silent_jobs ]] && printf '%s\n' "$silent_jobs"
  "$here/failed-jobs.sh" --twice ${last:+--since "$last"}
  exit 1
fi
# A `fail:` whose reason the log already showed for that job at or before the last retro is a cause
# that retro already read and proposed a fix for: it waits on that fix or on a person, not on a
# new retro. Only a job with a new reason makes the retro due (2026-12-19: the retro re-ran a day
# later on the same Apple Mail -1712 failure).
new_failures() {
  local l job reason
  while IFS= read -r l; do
    [[ $l == job\ * && $l != *" waiting on a person: "* ]] || continue
    job=${l#job }; job=${job%% *}
    reason=${l#*" $job fail: "}
    # grep reads to the end (no -q): closing the pipe early fails awk under pipefail on a long log.
    if [[ $reason != "$l" ]] &&
      awk -v t="$last" -v j="$job" '$1 <= t && $2 == j && $3 == "fail:"' "$RESULTS" | grep -F -- "fail: ${reason:0:80}" >/dev/null; then
      continue
    fi
    echo "$l"
  done
}
if [[ $last < $(iso_from_epoch $((now - 86400))) ]]; then
  [[ -n $silent_jobs ]] && { printf '%s\n' "$silent_jobs"; exit 1; }
  if ! out=$("$here/failed-jobs.sh" --twice --since "$last"); then
    fresh=$(new_failures <<<"$out")
    [[ -n $fresh ]] && { echo "$fresh"; exit 1; }
  fi
fi
echo "retro not due: last run $last"
