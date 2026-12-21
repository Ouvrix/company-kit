#!/bin/bash
# Tests publish-kit.sh (../company-template): the public repo's tree keeps the placeholders and the
# empty folders, and its setup.sh makes a company folder like new-company.sh does. Skips in a
# company's own repo, where no template sits beside the kit.
# Run: bash test/publish.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
tpl=$kit_src/../company-template
if [[ ! -x $tpl/publish-kit.sh ]]; then echo "skip: no company template beside the kit"; finish; exit 0; fi

out=$(bash "$tpl/publish-kit.sh" "$tmp/pub" 2>&1); rc=$?
check "publish-kit: exit 0" "$rc" "0"
has "publish-kit: says what it wrote" "$out" "publish-kit: wrote"
pub=$tmp/pub
check "no client name in the public tree" "$(grep -rIilE 'pomdia[l]|newschoole[r]s|neig[e]|bett[y]|drama[ -]llam[a]|celest[e]|céles[t]e' "$pub" | grep -c .)" "0"
# Ouvrix-internal words: the company repo is all the client's. Bracketed so this file carries none of them.
check "no Ouvrix-internal name in the public tree" "$(grep -rIilE 'adv[a]lly|\bd[o]ug\b' "$pub" | grep -c .)" "0"
check "no link in the public tree" "$(find "$pub" -type l | grep -c .)" "0"
check "README.md and setup.sh at the top" "$([[ -f $pub/README.md && -x $pub/setup.sh ]] && echo yes)" "yes"
has "placeholders kept" "$(cat "$pub/AGENTS.md")" "<Company>"
check "an empty folder keeps a .gitkeep" "$([[ -f $pub/03-work/.gitkeep || -f $pub/02-plans/04-finished/.gitkeep ]] && echo yes)" "yes"
check "the kit travels" "$([[ -f $pub/kit/INSTALL.md ]] && echo yes)" "yes"

# Clone it (a git round trip), run setup, and run the new folder's own kit tests.
( cd "$pub" && git init -q -b main && git add -A && git -c user.name=t -c user.email=t@t commit -qm x ) >/dev/null 2>&1
# --no-local copies objects like a clone from GitHub; local hardlinks flake on some temp filesystems.
git clone -q --no-local "$pub" "$tmp/clone" 2>/dev/null
out=$(bash "$tmp/clone/setup.sh" "$tmp/acme" "Acme" "Alex" 2>&1); rc=$?
check "setup: exit 0" "$rc" "0"
has "setup: says what it made" "$out" "setup: made $tmp/acme for Acme, lead Alex"
has "setup: names filled in" "$(cat "$tmp/acme/AGENTS.md")" "# Acme: the company folder"
check "setup: no .gitkeep, no .git, no README.md left" "$(find "$tmp/acme" -maxdepth 1 \( -name .gitkeep -o -name .git -o -name README.md \) | grep -c .)" "0"
check "setup: no .gitkeep anywhere" "$(find "$tmp/acme" -name .gitkeep | grep -c .)" "0"
check "setup: no publish tools or publish/ in the company folder" "$(find "$tmp/acme" -maxdepth 1 \( -name publish-kit.sh -o -name publish-plans.sh -o -name publish \) | grep -c .)" "0"
bash "$tpl/new-company.sh" "$tmp/nc" "X" "Y" >/dev/null 2>&1
check "new-company: no publish tools or publish/ in the company folder" "$(find "$tmp/nc" -maxdepth 1 \( -name publish-kit.sh -o -name publish-plans.sh -o -name publish \) | grep -c .)" "0"
check "public tree: no publish-kit.sh, publish-plans.sh or publish/" "$(find "$pub" -maxdepth 1 \( -name publish-kit.sh -o -name publish-plans.sh -o -name publish \) | grep -c .)" "0"
check "setup: no link" "$(find "$tmp/acme" -type l | grep -c .)" "0"
# Finished plans: a finished one is copied, one with an unticked step is not.
fin=$tmp/fin; mkdir -p "$fin/good/evidence" "$fin/open"
printf '# Good\n- [x] S1 done\n' >"$fin/good/PLAN.md"; echo e >"$fin/good/evidence/S1-m-2026-12-20.md"
printf '# Open\n- [ ] S1 not done\n' >"$fin/open/PLAN.md"
printf '# Flat\n' >"$fin/flat.md"
printf 'good\nopen\nflat.md\n' >"$tmp/approved.txt"
printf '# Indented\n  * [ ] S1 not done\n' >"$fin/star.md"; echo star.md >>"$tmp/approved.txt"
printf '# Unapproved\n- [x] S1\n' >"$fin/secret.md"
out=$(bash "$tpl/publish-plans.sh" "$tmp/pp" "$fin" "$tmp/approved.txt" 2>&1); rc=$?
check "publish-plans: exit 0" "$rc" "0"
check "publish-plans: finished plan and its evidence copied" "$([[ -f $tmp/pp/02-plans/04-finished/good/PLAN.md && -f $tmp/pp/02-plans/04-finished/good/evidence/S1-m-2026-12-20.md ]] && echo yes)" "yes"
check "publish-plans: single-file plan copied" "$([[ -f $tmp/pp/02-plans/04-finished/flat.md ]] && echo yes)" "yes"
check "publish-plans: plan with an unticked step left out" "$([[ -e $tmp/pp/02-plans/04-finished/open ]] && echo yes || echo no)" "no"
has "publish-plans: says it skipped" "$out" "skipped open"
check "publish-plans: indented * box counts as unticked" "$([[ -e $tmp/pp/02-plans/04-finished/star.md ]] && echo yes || echo no)" "no"
check "publish-plans: unapproved plan left out" "$([[ -e $tmp/pp/02-plans/04-finished/secret.md ]] && echo yes || echo no)" "no"
has "publish-plans: says not approved" "$out" "skipped secret.md (not approved)"
check "public tree: the one approved plan is the only finished plan" "$(find "$pub/02-plans/04-finished" -type f ! -name .gitkeep | sed "s|$pub/||")" "02-plans/04-finished/repo-layout.md"
check "public tree: the plan is the public copy, with no internal company, ticket, or person's name" "$(grep -ciE 'adv[a]lly|internal-tickets|IT [0-9]{4}|d[o]ug|k[a]te|Slack|master-plan' "$pub/02-plans/04-finished/repo-layout.md" || true)" "0"
# A public copy in publish/public-plans/ goes instead of the original.
pubdir=$tmp/tplcopy; mkdir -p "$pubdir/publish/public-plans"; cp "$tpl/publish-plans.sh" "$pubdir/"
printf '# Orig\nInternal IT 1234\n' >"$fin/rewritten.md"; printf '# Public\n' >"$pubdir/publish/public-plans/rewritten.md"
echo rewritten.md >"$tmp/approved2.txt"
bash "$pubdir/publish-plans.sh" "$tmp/pp2" "$fin" "$tmp/approved2.txt" >/dev/null 2>&1
check "publish-plans: the public copy goes, not the original" "$(cat "$tmp/pp2/02-plans/04-finished/rewritten.md")" "# Public"
check "setup: only the public plan travels into the company folder" "$(find "$tmp/acme/02-plans/04-finished" -type f | sed "s|$tmp/acme/||")" "02-plans/04-finished/repo-layout.md"
finish
