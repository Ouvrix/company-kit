#!/usr/bin/env bash
# plan-status.sh: where are we on a plan? Counts the boxes in PLAN.md (#508, step S2.3).
#
#   plan-status.sh [--check] [<plan>...]
#
# <plan> is a plan folder, a PLAN.md, or a plan's folder name (looked up under 12-plans/, or 02-plans/ in a
# company folder). With no argument it reports every folder plan in 03-implementing and 04-finished there.
# --steps prints one tab-separated line per step instead of the report, in plan order:
# id, 1 if ticked or 0, text, test (empty if none). plan-runner reads this; one parser serves both.
# --check exits 1 when a plan breaks its own rules: a ticked step with no evidence file
# `evidence/<step>-*` (non-empty), a ticked step whose verdict is rejected, a plan in
# 04-finished with an unticked step, or a "Where we are" section whose dated count is missing or
# wrong (copy the "Where we are line" of the report into it). Plain runs always exit 0 unless the plan can't be read.
set -u

here=$(cd "$(dirname "$0")" && pwd)
# Ouvrix keeps plans in 12-plans/ and the script in 15-tools/plan-status/. A company's own folder
# (03-onboarding/company-template) keeps them in 02-plans/ and the script in .claude/skills/plan-status/.
root=${PLAN_STATUS_ROOT:-}
if [ -z "$root" ]; then
  for c in "$here/../.." "$here/../../.."; do
    if [ -d "$c/12-plans" ] || [ -d "$c/02-plans" ]; then root=$(cd "$c" && pwd); break; fi
  done
fi
[ -n "$root" ] || root=$(cd "$here/../.." && pwd)
if [ -d "$root/12-plans" ]; then plans_dir=12-plans; else plans_dir=02-plans; fi
check=0
steps=0
plans=()
for a in "$@"; do
  case $a in
    --check) check=1 ;;
    --steps) steps=1 ;;
    -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "plan-status: unknown option $a" >&2; exit 2 ;;
    *) plans+=("$a") ;;
  esac
done

