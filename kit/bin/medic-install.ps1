# bin/medic-install.ps1: put the kit's keeper and medic on a Windows computer without WSL.
# Run in an administrator PowerShell, as the Windows user whose Claude Code is signed in. It uses that
# sign-in and stores no password. Run it again to update.
# It copies keeper.ps1 and medic.ps1 to <profile>\.ouvrix\medic and registers two tasks that run
# signed in or not: "Ouvrix keeper" (at startup, then every minute; while it holds the agent the extra
# starts do nothing) and "Ouvrix medic" (at startup, then every 5 minutes).
#   -Remove   take away both tasks, the scripts and the state they wrote; the keeper log stays
# Keep this file ASCII: Windows PowerShell 5.1 reads a file with no BOM as ANSI.
param([switch]$Remove)
$ErrorActionPreference = "Stop"

$dir = Join-Path $env:USERPROFILE ".ouvrix\medic"
$stateDir = Join-Path $env:USERPROFILE ".coworker"
$minutes = [ordered]@{ keeper = 1; medic = 5 }

# Stopping the keeper ends the agent it holds. A task that isn't there is fine.
foreach ($name in $minutes.Keys) {
  if (Get-ScheduledTask -TaskName "Ouvrix $name" -ErrorAction SilentlyContinue) {
    Stop-ScheduledTask -TaskName "Ouvrix $name" -ErrorAction Stop
    if ($Remove) { Unregister-ScheduledTask -TaskName "Ouvrix $name" -Confirm:$false -ErrorAction Stop }
  }
}
if ($Remove) {
  # results.log goes too, or the heartbeat would keep reporting the last medic run as well.
  foreach ($f in @($dir, (Join-Path $stateDir "keeper"), (Join-Path $stateDir "doctor-last"), (Join-Path $stateDir "jobs\results.log"))) {
    if (Test-Path $f) { Remove-Item $f -Recurse -Force }
  }
  "removed: Ouvrix keeper, Ouvrix medic, their scripts and state"
  return
}

if (-not (Test-Path (Join-Path $env:USERPROFILE ".local\bin\claude.exe"))) { throw "Claude Code is not installed for this user (.local\bin\claude.exe)" }
$null = New-Item -ItemType Directory -Force -Path $dir
# An update is not a crash: the keeper's count of starts begins again.
$starts = Join-Path $stateDir "keeper\starts"
if (Test-Path $starts) { Remove-Item $starts -Force }
# Not $env:USERDOMAIN: over SSH it is WORKGROUP, which maps to no account.
$user = whoami.exe
# S4U: runs with nobody signed in, with no stored password.
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType S4U -RunLevel Limited
foreach ($name in $minutes.Keys) {
  $script = Join-Path $dir "$name.ps1"
  Copy-Item (Join-Path $PSScriptRoot "$name.ps1") $script -Force
  $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script`""
  $triggers = @(
    (New-ScheduledTaskTrigger -AtStartup),
    (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes $minutes[$name]))
  )
  # The keeper holds the agent for as long as it lives: a limit of zero means none.
  $limit = if ($name -eq "keeper") { New-TimeSpan -Seconds 0 } else { New-TimeSpan -Minutes 2 }
  $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit $limit `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
  Register-ScheduledTask -Force -TaskName "Ouvrix $name" -Action $action -Trigger $triggers -Principal $principal -Settings $settings -ErrorAction Stop | Out-Null
  Start-ScheduledTask -TaskName "Ouvrix $name" -ErrorAction Stop
}
"installed: Ouvrix keeper holds the agent, Ouvrix medic checks it every 5 minutes"
