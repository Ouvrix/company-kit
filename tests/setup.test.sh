#!/bin/bash
# Tests for setup.sh and the shape of a company-kit copy. Run from anywhere: bash tests/setup.test.sh
# Every setup.sh run happens on a copy in a temp folder; the repo itself is never touched.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd -P)
pass=0 fail=0
ok() { if [[ $2 == "$3" ]]; then echo "ok   $1"; pass=$((pass+1)); else echo "FAIL $1: got [$2] want [$3]"; fail=$((fail+1)); fi; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fresh() { rm -rf "$tmp/$1"; mkdir "$tmp/$1"; (cd "$here" && tar cf - --exclude=./.git .) | tar -C "$tmp/$1" -xf -; }
fresh c; c=$tmp/c

ok "no symbolic link in the kit" "$(find "$here" -path "$here/.git" -prune -o -type l -print | wc -l | tr -d ' ')" "0"
ok "the seven roles" "$(ls "$c/01-agents" | grep -v README | tr '\n' ' ')" "google-admin lead marketing medic reviewer sales support "
ok "skills live in .claude/skills" "$([[ -f $c/.claude/skills/google-connect/SKILL.md && -f $c/.claude/skills/tailnet-setup/SKILL.md ]] && echo yes)" "yes"
ok "no 02-skills/ and no .agents/" "$(find "$c" -maxdepth 1 \( -name 02-skills -o -name .agents \) | wc -l | tr -d ' ')" "0"
ok "empty client folders hold a .gitkeep" "$(for f in 00-company/people/.gitkeep 02-plans/01-planning/.gitkeep 02-plans/02-ready/.gitkeep 02-plans/03-implementing/.gitkeep 02-plans/04-finished/.gitkeep; do [[ -e $c/$f ]] || echo "$f missing"; done)" ""
ok "AGENTS.md is under 60 lines" "$([[ $(wc -l <"$c/AGENTS.md") -lt 60 ]] && echo yes)" "yes"
ok "CLAUDE.md is one line, @AGENTS.md" "$(cat "$c/CLAUDE.md")" "@AGENTS.md"

out=$(bash "$c/setup.sh" 2>&1); ok "no arguments: exit 2 with usage" "$? $(head -c5 <<<"$out")" "2 usage"
out=$(bash "$c/setup.sh" "Ac/me" "Alex" 2>&1); ok "a slash in a name is refused" "$?" "2"
out=$(bash "$c/setup.sh" "Acme" "Alex" 2>&1); rc=$?
ok "setup: exit 0" "$rc" "0"
ok "setup: says what it made" "$(grep -c "Acme's folder is ready, lead Alex" <<<"$out")" "1"
ok "the names are filled in" "$(head -1 "$c/AGENTS.md")" "# Acme: the company folder"
ok "the lead's name is in AGENTS.md" "$(grep -c 'Alex is the lead AI coworker' "$c/AGENTS.md")" "1"
ok "no placeholder is left outside kit/" "$(grep -rlE '<Company>|<Lead name>' "$c" --include='*.md' --exclude-dir=kit | wc -l | tr -d ' ')" "0"
ok "no .bak file is left" "$(find "$c" -name '*.bak' | wc -l | tr -d ' ')" "0"
ok "setup.sh and tests/ are gone" "$([[ -e $c/setup.sh || -e $c/tests ]] && echo present || echo gone)" "gone"
ok "the company's own README remains" "$(head -1 "$c/README.md")" "# Acme"
cp "$here/setup.sh" "$c/setup.sh"
ok "an already-set-up copy is refused" "$(bash "$c/setup.sh" "X" "Y" >/dev/null 2>&1; echo $?)" "2"

fresh l; ln -s AGENTS.md "$tmp/l/link.md" 2>/dev/null
if [[ -L $tmp/l/link.md ]]; then ok "a symbolic link stops setup" "$(bash "$tmp/l/setup.sh" "Acme" "Alex" >/dev/null 2>&1; echo $?)" "1"; else echo "skip symlink test: this shell cannot make links"; fi

ok "the repo itself is untouched by the tests" "$([[ -f $here/setup.sh && -d $here/tests && -f $here/README.md ]] && echo yes)" "yes"
echo "setup tests: $pass passed, $fail failed"
((fail == 0))
