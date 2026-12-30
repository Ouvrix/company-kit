# bin/medic.ps1: the kit's medic check for a Windows computer without WSL. No model runs here.
# Task Scheduler runs it every 5 minutes (bin/medic-install.ps1). It asks keeper.ps1 for the agent's
# state and Claude Code whether it is signed in, then writes what the Mac and Linux medic writes:
#   <StateDir>\doctor-last        epoch seconds, UTC time, exit code, then the FAIL lines. Kit watch
#                                 posts in #team-ops when it is over 20 minutes old: the medic stopped.
#   <StateDir>\jobs\results.log   one line a run; heartbeat.ps1 reads medic_ok from it.
# It starts nothing itself: the keeper's own task does that every minute, so an agent that is down is
# asked about again for -GraceSec before it is a FAIL.
# Off switch: <StateDir>\jobs\off-medic (who and why inside), or jobs\off for every job.
# Exit 0 when all is well or it is off, 1 on a FAIL.
# Keep this file ASCII: Windows PowerShell 5.1 reads a file with no BOM as ANSI.
param(
  [string]$StateDir = (Join-Path $env:USERPROFILE ".coworker"),
  [string]$Claude = (Join-Path $env:USERPROFILE ".local\bin\claude.exe"),
  [int]$GraceSec = 75
)
$ErrorActionPreference = "Stop"

$jobs = Join-Path $StateDir "jobs"
$null = New-Item -ItemType Directory -Force -Path $jobs
foreach ($f in "off", "off-medic") { if (Test-Path (Join-Path $jobs $f) -PathType Leaf) { exit 0 } }

$fails = @()
$clock = [Diagnostics.Stopwatch]::StartNew()
while ($true) {
  $agent = "$(& (Join-Path $PSScriptRoot 'keeper.ps1') -Status -StateDir $StateDir)"
  $down = $LASTEXITCODE -ne 0
  if (-not $down -or $clock.Elapsed.TotalSeconds -ge $GraceSec) { break }
  Start-Sleep -Seconds 5
}
if ($down) { $fails += "FAIL agent: $agent" }
$signedIn = $false
try { $signedIn = (& $Claude auth status | Out-String | ConvertFrom-Json).loggedIn -eq $true } catch { }
if (-not $signedIn) { $fails += "FAIL sign-in: Claude Code is not signed in on this computer" }

$now = [DateTimeOffset]::UtcNow
$iso = $now.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
$rc = [int]($fails.Count -gt 0)
$last = Join-Path $StateDir "doctor-last"
Set-Content -Path "$last.tmp" -Value (@("$($now.ToUnixTimeSeconds())", $iso, "$rc") + $fails) -Encoding ascii
Move-Item "$last.tmp" $last -Force
$results = Join-Path $jobs "results.log"
Add-Content -Path $results -Value "$iso medic $(if ($rc) { "fail: $($fails -join '; ')" } else { "check ok, agent $agent" })" -Encoding ascii
$lines = @(Get-Content $results)
if ($lines.Count -gt 2000) { Set-Content -Path $results -Value $lines[-1000..-1] -Encoding ascii }
exit $rc
