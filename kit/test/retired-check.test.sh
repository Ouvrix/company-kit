#!/bin/bash
# Tests for doctor.sh's "retired" check (#596): with RETIRED_NAME set, no kit path, unit or crontab
# line may name it. Run: bash test/retired-check.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export KIT_CONF=$tmp/kit.conf KIT_TMUX=true; mkdir -p "$tmp/fake" "$tmp/repo" "$tmp/units/x.wants"
export KIT_UNIT_DIRS=$tmp/units KIT_CRONTAB_FILE=$tmp/crontab; : >"$tmp/crontab"
conf() { write_conf "$KIT_CONF" "RETIRED_NAME=oldco" "$@"; }
doctor() { bash "$kit_src/doctor.sh" "$@" 2>&1; }
clean="ok    retired: no kit path, unit or crontab line depends on oldco"

conf
has "clean machine: ok line" "$(doctor)" "$clean"

for line in '/home/x/.oldco/runs/lead/run.sh' 'git clone git@github.com:Oldco/skills.git' \
  'gh skill install --repo Oldco/skills' 'git -C /home/x/GitHub/oldco-skills pull' \
  '/bin/bash "/home/x/GitHub/oldco"' '<string>/home/x/GitHub/oldco</string>'; do
  printf '[Service]\nExecStart=%s\n' "$line" >"$tmp/units/old.service"
  has "a unit with [$line] is a FAIL" "$(doctor --fails)" "FAIL  retired: $tmp/units/old.service"
done
printf '[Service]\nWorkingDirectory=/home/x/GitHub/oldco\n' >"$tmp/units/old.service"
has "a unit running from a folder named for it is a FAIL" "$(doctor --fails)" "FAIL  retired: $tmp/units/old.service"
for line in '/home/x/GitHub/notoldco-tools/run.sh' '/home/x/GitHub/notoldco' '/home/x/.oldcompany/run.sh' \
  'curl https://app.oldco.com/ping' 'curl https://oldco.com'; do
  printf '[Service]\nExecStart=%s\n' "$line" >"$tmp/units/old.service"
  hasnt "a unit with [$line] is no FAIL" "$(doctor --fails)" "retired:"
done
printf '[Service]\n# ExecStart=/home/x/.oldco/run.sh\nExecStart=/bin/true\n' >"$tmp/units/old.service"
hasnt "a commented-out unit line is no FAIL" "$(doctor --fails)" "retired:"
rm "$tmp/units/old.service"

echo 'ExecStart=/home/x/.oldco/run.sh' >"$tmp/elsewhere.service"; ln -s "$tmp/elsewhere.service" "$tmp/units/linked.service"
has "a linked unit is read" "$(doctor --fails)" "FAIL  retired: $tmp/units/linked.service"
rm "$tmp/units/linked.service"

# shellcheck disable=SC2016 # a literal $HOME, as a crontab holds it
echo '*/15 * * * * $HOME/.oldco/bin/sync.sh' >"$tmp/crontab"
has "a crontab line is a FAIL" "$(doctor --fails)" "FAIL  retired: a crontab line"
for line in '0 * * * * cd /home/x/GitHub/oldco && ./sync.sh' '0 * * * * /bin/bash /home/x/GitHub/oldco'; do
  echo "$line" >"$tmp/crontab"
  has "a crontab line with [$line] is a FAIL" "$(doctor --fails)" "FAIL  retired: a crontab line"
done
# shellcheck disable=SC2016
echo '  # */15 * * * * $HOME/.oldco/bin/sync.sh' >"$tmp/crontab"
hasnt "a commented-out crontab line is no FAIL" "$(doctor --fails)" "retired:"
: >"$tmp/crontab"

for v in LEAD_DIR CLAUDE_CONFIG_DIR CLAUDE_CONFIG_DIR_BACKUP; do
  conf "$v=$tmp/home/.oldco/seat"
  has "$v in an old folder is a FAIL" "$(doctor --fails)" "FAIL  retired: $v is"
done

conf "LEAD_DIR=$tmp/home/oldco"
has "a folder named for it is a FAIL" "$(doctor --fails)" "FAIL  retired: LEAD_DIR is"

write_conf "$KIT_CONF"; echo 'x /home/x/.oldco/run.sh' >"$tmp/crontab"
hasnt "no RETIRED_NAME: no check" "$(doctor)" "retired:"

write_conf "$KIT_CONF" "RETIRED_NAME=a|b"
has "RETIRED_NAME must be one word" "$(doctor)" "RETIRED_NAME must be"
finish
