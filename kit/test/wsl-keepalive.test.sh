#!/bin/bash
# test/wsl-keepalive.test.sh: bin/wsl-keepalive.ps1 with the Windows cmdlets and wsl.exe stubbed.
# Needs PowerShell (pwsh); without it the test says so and passes.
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
if ! command -v pwsh >/dev/null; then echo "skip: no pwsh on this machine"; exit 0; fi

cat >"$tmp/stubs.ps1" <<'PS'
function wsl.exe { "Ubuntu" }
function whoami.exe { "examplepc\alex" }
function New-ScheduledTaskAction($Execute, $Argument) { "$Execute $Argument" }
function New-ScheduledTaskTrigger([switch]$AtStartup, [switch]$AtLogOn, $User, [switch]$Once, $At, $RepetitionInterval) {
  if ($AtStartup) { "boot" } elseif ($AtLogOn) { "logon" } else { "every $($RepetitionInterval.TotalMinutes)m" }
}
function New-ScheduledTaskPrincipal($UserId, $LogonType, $RunLevel) { "$UserId $LogonType" }
function New-ScheduledTaskSettingsSet($MultipleInstances, $ExecutionTimeLimit, [switch]$AllowStartIfOnBatteries,
  [switch]$DontStopIfGoingOnBatteries, [switch]$StartWhenAvailable) { "$MultipleInstances limit=$($ExecutionTimeLimit.TotalSeconds)" }
# The real cmdlets come from a module, so the script's $ErrorActionPreference does not reach them.
$null = New-Module {
  function Register-ScheduledTask { [CmdletBinding()] param([switch]$Force, $TaskName, $Action, $Trigger, $Principal, $Settings)
    # As on Windows: an account name that maps to nothing fails.
    if ($env:FAIL_REGISTER -or $Principal -notlike 'examplepc\alex *') { Write-Error "0x80070534 no mapping"; return }
    Write-Host "register [$TaskName] [$Action] [$($Trigger -join ', ')] [$Principal] [$Settings]"
  }
  function Start-ScheduledTask { [CmdletBinding()] param($TaskName) Write-Host "start [$TaskName]" }
  function Unregister-ScheduledTask { [CmdletBinding(SupportsShouldProcess)] param($TaskName)
    if ($env:FAIL_REGISTER) { Write-Error "no such task"; return }
    Write-Host "unregister [$TaskName]"
  }
}
PS
run() { pwsh -NoProfile -NonInteractive -Command ". '$tmp/stubs.ps1'; & '$kit_src/bin/wsl-keepalive.ps1' $*" 2>&1; }

out=$(run)
has "holds the distro open" "$out" "[wsl.exe -d Ubuntu -u root -- sleep infinity]"
has "starts at boot, logon and every 5 minutes" "$out" "[boot, logon, every 5m]"
has "runs signed out, one at a time, with no time limit" "$out" "[examplepc\alex S4U] [IgnoreNew limit=0]"
has "starts it at once" "$out" "start [Coworker WSL keepalive]"
has "replaces a task by name" "$(run -TaskName Old-Keepalive)" "register [Old-Keepalive]"
out=$(run -Distro Nope)
has "names a missing distro" "$out" "no WSL distro 'Nope'"
hasnt "registers nothing for a missing distro" "$out" "register ["
has "removes the task" "$(run -Remove)" "unregister [Coworker WSL keepalive]"
# Over SSH, USERDOMAIN is WORKGROUP.
out=$(USERDOMAIN=WORKGROUP USERNAME=alex run); rc=$?
has "registers over SSH" "$out" "register [Coworker WSL keepalive]"
has "says installed over SSH" "$out" "installed:"
check "exits 0 over SSH" "$rc" 0
out=$(FAIL_REGISTER=1 run); rc=$?
check "exits with an error when registration fails" "$rc" 1
has "shows why" "$out" "0x80070534"
hasnt "does not say installed" "$out" "installed:"
out=$(FAIL_REGISTER=1 run -Remove); rc=$?
check "exits with an error when removal fails" "$rc" 1
hasnt "does not say removed" "$out" "removed:"
finish
