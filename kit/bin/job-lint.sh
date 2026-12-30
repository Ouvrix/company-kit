#!/bin/bash
# job-lint.sh [<job file>...]: the job record's refusal rule (S11.2). A job file with no `objective`
# or no `proof` is refused; `enabled`, when set, is true or false; `spec`, when set, starts with
# `00-company/specs/<person>.md#<section>`, which must name a file in the job's repo and a section in
# it: a # heading, or a line that starts with a bold label (`**The job:** ...`). The section's words in
# brackets or after a slash may be left out. Words after a space in `spec` are a note for the reader.
# `none: <why>` or `none yet: <why>` says the job follows no spec. With no argument, every job file in the repo this kit sits in
# (01-agents/*/jobs/*/CONTEXT.md) is checked. Exit 0: all pass.
# Exit 1: a job is refused, one line each. run-job.sh, the template's CI and the Board sync all
# apply this same rule.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
# shellcheck source=../lib/common.sh
. "$here/../lib/common.sh"
if (($# == 0)); then
  set -- "$here"/../../01-agents/*/jobs/*/CONTEXT.md
fi
kit_root=$(cd "$here/../.." && pwd -P)
bad=0; n=0
for f in "$@"; do
  [[ -f $f ]] || continue
  n=$((n + 1)); name=${f%/CONTEXT.md}; name=${name##*/}
  for k in objective proof; do
    [[ -n $(fm "$k" "$f" | tr -d '[:space:]') ]] || { echo "refused: job $name has no $k: line ($f)"; bad=1; }
  done
  en=$(fm enabled "$f" | tr -d '[:space:]')
  [[ -z $en || $en == true || $en == false ]] || { echo "refused: job $name: enabled: is $en, not true or false ($f)"; bad=1; }
  # fm reads only `enabled:` at the start of a line. YAML, and so the Board, also reads `enabled : false`.
  [[ -n $en ]] || ! awk 'NR > 1 && /^---/ { exit } tolower($0) ~ /^[ \t]*["\047]?enabled["\047]?[ \t]*:[ \t]*[^ \t\r]/ { f = 1 } END { exit !f }' "$f" ||
    { echo "refused: job $name: the enabled line can't be read; write enabled: true or enabled: false ($f)"; bad=1; }
  sp=$(fm spec "$f" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/^"//; s/"$//')
  if [[ $sp =~ ^none(\ yet)?:\ *[^\ ] ]]; then sp=; fi
  if [[ -n $sp ]]; then
    # The spec is read in the job's own repo: run-job.sh lints a job in its worktree, not in the kit's clone.
    root=$kit_root; [[ /$f == */01-agents/*/jobs/*/CONTEXT.md ]] && root=$(cd "$(dirname "$f")/../../../.." && pwd -P)
    sp=${sp%%[[:space:]]*}; sp=${sp%[:,;]}
    sf=${sp%%#*}; sec=; [[ $sp == *#* ]] && sec=${sp#*#}
    if [[ ! -f $root/$sf ]]; then
      echo "refused: job $name: spec: $sf is not a file in the repo ($f)"; bad=1
    elif [[ -n $sec ]] && ! sed -nE 's/^#+[[:space:]]+//p; s/^\*\*([^*]+)(:\*\*|\*\*:).*$/\1/p' "$root/$sf" \
        | sed -E 'p; s/[[:space:]]*(\(|\/).*$//' | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9 _-]//g; s/ /-/g' | grep -qxF "$sec"; then
      echo "refused: job $name: spec: has no section #$sec in $sf ($f)"; bad=1
    fi
  fi
done
((n > 0)) || { echo "job-lint: no job files found"; exit 1; }
((bad)) || echo "job-lint: $n job file(s) have an objective and a proof"
exit "$bad"
