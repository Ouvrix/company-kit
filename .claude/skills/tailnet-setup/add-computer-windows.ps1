# add-computer-windows.ps1: what the one line a person pastes into PowerShell runs. The lead agent
# fills in the three values with `tailnet.sh add-computer windows <hostname>`; never send this file
# as it is. It asks Windows for administrator rights once (one Yes), then installs Tailscale, joins
# the company tailnet with a one-off key, installs OpenSSH Server limited to the tailnet, lets the
# lead's SSH key in and turns password sign-in off. The lead agent does the rest over SSH
# (`tailnet.sh finish`). The one line sets $s to this script's text, base64, before running it.
$ErrorActionPreference = 'Stop'
$AuthKey = '__AUTH_KEY__'
$LeadKey = '__LEAD_KEY__'
$HostName = '__HOST__'
# Run a native program; its stderr never throws (Windows PowerShell 5.1 turns redirected stderr
# into errors under 'Stop'). Returns its exit code.
function Invoke-Native { $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try { & $args[0] @($args | Select-Object -Skip 1) *> $null } finally { $ErrorActionPreference = $old }
  return $LASTEXITCODE }
function Say($m) { Write-Host "`n== $m" }
function Stop-Here($m) { Write-Host "`nSTOPPED: $m`nSend a photo of this window to your lead. Nothing else is needed from you."; Read-Host 'Press Enter to close'; exit 1 }

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
  Say 'Windows will ask to allow changes: click Yes.'
  $cmd = "`$s='$s'; iex ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(`$s)))"
  $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
  try { Start-Process powershell -Verb RunAs -Wait -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $enc }
  catch { Stop-Here 'administrator rights were not given (if Windows asked for a password, your account is not an administrator)' }
  return
}

try {
  $ts = 'C:\Program Files\Tailscale\tailscale.exe'
  if (-not (Test-Path $ts)) {
    Say 'Installing Tailscale'
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'amd64' }
    $msi = Join-Path $env:TEMP 'tailscale-setup.msi'
    Invoke-WebRequest -UseBasicParsing "https://pkgs.tailscale.com/stable/tailscale-setup-latest-$arch.msi" -OutFile $msi
    $sig = Get-AuthenticodeSignature $msi
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Tailscale') { Stop-Here 'the download is not signed by Tailscale' }
    $p = Start-Process msiexec.exe -Wait -PassThru -ArgumentList '/i', "`"$msi`"", '/qn', 'TS_UNATTENDEDMODE=always'
    if ($p.ExitCode -ne 0) { Stop-Here "Tailscale did not install (code $($p.ExitCode))" }
    Remove-Item $msi -Force
  }

  Say 'Joining the company network'
  # The key goes to tailscale in a file only Administrators and SYSTEM can read, never on its
  # command line, where other processes could see it.
  # The file is made empty and locked first; only then does the key go in.
  $kf = Join-Path $env:ProgramData "ts-join-$PID.key"
  New-Item -Path $kf -ItemType File -Force | Out-Null
  icacls.exe $kf /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null
  if ($LASTEXITCODE -ne 0) { Remove-Item $kf -Force; Stop-Here 'could not lock the key file' }
  Set-Content -Path $kf -Value $AuthKey -NoNewline -Encoding ascii
  $AuthKey = $null
  $ok = $false
  try {
    foreach ($i in 1..12) {
      if ((Invoke-Native $ts up "--auth-key=file:$kf" "--hostname=$HostName" --unattended) -eq 0) { $ok = $true; break }
      Start-Sleep 5
    }
  } finally { Remove-Item $kf -Force -ErrorAction SilentlyContinue }
  if (-not $ok) { Stop-Here 'Tailscale could not join' }

  Say 'Turning on remote login for your coworker (OpenSSH Server)'
  if ((Get-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0').State -ne 'Installed') {
    Add-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0' | Out-Null
  }
  Start-Service sshd
  Set-Service -Name sshd -StartupType Automatic
  Set-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -RemoteAddress 100.64.0.0/10

  Say "Letting your coworker's key in"
  $ak = 'C:\ProgramData\ssh\administrators_authorized_keys'
  if (-not (Test-Path $ak) -or -not (Select-String -Path $ak -SimpleMatch $LeadKey -Quiet)) { Add-Content -Path $ak -Value $LeadKey -Encoding ascii }
  icacls.exe $ak /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null

  Say 'Turning password sign-in off'
  $cfg = 'C:\ProgramData\ssh\sshd_config'
  $lines = @(Get-Content $cfg) | Where-Object { $_ -notmatch '^\s*(PasswordAuthentication|KbdInteractiveAuthentication)\s' }
  $m = [Array]::FindIndex([string[]]$lines, [Predicate[string]] { param($l) $l -match '^\s*Match\s' })
  $add = @('PasswordAuthentication no', 'KbdInteractiveAuthentication no')
  $new = if ($m -lt 0) { $lines + $add } elseif ($m -eq 0) { $add + $lines } else { $lines[0..($m - 1)] + $add + $lines[$m..($lines.Count - 1)] }
  Copy-Item $cfg "$cfg.before-add-computer" -Force
  Set-Content -Path $cfg -Value $new -Encoding ascii
  $sshd = "$env:WINDIR\System32\OpenSSH\sshd.exe"
  if ((Invoke-Native $sshd -t) -ne 0) {
    # An older OpenSSH may not know KbdInteractiveAuthentication.
    Set-Content -Path $cfg -Value ($new | Where-Object { $_ -ne 'KbdInteractiveAuthentication no' }) -Encoding ascii
    if ((Invoke-Native $sshd -t) -ne 0) { Copy-Item "$cfg.before-add-computer" $cfg -Force; Stop-Here 'the SSH settings check failed; nothing was changed' }
  }
  Restart-Service sshd
} catch { Stop-Here $_.Exception.Message }

Say 'Done. Your coworker takes it from here. You can close this window.'
Read-Host 'Press Enter to close'
