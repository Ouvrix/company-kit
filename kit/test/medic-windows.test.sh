#!/bin/bash
# test/medic-windows.test.sh: bin/keeper.ps1 and bin/medic.ps1 holding a stand-in claude, and
# bin/medic-install.ps1 with the Task Scheduler cmdlets stubbed. Needs PowerShell (pwsh); without it
# the test says so and passes.
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
if ! command -v pwsh >/dev/null; then echo "skip: no pwsh on this machine"; exit 0; fi

export USERPROFILE=$tmp/profile; ST=$USERPROFILE/.coworker; K=$ST/keeper
claude=$USERPROFILE/.local/bin/claude.exe; mkdir -p "${claude%/*}"
# The stand-in: $tmp/mode says how it answers; it holds its input open like the real one.
cat >"$claude" <<SH
#!/bin/bash
mode=\$(cat "$tmp/mode")
if [[ \$1 == auth ]]; then
  if [[ \$mode == signedout ]]; then echo '{"loggedIn": false}'; exit 1; else echo '{"loggedIn": true}'; exit 0; fi
fi
echo "\$*" >"$tmp/args"
read -r line; echo "\$line" >"$tmp/said"
echo '{"type":"system","subtype":"init"}'
case \$mode in
  silent) ;;
  signedout) echo '{"type":"result","is_error":true,"result":"Not logged in"}' ;;
  dies) exit 3 ;;
  *) echo '{"type":"result","is_error":false,"result":"READY"}' ;;
esac
while read -r line; do :; done
echo closed >"$tmp/closed"
SH
chmod +x "$claude"; echo good >"$tmp/mode"

keeper() { pwsh -NoProfile -NonInteractive -File "$kit_src/bin/keeper.ps1" "$@" 2>&1; }
medic() { pwsh -NoProfile -NonInteractive -File "$kit_src/bin/medic.ps1" -GraceSec "${1:-0}" 2>&1; }
klog() { cat "$ST/logs/keeper.log" 2>/dev/null; }
until_has() { for _ in {1..75}; do grep -qF -- "$2" "$1" 2>/dev/null && return 0; sleep 0.2; done; return 1; }
agent_pid() { sed -E 's/.*"pid":([0-9]+).*/\1/' "$K/agent.json"; }

out=$(keeper -Status); rc=$?
check "nothing yet: down, exit 1" "$rc|$out" "1|down: no agent process"

(exec pwsh -NoProfile -NonInteractive -File "$kit_src/bin/keeper.ps1") >"$tmp/keeper.out" 2>&1 & holder=$!
until_has "$ST/logs/keeper.log" "the agent answered"
pid=$(agent_pid)
out=$(keeper -Status); rc=$?
check "an agent that answered: running" "$rc|$out" "0|running: Claude process $pid"
has "it was asked one line" "$(cat "$tmp/said")" "READY"
has "it has no tools and no MCP servers" "$(cat "$tmp/args")" "--safe-mode --tools  --strict-mcp-config"
medic >/dev/null; rc=$?
check "medic: exit 0" "$rc" 0
check "  doctor-last holds the time and exit code only" "$(sed -n 3,9p "$ST/doctor-last" | tr -d '\r')" 0
check "  its first line is seconds" "$(head -n 1 "$ST/doctor-last" | tr -d '\r' | grep -cE '^[0-9]{10}$')" 1
has "  the results line is one the heartbeat reads as well" "$(tail -n 1 "$ST/jobs/results.log")" "Z medic check ok, agent running"
has "  and it does" "$(pwsh -NoProfile -File "$kit_src/bin/heartbeat.ps1" -MachineKey office-pc -DryRun)" '"medic_ok":true'

kill -9 "$pid"; wait "$holder"
has "a killed agent ends the keeper, which logs it" "$(klog)" "the agent ended, process $pid"
medic >/dev/null; rc=$?
check "medic with no agent: exit 1" "$rc" 1
has "  doctor-last has the FAIL" "$(cat "$ST/doctor-last")" "FAIL agent: down: no agent process"
has "  and the results line" "$(tail -n 1 "$ST/jobs/results.log")" "Z medic fail: FAIL agent"

rm -f "$tmp/closed"; : >"$ST/logs/keeper.log"
medic 60 >/dev/null & waiting=$!
(exec pwsh -NoProfile -NonInteractive -File "$kit_src/bin/keeper.ps1") >"$tmp/keeper.out" 2>&1 & holder=$!
until_has "$ST/logs/keeper.log" "the agent answered"
wait "$waiting"; rc=$?
check "a medic that found it down waits for the keeper: no FAIL" "$rc" 0
check "the next start is a new agent" "$([[ $(agent_pid) != "$pid" ]] && echo new)" new
kill -9 "$holder"; wait "$holder" 2>/dev/null
until_has "$tmp/closed" closed
check "a killed keeper takes its agent with it" "$(keeper -Status)" "down: no agent process"

