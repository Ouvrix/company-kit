#!/bin/bash
# Tests Ouvrix's company template (../company-template): new-company.sh makes a folder with the
# numbered layout, every file real, the skills in .claude/skills/, and every job where the kit
# finds it. In a company's own repo there is no template beside the kit, so this test skips.
# Run: bash test/template.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
tpl=$kit_src/../company-template
if [[ ! -x $tpl/new-company.sh ]]; then echo "skip: no company template beside the kit"; finish; exit 0; fi

check "the template holds no link" "$(find "$tpl" -type l | grep -c .)" "0"
out=$(bash "$tpl/new-company.sh" "$tmp/acme" "Acme" "Alex" 2>&1); rc=$?
check "new-company: exit 0" "$rc" "0"
has "new-company: says what it made" "$out" "new-company: made $tmp/acme for Acme, lead Alex"
co=$tmp/acme
check "the numbered folders, with no gap" "$(find "$co" -mindepth 1 -maxdepth 1 -type d -name '[0-9]*' | sed 's|.*/||' | sort | tr '\n' ' ')" \
  "00-company 01-agents 02-plans 03-work 04-memory 05-knowledge "
check "no link anywhere in the new folder" "$(find "$co" -type l | grep -c .)" "0"
check "skills live in .claude/skills/" "$([[ -f $co/.claude/skills/add-a-job/SKILL.md ]] && echo yes)" "yes"
check "specs live in 00-company/specs/" "$([[ -f $co/00-company/specs/README.md ]] && echo yes)" "yes"
has "add-a-job says to update the spec first" "$(cat "$co/.claude/skills/add-a-job/SKILL.md")" "update \`00-company/specs/<person>.md\` first"
check "the tailnet-setup skill arrives, script runnable" "$([[ -f $co/.claude/skills/tailnet-setup/SKILL.md && -x $co/.claude/skills/tailnet-setup/tailnet.sh ]] && echo yes)" "yes"
has "  with the company's name filled in" "$(cat "$co/.claude/skills/tailnet-setup/SKILL.md")" "Acme owns its private network"
check "the run-workers skill arrives, script runnable" "$([[ -f $co/.claude/skills/run-workers/SKILL.md && -x $co/.claude/skills/run-workers/run-workers.sh ]] && echo yes)" "yes"
check "the install-artifacts skill arrives" "$([[ -f $co/.claude/skills/install-artifacts/SKILL.md ]] && echo yes)" "yes"
check "no 02-skills/ and no .agents/" "$(find "$co" -maxdepth 1 \( -name 02-skills -o -name .agents \) | grep -c .)" "0"
check "the kit has no jobs/ folder" "$([[ -e $co/kit/jobs ]] && echo present || echo none)" "none"
check "the template's own README and script stay out" "$(find "$co" -maxdepth 1 \( -name README.md -o -name new-company.sh \) | grep -c .)" "0"
has "the names are filled in" "$(cat "$co/AGENTS.md")" "# Acme: the company folder"
hasnt "  everywhere outside the kit" "$(grep -rl '<Company>\|<Lead name>' "$co" --include='*.md' --exclude-dir=kit)" "md"
check "no .bak file is left" "$(find "$co" -name '*.bak' | grep -c .)" "0"
# Every old folder name is gone from the company's text, outside the kit.
hasnt "no file names 02-skills/" "$(grep -rl '02-skills' "$co" --exclude-dir=kit)" "/"
hasnt "no file names the old numbers" "$(grep -rlE '03-plans|04-work|05-memory|06-knowledge' "$co" --exclude-dir=kit)" "/"

# The kit finds every job of the template by its key, from the folder's top.
# shellcheck source=../lib/common.sh
KIT_DIR=$co/kit . "$kit_src/lib/common.sh"
keys=$(job_files "$co" "$co/kit" 2>&1 | sed 's|/CONTEXT.md$||; s|.*/||' | sort | tr '\n' ' ')
check "every job is found, each once" "$keys" \
  "inbox-replies lead-follow-up lead-loop medic memory-pass pm-pass provision-key qa-gate retro seat-pass social-week "
check "job_file: pm-pass is in the lead's jobs" "$(job_file "$co" "$co/kit" pm-pass)" "$co/01-agents/lead/jobs/pm-pass/CONTEXT.md"

# A folder that already holds files is refused.
out=$(bash "$tpl/new-company.sh" "$co" "Acme" "Alex" 2>&1); rc=$?
check "new-company: a folder with files is refused" "$rc" "2"

# A company that runs the kit changes its jobs, and the kit's tests still pass in its repo.
cp "$co/kit/kit.conf.example" "$co/kit/kit.conf"; rm -r "$co/01-agents/lead/jobs/seat-pass" "$co/01-agents/lead/jobs/memory-pass"
sed -i.bak 's/^check: .*/check: ".\/doctor.sh --fails"/' "$co/01-agents/medic/jobs/medic/CONTEXT.md"
for t in install-timers jobs disk-trim memory-check; do
  out=$(env -u KIT_CONF -u KIT_TOP bash "$co/kit/test/$t.test.sh" 2>&1); check "a company with its own jobs: $t.test.sh passes" "$? $(grep '^FAIL' <<<"$out" | head -n 1)" "0 "
done
finish
