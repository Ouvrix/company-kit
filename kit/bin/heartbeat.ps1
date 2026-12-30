# bin/heartbeat.ps1: bin/heartbeat.sh for a Windows computer without WSL. It tells the client's Board
# this machine is alive: one POST to <BoardUrl>/api/machines/heartbeat with this machine's own token,
# the same fields as heartbeat.sh. bin/heartbeat-install.ps1 runs it every 5 minutes.
#
# The token is read from -TokenFile and sent in a header from inside this process: it is never on a
# command line, and never written to the log.
# medic_ok is sent only when <StateDir>\jobs\results.log holds a medic result from the last 45 minutes
# (medic-watch.sh's limit), so a computer with no medic, or a stopped one, never claims a well one.
# medic_at is that result's own time, because a heartbeat repeats a result for as long as it is recent.
# sync_at and sync_result are sent only when the sync log has a run.
# Each run adds one line to <StateDir>\logs\heartbeat.log, and a good run stamps <StateDir>\heartbeat-ok.
# -DryRun prints the body it would send, reads no token, sends nothing and writes nothing.
# Exit 0 sent; 1 not sent.
# Keep this file ASCII: Windows PowerShell 5.1 reads a file with no BOM as ANSI.
param(
  [string]$BoardUrl,
  [string]$MachineKey = [Environment]::MachineName.ToLowerInvariant(),
  [string]$TokenFile = (Join-Path $env:USERPROFILE ".ouvrix\secrets\machine-heartbeat.token"),
  [string]$StateDir = (Join-Path $env:USERPROFILE ".coworker"),
  [string]$SyncLog = (Join-Path $env:USERPROFILE ".ouvrix\proof-test\logs\sync.jsonl"),
  [switch]$DryRun
)
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

function NowIso { [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture) }
function Log($text) {
  $dir = Join-Path $StateDir "logs"
  $null = New-Item -ItemType Directory -Force -Path $dir
  Add-Content -Path (Join-Path $dir "heartbeat.log") -Value "$(NowIso) $text" -Encoding ascii
}

$body = [ordered]@{ machine = $MachineKey; os = "Windows" }

# The medic's last outcome, by the rules of bin/failed-jobs.sh.
$medic = $null
$medicAt = ""
$results = Join-Path $StateDir "jobs\results.log"
if (Test-Path $results) {
  foreach ($line in Get-Content $results) {
    if ($line -cmatch '^(\S+) medic fail: ') { $medicAt = $Matches[1]; $medic = $false }
    elseif ($line -cmatch '^(\S+) medic exit=(\S+)') { $medicAt = $Matches[1]; $medic = ($Matches[2] -eq "0" -and $line -cmatch ' :: .* proof_after=\S+ pass( |$)') }
    elseif ($line -cmatch '^(\S+) medic check ok,') { $medicAt = $Matches[1]; $medic = $true }
  }
}
# An old result, a stamp more than 5 minutes ahead of this clock, or one that doesn't parse says
# nothing about the medic now.
$at = [DateTime]::MinValue
$utc = [Globalization.DateTimeStyles]"AssumeUniversal, AdjustToUniversal"
if ($null -ne $medic -and [DateTime]::TryParseExact($medicAt, "yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture, $utc, [ref]$at) -and
    ([DateTime]::UtcNow - $at).TotalMinutes -le 45 -and ([DateTime]::UtcNow - $at).TotalMinutes -ge -5) {
  $body.medic_ok = $medic
  $body.medic_at = $medicAt
}

# The off switches: jobs\off stops every job ("*"), jobs\off-<key> one job. Sent every time, so a
# removed switch clears on the Fleet page.
$off = @()
if (Test-Path (Join-Path $StateDir "jobs\off") -PathType Leaf) { $off += "*" }
$jobs = Join-Path $StateDir "jobs"
if (Test-Path $jobs) { $off += @(Get-ChildItem -Path $jobs -Filter "off-*" -File | Sort-Object Name | ForEach-Object { $_.Name.Substring(4) }) }
$body.off_jobs = [string[]]$off

try { $ip = @(& tailscale ip -4 2>$null)[0]; if ($ip) { $body.tailscale_ip = "$ip".Trim() } } catch { }

# The sync service's last run: ok is ok; offline, error, conflict and push-failed are fail. A skipped
# or paused run synced nothing, so the run before it counts. A line that doesn't parse is passed over.
try {
  if (Test-Path $SyncLog) {
    $last = $null
    foreach ($line in Get-Content $SyncLog -Tail 500) {
      try { $run = $line | ConvertFrom-Json } catch { continue }
      if (@("ok", "offline", "error", "conflict", "push-failed") -cnotcontains $run.status) { continue }
      $ts = $run.ts
      # PowerShell 7 turns an ISO time into a DateTime; 5.1 leaves the text.
      if ($ts -is [DateTime]) { $ts = $ts.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture) }
      if ($ts -cnotmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$') { continue }
      $last = @{ at = $ts; result = $(if ($run.status -ceq "ok") { "ok" } else { "fail" }) }
    }
    if ($last) { $body.sync_at = $last.at; $body.sync_result = $last.result }
  }
} catch { } # an unreadable log never stops the heartbeat

$json = $body | ConvertTo-Json -Compress
if ($DryRun) { $json; exit 0 }

if ($BoardUrl -notmatch '^https://') { Log "fail: -BoardUrl must start with https://"; exit 1 }
$token = ""
try { $token = "$(@(Get-Content $TokenFile)[0])".Trim() } catch { }
# Checked before use: a malformed value could be quoted back in an error message.
if ($token -cnotmatch '^[A-Za-z0-9_-]{43}$') { Log "fail: no token in the token file"; exit 1 }

try {
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $null = Invoke-RestMethod -Method Post -Uri "$($BoardUrl.TrimEnd('/'))/api/machines/heartbeat" -TimeoutSec 20 `
    -Headers @{ Authorization = "Bearer $token" } -ContentType "application/json" -Body $json
} catch {
  $why = ("$($_.Exception.Message)" -replace [regex]::Escape($token), "***") -replace '\s+', ' '
  Log "fail: $($why.Substring(0, [Math]::Min(160, $why.Length)))"
  exit 1
}
Log "ok: $MachineKey"
Set-Content -Path (Join-Path $StateDir "heartbeat-ok") -Value (NowIso) -Encoding ascii
exit 0
