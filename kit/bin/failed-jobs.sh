#!/bin/bash
# failed-jobs.sh [--twice] [--since <UTC time>]: which jobs' runs failed, from the results log.
# Plain script, no model. A line of <state>/jobs/results.log is `<UTC> <job> <what happened>`.
#   fail      `fail: ...`, a non-zero `exit=`, or an `exit=0` whose result line doesn't say `pass`
#   good      `exit=0` with a `pass` result line, or `check ok` (the check found nothing to do)
#   ignored   dry, skipped, held, warn, watchdog and `check failed` lines: none is a run's outcome.
#             Also ignored: a run whose result line says `drafts-only` (a hand run that may not
#             write or send, so it can't reach a live proof; a person reads its drafts).
#   waiting   a `fail: check can't run ... waiting on an answer:` line: the job waits on a person's
#             setting. It is not counted as a fail and never as good: every job still waiting is
#             printed as `job <key> waiting on a person: ...` and counted in `waiting jobs: <n>` (printed when n > 0),
#             so it stays visible. A later real outcome ends the wait. Until then a fail before the wait isn't
#             counted either; it still counts for --twice if the job fails again after the wait.
# Without --twice it lists each job whose last outcome is a fail. With --twice it lists each job
# whose last two outcomes are both fails. --since counts only lines after that time.
# Only jobs with a file (01-agents/<role>/jobs/<key>/CONTEXT.md) are listed. Prints one line per job, then `failed jobs: <n>`.
# Exit 1 when the count is above 0, 0 when it is 0.
# RESULTS and KIT_TOP can be set from the environment (the tests do).
set -uo pipefail
# shellcheck source=../lib/common.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/common.sh"
twice=0 since=""
while (($#)); do
  case $1 in
  --twice) twice=1 ;;
  --since) since=${2:?--since needs a UTC time}; shift ;;
  *) echo "failed-jobs: unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done
if [[ -z ${RESULTS:-} ]]; then conf_load || exit 2; RESULTS=$STATE_DIR/jobs/results.log; fi
top=$(kit_top)
n=0; w=0
if [[ -r $RESULTS ]]; then
  out=$(awk -v twice="$twice" -v since="$since" '
    since != "" && $1 <= since { next }
    $3 ~ /^exit=/ && substr($0, index($0, " :: ") + 4) ~ /(^| )drafts-only( |$|[,;:])/ { next }
    $3 == "fail:" && index($0, "waiting on an answer:") { wait[$2] = $0; next }
    $3 == "fail:" || $3 ~ /^exit=/ || ($3 == "check" && $4 == "ok,") { delete wait[$2] }
    $3 == "fail:" { bad = 1 }
    $3 ~ /^exit=/ { bad = ($3 != "exit=0" || substr($0, index($0, " :: ") + 4) !~ / proof_after=[^ ]+ pass( |$)/) }
    $3 == "check" && $4 == "ok," { bad = 0 }
    !($3 == "fail:" || $3 ~ /^exit=/ || ($3 == "check" && $4 == "ok,")) { next }
    { prev[$2] = ($2 in last) ? last[$2] : 0; last[$2] = bad; line[$2] = $0 }
    END { for (j in last) if (last[j] && !(j in wait) && (!twice || prev[j])) print "F\t" j "\t" line[j]
          for (j in wait) print "W\t" j "\t" wait[j] }' "$RESULTS" | sort)
  while IFS=$'\t' read -r kind job line; do
    [[ -n ${job:-} ]] || continue
    # A key two roles share still counts: its runs fail until one folder is renamed.
    job_file "$top" "$KIT_DIR" "$job" >/dev/null 2>&1; (($? != 1)) || continue
    if [[ $kind == W ]]; then echo "job $job waiting on a person: ${line:0:200}"; w=$((w + 1)); continue; fi
    if ((twice)); then echo "job $job failed twice running: ${line:0:200}"; else echo "job $job last run failed: ${line:0:200}"; fi
    n=$((n + 1))
  done <<<"$out"
fi
((w)) && echo "waiting jobs: $w"
echo "failed jobs: $n"
((n == 0))
