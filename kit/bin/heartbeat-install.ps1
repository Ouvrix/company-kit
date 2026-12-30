# bin/heartbeat-install.ps1: put this Windows computer's heartbeat on Task Scheduler.
# Run in an administrator PowerShell, as the Windows user whose sync log is reported.
#   .\heartbeat-install.ps1 -BoardUrl https://board.example -MachineKey office-pc
# It asks for the machine's token (hidden as you type), or reads it from the first line of standard
# input when that is piped. The token is never a parameter, so it is on no command line. It is kept
# in <profile>\.ouvrix\secrets\machine-heartbeat.token, readable by this user, Administrators and
# SYSTEM only.
# It copies heartbeat.ps1 to <profile>\.ouvrix\heartbeat, registers one task that runs it at startup
# and every 5 minutes (signed in or not), and runs it once. Run it again to update.
#   -KeepToken   update the script and task, keeping the token already stored
#   -Remove      take away the task, the script and the token
# Keep this file ASCII: Windows PowerShell 5.1 reads a file with no BOM as ANSI.
param(
  [string]$BoardUrl,
  [string]$MachineKey = [Environment]::MachineName.ToLowerInvariant(),
  [string]$TaskName = "Ouvrix heartbeat",
  [switch]$KeepToken,
  [switch]$Remove
)
$ErrorActionPreference = "Stop"

$dir = Join-Path $env:USERPROFILE ".ouvrix\heartbeat"
$script = Join-Path $dir "heartbeat.ps1"
$secrets = Join-Path $env:USERPROFILE ".ouvrix\secrets"
$tokenFile = Join-Path $secrets "machine-heartbeat.token"

# -ErrorAction Stop on each task cmdlet: they come from a module, which does not see the preference above.
if ($Remove) {
  Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction Stop
  foreach ($f in @($tokenFile, $script)) { if (Test-Path $f) { Remove-Item $f -Force } }
  "removed: $TaskName, its script and its token"
  return
}

# Both values go into the task's command line, so neither may carry a space or a quote.
if ($BoardUrl -notmatch '^https://[A-Za-z0-9.:/_-]+$') { throw "-BoardUrl must be the Board's https:// address" }
if ($MachineKey -cnotmatch '^[a-z0-9][a-z0-9-]{0,39}$') { throw "-MachineKey must be the machine's key on the Fleet page: lower-case letters, digits and hyphens" }
# Not $env:USERDOMAIN: over SSH it is WORKGROUP, which maps to no account.
$user = whoami.exe

if ($KeepToken) {
  if (-not (Test-Path $tokenFile)) { throw "-KeepToken: no token is stored yet" }
} else {
  if ([Console]::IsInputRedirected) { $token = [Console]::In.ReadLine() }
  else {
    $secure = Read-Host -AsSecureString "Machine token (from Add a machine)"
    $token = (New-Object Net.NetworkCredential("", $secure)).Password
  }
  $token = "$token".Trim([char[]]@(0xFEFF, 9, 10, 13, 32))
  # The message never repeats what was given: it could be the token.
  if ($token -cnotmatch '^[A-Za-z0-9_-]{43}$') { throw "that is not a machine token (43 letters, digits, - or _); nothing was installed" }
  $null = New-Item -ItemType Directory -Force -Path $secrets
  # Locked down while still empty, then filled. *S-1-5-18 is SYSTEM, *S-1-5-32-544 Administrators.
  $null = New-Item -ItemType File -Force -Path $tokenFile
  icacls.exe $tokenFile /inheritance:r /grant:r "${user}:F" "*S-1-5-18:F" "*S-1-5-32-544:F" | Out-Null
  if ($LASTEXITCODE) { Remove-Item $tokenFile -Force; throw "could not restrict who reads the token file; nothing was installed" }
  Set-Content -Path $tokenFile -Value $token -Encoding ascii
  $token = $null
}

$null = New-Item -ItemType Directory -Force -Path $dir
Copy-Item (Join-Path $PSScriptRoot "heartbeat.ps1") $script -Force

$action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script`" -BoardUrl $BoardUrl -MachineKey $MachineKey"
$triggers = @(
  (New-ScheduledTaskTrigger -AtStartup),
  (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 5))
)
# S4U: runs with nobody signed in, with no stored password.
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType S4U -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 2) `
  -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable

Register-ScheduledTask -Force -TaskName $TaskName -Action $action -Trigger $triggers -Principal $principal -Settings $settings -ErrorAction Stop | Out-Null
Start-ScheduledTask -TaskName $TaskName -ErrorAction Stop
"installed: $TaskName sends the heartbeat of $MachineKey every 5 minutes"
