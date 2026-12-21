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
check "no client name in the public tree" "$(grep -rIilE 'pomdia[l]|newschoole[r]s|neig[e]' "$pub" | grep -c .)" "0"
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
check "setup: no publish tool or publish/ in the company folder" "$(find "$tmp/acme" -maxdepth 1 \( -name publish-kit.sh -o -name publish \) | grep -c .)" "0"
bash "$tpl/new-company.sh" "$tmp/nc" "X" "Y" >/dev/null 2>&1
check "new-company: no publish tool or publish/ in the company folder" "$(find "$tmp/nc" -maxdepth 1 \( -name publish-kit.sh -o -name publish \) | grep -c .)" "0"
check "public tree: no publish-kit.sh or publish/" "$(find "$pub" -maxdepth 1 \( -name publish-kit.sh -o -name publish \) | grep -c .)" "0"
check "setup: no link" "$(find "$tmp/acme" -type l | grep -c .)" "0"
finish
