#!/bin/bash
# Tests the plan-status skill the company template ships (../company-template/.claude/skills/plan-status):
# in a new company folder it answers "where are we on <plan>?" from 02-plans/, and it is the same
# script as Ouvrix's own 15-tools/plan-status. Skips where there is no template beside the kit.
# Run: bash test/plan-status.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
tpl=$kit_src/../company-template
if [[ ! -x $tpl/new-company.sh ]]; then echo "skip: no company template beside the kit"; finish; exit 0; fi

check "the skill and its script arrive" "$([[ -f $tpl/.claude/skills/plan-status/SKILL.md && -x $tpl/.claude/skills/plan-status/plan-status.sh ]] && echo yes)" "yes"
tool=$kit_src/../../15-tools/plan-status/plan-status.sh
[[ -f $tool ]] && check "same script as 15-tools/plan-status" "$(cmp -s "$tool" "$tpl/.claude/skills/plan-status/plan-status.sh" && echo same)" "same"

bash "$tpl/new-company.sh" "$tmp/acme" "Acme" "Alex" >/dev/null 2>&1
co=$tmp/acme
p=$co/02-plans/03-implementing/website
mkdir -p "$p/evidence"
cat >"$p/PLAN.md" <<'P'
# Website

## Steps

### S1. Build

- [x] S1.1 Write the pages — test: open them
- [x] S1.2 Add the form — test: send one
- [ ] S1.3 Publish — test: load the site

## Accept or reject

| Step | Evidence | Verdict |
|---|---|---|
| S1.1 | `evidence/S1.1-mac-2026-12-20.md` | accepted |
P
echo "pages open" >"$p/evidence/S1.1-mac-2026-12-20.md"

out=$(cd "$co" && bash .claude/skills/plan-status/plan-status.sh website 2>&1); rc=$?
check "exit 0" "$rc" "0"
has "names the plan and its stage" "$out" "Plan: website (03-implementing)"
has "ticked count" "$out" "Ticked: 2 of 3 steps (67%)"
has "accepted count" "$out" "Accepted: 1 of 3 steps (33%)"
has "next unticked step" "$out" "next S1.3 Publish"
has "a tick without evidence is named" "$out" "Ticked without evidence (1): S1.2"
out=$(cd "$co" && bash .claude/skills/plan-status/plan-status.sh --check website 2>&1); rc=$?
check "--check fails on the bare tick" "$rc" "1"
out=$(cd "$co" && bash .claude/skills/plan-status/plan-status.sh 2>&1)
has "no argument reports the plans being built" "$out" "Plan: website"
out=$(cd "$co" && bash .claude/skills/plan-status/plan-status.sh --help 2>&1)
has "help mentions 02-plans" "$out" "02-plans/"
bare=$(mktemp -d); mkdir -p "$bare/a/b"; cp "$co/.claude/skills/plan-status/plan-status.sh" "$bare/a/b/"
out=$(cd "$bare" && bash a/b/plan-status.sh 2>&1); rc=$?
check "no plan folder anywhere: exit 0" "$rc" "0"
has "no plan folder anywhere: says so" "$out" "no folder plans found"
rm -rf "$bare"
finish