# Agents that never become good are stopped, and the third start in 30 minutes is the last.
rm -rf "$K"; : >"$ST/logs/keeper.log"
echo signedout >"$tmp/mode"; keeper; rc=$?
check "signed out: exit 1" "$rc" 1
has "  the log says why" "$(klog)" "Claude answered with an error: Not logged in"
medic >/dev/null
has "  the medic reports the sign-in" "$(cat "$ST/doctor-last")" "FAIL sign-in:"
echo silent >"$tmp/mode"; keeper -AnswerSec 2
has "no answer in time" "$(klog)" "no answer in 2 seconds"
echo dies >"$tmp/mode"; keeper
has "ends before answering" "$(klog)" "it ended before answering"
keeper; keeper
check "3 starts in 30 minutes: no fourth, said once" "$(grep -c 'started the agent' <<<"$(klog)")|$(grep -c '3 starts' <<<"$(klog)")" "3|1"
has "  the status says so" "$(keeper -Status)" "down: no agent process; 3 starts"
echo $(($(date +%s) - 1801)) >"$K/starts"; keeper
check "  an old start no longer counts" "$(klog | grep -c 'started the agent')" 4

# Off switches.
echo "dana: testing" >"$K/off"; keeper; rc=$?
check "keeper off: starts nothing" "$rc|$(klog | grep -c 'started the agent')|$(keeper -Status)" "0|4|off: dana: testing"
rm -f "$ST/doctor-last"; echo "dana: testing" >"$ST/jobs/off-medic"; medic; rc=$?
check "medic off: writes nothing" "$rc|$([[ -e $ST/doctor-last ]] && echo wrote)" "0|"
rm -f "$ST/jobs/off-medic"

# The installer.
cat >"$tmp/stubs.ps1" <<'PS'
function whoami.exe { "examplepc\alex" }
function New-ScheduledTaskAction($Execute, $Argument) { "$Execute $Argument" }
function New-ScheduledTaskTrigger([switch]$AtStartup, [switch]$Once, $At, $RepetitionInterval) {
  if ($AtStartup) { "boot" } else { "every $($RepetitionInterval.TotalMinutes)m" }
}
function New-ScheduledTaskPrincipal($UserId, $LogonType, $RunLevel) { "$UserId $LogonType $RunLevel" }
function New-ScheduledTaskSettingsSet($MultipleInstances, $ExecutionTimeLimit, [switch]$AllowStartIfOnBatteries,
  [switch]$DontStopIfGoingOnBatteries, [switch]$StartWhenAvailable) { "$MultipleInstances limit=$($ExecutionTimeLimit.TotalSeconds)" }
$null = New-Module {
  function Get-ScheduledTask { [CmdletBinding()] param($TaskName) if ($env:HAVE_TASKS) { "task" } else { Write-Error "none" } }
  function Register-ScheduledTask { [CmdletBinding()] param([switch]$Force, $TaskName, $Action, $Trigger, $Principal, $Settings)
    if ($env:FAIL_REGISTER) { Write-Error "access denied"; return }
    Write-Host "register [$TaskName] [$Action] [$($Trigger -join ', ')] [$Principal] [$Settings]"
  }
  function Start-ScheduledTask { [CmdletBinding()] param($TaskName) Write-Host "start [$TaskName]" }
  function Stop-ScheduledTask { [CmdletBinding()] param($TaskName) Write-Host "stop [$TaskName]" }
  function Unregister-ScheduledTask { [CmdletBinding(SupportsShouldProcess)] param($TaskName) Write-Host "unregister [$TaskName]" }
}
PS
install() { pwsh -NoProfile -NonInteractive -Command ". '$tmp/stubs.ps1'; & '$kit_src/bin/medic-install.ps1' $*" 2>&1; }
D=$USERPROFILE/.ouvrix/medic
out=$(install); rc=$?
check "install: exit 0" "$rc" 0
has "the keeper: every minute, signed out or not, one at a time, no time limit" "$out" "keeper.ps1\"] [boot, every 1m] [examplepc\alex S4U Limited] [IgnoreNew limit=0]"
has "the medic: every 5 minutes" "$out" "medic.ps1\"] [boot, every 5m] [examplepc\alex S4U Limited] [IgnoreNew limit=120]"
check "both scripts are copied" "$(cmp "$D/keeper.ps1" "$kit_src/bin/keeper.ps1" && cmp "$D/medic.ps1" "$kit_src/bin/medic.ps1" && echo same)" same
has "both start at once" "$out" "start [Ouvrix medic]"
echo 1 >"$K/starts"
has "an update stops the running keeper first" "$(HAVE_TASKS=1 install)" "stop [Ouvrix keeper]"
check "  and its starts are not counted as crashes" "$([[ -e $K/starts ]] && echo left)" ""
out=$(FAIL_REGISTER=1 install); rc=$?
check "registration fails: exit 1, not said installed" "$rc|$(grep -c installed: <<<"$out")" "1|0"
echo keep >"$ST/logs/heartbeat.log"
out=$(HAVE_TASKS=1 install -Remove)
has "removes both tasks" "$out" "unregister [Ouvrix keeper]"
has "  the medic too" "$out" "unregister [Ouvrix medic]"
# shellcheck disable=SC2012 # the test makes these names itself, and ls prints both folders in one go
check "  their scripts and state, not the logs" "$(ls "$ST" "$USERPROFILE/.ouvrix" | tr '\n' ' ')$(cat "$ST/logs/heartbeat.log")" "$(printf '%s:\njobs\nlogs\n\n%s:\n' "$ST" "$USERPROFILE/.ouvrix" | tr '\n' ' ')keep"
has "removing twice is fine" "$(install -Remove)" "removed:"
mv "$claude" "$claude.away"
has "without Claude Code it installs nothing" "$(install)" "Claude Code is not installed"
finish
