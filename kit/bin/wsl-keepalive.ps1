# bin/wsl-keepalive.ps1: keep a WSL2 distro running, so the kit's timers and lead stay up.
# Registers one Windows scheduled task that holds the distro open with `sleep infinity`. It starts at
# boot, at logon and every few minutes; while it is running the extra starts do nothing, and after
# WSL stops the next one brings it back.
# Run in an administrator PowerShell, as the Windows user who owns the distro. Run it again to
# update the task.  -TaskName <name> replaces an older keepalive task.  -Remove takes it away.
param(
  [string]$Distro = "Ubuntu",
  [string]$TaskName = "Coworker WSL keepalive",
  [ValidateRange(1, 14)][int]$EveryMinutes = 5,
  [switch]$Remove
)
$ErrorActionPreference = "Stop"

# -ErrorAction Stop on each task cmdlet: they come from a module, which does not see the preference above.
if ($Remove) { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction Stop; "removed: $TaskName"; return }

$env:WSL_UTF8 = "1"
if (@(wsl.exe -l -q) -notcontains $Distro) { throw "no WSL distro '$Distro' for this user; see: wsl -l -v" }

$action = New-ScheduledTaskAction -Execute "wsl.exe" -Argument "-d $Distro -u root -- sleep infinity"
# Not $env:USERDOMAIN: over SSH it is WORKGROUP, which maps to no account (0x80070534).
$user = whoami.exe
$triggers = @(
  (New-ScheduledTaskTrigger -AtStartup),
  (New-ScheduledTaskTrigger -AtLogOn -User $user),
  (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes $EveryMinutes))
)
# S4U: runs with nobody signed in, with no stored password.
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType S4U -RunLevel Limited
# A time limit of zero means none; the default would end the task after three days.
$settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Seconds 0) `
  -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable

Register-ScheduledTask -Force -TaskName $TaskName -Action $action -Trigger $triggers -Principal $principal -Settings $settings -ErrorAction Stop | Out-Null
Start-ScheduledTask -TaskName $TaskName -ErrorAction Stop
"installed: $TaskName keeps $Distro running, checked every $EveryMinutes minutes"
