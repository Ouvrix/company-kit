#!/bin/bash
# job-lint.sh [<job file>...]: the job record's refusal rule (S11.2). A job file with no `objective`
# or no `proof` is refused; `enabled`, when set, is true or false. With no argument, every job file
# in the repo this kit sits in (01-agents/*/jobs/*/CONTEXT.md) is checked. Exit 0: all pass.
# Exit 1: a job is refused, one line each. run-job.sh, the template's CI and the Board sync all
# apply this same rule.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
# shellcheck source=../lib/common.sh
. "$here/../lib/common.sh"
if (($# == 0)); then
  set -- "$here"/../../01-agents/*/jobs/*/CONTEXT.md
fi
bad=0; n=0
for f in "$@"; do
  [[ -f $f ]] || continue
  n=$((n + 1)); name=${f%/CONTEXT.md}; name=${name##*/}
  for k in objective proof; do
    [[ -n $(fm "$k" "$f" | tr -d '[:space:]') ]] || { echo "refused: job $name has no $k: line ($f)"; bad=1; }
  done
  en=$(fm enabled "$f" | tr -d '[:space:]')
  [[ -z $en || $en == true || $en == false ]] || { echo "refused: job $name: enabled: is $en, not true or false ($f)"; bad=1; }
done
((n > 0)) || { echo "job-lint: no job files found"; exit 1; }
((bad)) || echo "job-lint: $n job file(s) have an objective and a proof"
exit "$bad"