resolve() { # print the PLAN.md for an argument, or nothing
  local a=$1 f
  if [ -f "$a" ]; then echo "$a"; return; fi
  if [ -f "$a/PLAN.md" ]; then echo "$a/PLAN.md"; return; fi
  for f in "$root/$plans_dir"/*/"$a"/PLAN.md; do [ -f "$f" ] && { echo "$f"; return; }; done
}

if [ ${#plans[@]} -eq 0 ]; then
  for f in "$root/$plans_dir"/03-implementing/*/PLAN.md "$root/$plans_dir"/04-finished/*/PLAN.md; do
    [ -f "$f" ] && plans+=("$f")
  done
  if [ ${#plans[@]} -eq 0 ]; then echo "plan-status: no folder plans found"; exit 0; fi
fi

rc=0
for p in "${plans[@]}"; do
  file=$(resolve "$p")
  if [ -z "$file" ]; then echo "plan-status: no plan named '$p'" >&2; rc=2; continue; fi
  dir=$(dirname "$file")
  stage=$(basename "$(dirname "$dir")")
  # Non-empty evidence files, one name per line.
  evidence=""
  [ -d "$dir/evidence" ] && evidence=$(find "$dir/evidence" -maxdepth 1 -type f -size +0 -exec basename {} \; 2>/dev/null)
  out=$(PS_EV="$evidence" awk -v today="$(date +%F)" -v name="$(basename "$dir")" -v stage="$stage" -v steps="$steps" '
    function trim(s) { gsub(/^[ \t`]+|[ \t`]+$/, "", s); return s }
    BEGIN { n = split(ENVIRON["PS_EV"], e, "\n"); for (i = 1; i <= n; i++) have[e[i]] = 1 }
    function has_evidence(id,   k) { for (k in have) if (index(k, id "-") == 1) return 1; return 0 }
    /^## / { sect = $0; next }
    sect ~ /^## Where we are/ && !said && /As of [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].*[0-9]+ of [0-9]+ steps ticked/ {
      said = 1
      match($0, /[0-9]+ of [0-9]+ steps ticked/); split(substr($0, RSTART, RLENGTH), w, " "); sdone = w[1]; stotal = w[3]
      sacc = match($0, /[0-9]+ of them accepted/) ? substr($0, RSTART, RLENGTH) + 0 : -1
    }
    /^### S[0-9]+\./ { split($2, t, "."); cur = t[1]; ns[cur] = 0; nt[cur] = 0; order[++nsec] = cur; next }
    sect ~ /^## Steps/ && /^- \[[ xX]\] S[0-9]+(\.[0-9]+)+ / {
      ticked = ($0 ~ /^- \[[xX]\]/); sub(/^- \[[ xX]\] /, "", $0); id = $1
      text = $0; sub(/^S[0-9.]+ /, "", text)
      tst = ""
      if (match(text, / (—|--|-) test: /)) tst = substr(text, RSTART + RLENGTH)
      sub(/ (—|--|-) (test|evidence):.*/, "", text)
      if (steps) { printf "%s\t%d\t%s\t%s\n", id, ticked, text, tst; next }
      total++; ns[cur]++
      if (ticked) { done++; nt[cur]++; tick[id] = 1; if (!has_evidence(id)) noev[++nnoev] = id }
      else { unt++; if (!(cur in nextid)) { nextid[cur] = id; nexttext[cur] = text } }
      next
    }
    sect ~ /^## Accept or reject/ && /^\| *S[0-9]+(\.[0-9]+)+ *\|/ {
      split($0, c, "|"); id = trim(c[2]); v = tolower(trim(c[4]))
      verdict[id] = v
      next
    }
    END {
      if (steps) exit
      acc = 0; rej = 0; wait = 0; nov = 0
      for (id in tick) {
        v = (id in verdict) ? verdict[id] : ""
        if (v ~ /(^|\()accept/) acc++  # "accepted", or the Board form "Grace (accepted)"
        else if (v ~ /(^|\()reject/) { rej++; rejtick[++nrt] = id }
        else if (v == "") nov++
        else wait++
      }
      pct = total ? int(done * 100 / total + 0.5) : 0
      apct = total ? int(acc * 100 / total + 0.5) : 0
      printf "Plan: %s (%s)\n", name, stage
      printf "Ticked: %d of %d steps (%d%%)\n", done, total, pct
      printf "Accepted: %d of %d steps (%d%%); waiting for a verdict: %d; rejected: %d; ticked with no row in the table: %d\n", acc, total, apct, wait, rej, nov
      line = sprintf("As of %s: %d of %d steps ticked, %d of them accepted.", today, done, total, acc)
      printf "Where we are line: %s\n", line
      print "Next unticked step per section:"
      for (i = 1; i <= nsec; i++) { s = order[i]
        if (s in nextid) printf "  %s  %d/%d  next %s %s\n", s, nt[s], ns[s], nextid[s], nexttext[s]
        else printf "  %s  %d/%d  all ticked\n", s, nt[s], ns[s] }
      if (nnoev) { printf "Ticked without evidence (%d):", nnoev; for (i = 1; i <= nnoev; i++) printf " %s", noev[i]; print "" }
      else print "Ticked without evidence: none"
      if (nrt) { printf "Rejected but still ticked (%d):", nrt; for (i = 1; i <= nrt; i++) printf " %s", rejtick[i]; print "" }
      bad = nnoev + nrt
      if (stage == "04-finished" && unt) { printf "In 04-finished with %d unticked steps\n", unt; bad++ }
      if (total && (stage == "03-implementing" || stage == "04-finished")) {
        if (!said) { print "Where we are has no dated count; add: " line; bad++ }
        else if (sdone != done || stotal != total || (sacc >= 0 && sacc != acc)) {
          printf "Where we are says %d of %d ticked%s, the boxes say otherwise; write: %s\n", sdone, stotal, (sacc >= 0 ? ", " sacc " accepted" : ""), line; bad++ }
      }
      print "PROBLEMS " bad
    }' "$file")
  if [ "$steps" = 1 ]; then printf '%s\n' "$out"; continue; fi
  probs=$(printf '%s\n' "$out" | sed -n 's/^PROBLEMS //p')
  printf '%s\n\n' "$(printf '%s\n' "$out" | grep -v '^PROBLEMS ')"
  if [ "$check" = 1 ] && [ "${probs:-0}" -gt 0 ]; then rc=1; fi
done
exit $rc
