# bin/keeper.ps1: bin/keeper.sh for a Windows computer without WSL. It keeps one Claude Code session
# open, with no window and nobody signed in. bin/medic-install.ps1 puts it on Task Scheduler.
#   keeper.ps1           start the agent, hold it, and end when it ends. The task starts this again
#                        every minute, so a dead agent is back within about a minute.
#   keeper.ps1 -Status   one line: running or starting (exit 0), off with who and why (exit 0), or
#                        down (exit 1)
# The agent is `claude -p` reading messages from a pipe this script holds, so it ends with this script.
# It has no tools and no files. It counts as running only after it has answered one line; one that
# gives an error (signed out, usage limit) or no answer in -AnswerSec is stopped and logged.
# As in keeper.sh: <StateDir>\keeper\off (who and why inside) starts nothing, and after 3 starts in 30
# minutes it starts nothing more until the oldest is 30 minutes old.
# State: <StateDir>\keeper\agent.json. Log: <StateDir>\logs\keeper.log.
# Keep this file ASCII: Windows PowerShell 5.1 reads a file with no BOM as ANSI.
param(
  [switch]$Status,
  [string]$StateDir = (Join-Path $env:USERPROFILE ".coworker"),
  [string]$Claude = (Join-Path $env:USERPROFILE ".local\bin\claude.exe"),
  [string]$Model = "haiku",
  [int]$AnswerSec = 180
)
$ErrorActionPreference = "Stop"

$state = Join-Path $StateDir "keeper"
$agentFile = Join-Path $state "agent.json"
$offFile = Join-Path $state "off"
$startsFile = Join-Path $state "starts"
$guardFile = Join-Path $state "said-guard"

function Epoch { [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
function NowIso { [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture) }
function Log($text) {
  $dir = Join-Path $StateDir "logs"
  $null = New-Item -ItemType Directory -Force -Path $dir
  Add-Content -Path (Join-Path $dir "keeper.log") -Value "$(NowIso) keeper: $text" -Encoding ascii
}
function Save-Agent($p, $answered) {
  @{ pid = $p.Id; ticks = "$($p.StartTime.ToUniversalTime().Ticks)"; answered = $answered } | ConvertTo-Json -Compress |
    Set-Content -Path $agentFile -Encoding ascii
}
# The agent this script started, if it still runs. The start time guards against a reused process id.
function Get-Agent {
  try {
    $a = Get-Content $agentFile -Raw | ConvertFrom-Json
    $p = Get-Process -Id $a.pid
    if ("$($p.StartTime.ToUniversalTime().Ticks)" -eq $a.ticks) { return @{ process = $p; answered = $a.answered } }
  } catch { }
}
function Get-Starts {
  $now = Epoch
  if (Test-Path $startsFile) { @(Get-Content $startsFile | Where-Object { $_ -match '^\d+$' -and $now - [long]$_ -lt 1800 }) }
}

if ($Status) {
  $a = Get-Agent
  if (Test-Path $offFile) { "off: $(@(Get-Content $offFile)[0])"; exit 0 }
  if ($a -and $a.answered) { "running: Claude process $($a.process.Id)"; exit 0 }
  if ($a) { "starting: Claude process $($a.process.Id) has not answered yet"; exit 0 }
  if (@(Get-Starts).Count -ge 3) { "down: no agent process; 3 starts in 30 minutes, so the keeper is waiting"; exit 1 }
  "down: no agent process"; exit 1
}

trap { Log "stopped on an error: $_"; exit 1 }
$null = New-Item -ItemType Directory -Force -Path $state
if (Test-Path $offFile) { exit 0 }
$starts = @(Get-Starts)
if ($starts.Count -ge 3) {
  if (-not (Test-Path $guardFile)) { Log "3 starts in 30 minutes; starting nothing more until the oldest is 30 minutes old"; $null = New-Item -ItemType File $guardFile }
  exit 1
}
Remove-Item $guardFile -Force -ErrorAction SilentlyContinue
# One left by a keeper that was killed. Its pipe is gone, so it can't be held again.
$old = Get-Agent
if ($old) {
  try { $old.process.Kill() } catch { } # it may be ending already
  $null = $old.process.WaitForExit(10000)
}

$work = Join-Path $state "work"
$null = New-Item -ItemType Directory -Force -Path $work
$i = New-Object Diagnostics.ProcessStartInfo
$i.FileName = $Claude
$i.Arguments = "-p --input-format stream-json --output-format stream-json --verbose --model $Model --safe-mode --tools `"`" --strict-mcp-config --no-session-persistence"
$i.WorkingDirectory = $work
$i.UseShellExecute = $false
$i.CreateNoWindow = $true
$i.RedirectStandardInput = $true
$i.RedirectStandardOutput = $true
Set-Content -Path $startsFile -Value (@($starts) + "$(Epoch)") -Encoding ascii
try { $p = [Diagnostics.Process]::Start($i) } catch { Log "could not start the agent: $($_.Exception.Message)"; exit 1 }
$why = "no answer in $AnswerSec seconds"
try {
  Save-Agent $p $null
  Log "started the agent, process $($p.Id)"
  try {
    $p.StandardInput.WriteLine('{"type":"user","message":{"role":"user","content":"Reply with the one word READY."}}')
    $p.StandardInput.Flush()
  } catch { } # it ended at once: the read below sees that
  $clock = [Diagnostics.Stopwatch]::StartNew()
  $ok = $false
  while (-not $ok) {
    $left = $AnswerSec * 1000 - $clock.ElapsedMilliseconds
    $read = $p.StandardOutput.ReadLineAsync()
    if ($left -le 0 -or -not $read.Wait([int]$left)) { break }
    if ($null -eq $read.Result) { $why = "it ended before answering"; break }
    try { $m = $read.Result | ConvertFrom-Json } catch { continue }
    if ($m.type -ne "result") { continue }
    if ($m.is_error) { $why = "Claude answered with an error: $($m.result)" -replace '\s+', ' '; break }
    $ok = $true
  }
  if (-not $ok) { Log "stopped the agent, process $($p.Id): $($why.Substring(0, [Math]::Min(200, $why.Length)))"; exit 1 }
  Save-Agent $p (NowIso)
  Log "the agent answered, process $($p.Id)"
  # Hold it. Reading to the end keeps its output pipe from filling.
  while ($null -ne $p.StandardOutput.ReadLine()) { }
  $p.WaitForExit()
  Log "the agent ended, process $($p.Id), exit $($p.ExitCode)"
  exit 0
} finally {
  if (-not $p.HasExited) { $p.Kill() }
}
