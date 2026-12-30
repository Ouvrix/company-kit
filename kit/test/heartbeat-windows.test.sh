#!/bin/bash
# test/heartbeat-windows.test.sh: bin/heartbeat.ps1 and bin/heartbeat-install.ps1, with the Board,
# tailscale, icacls and the Task Scheduler cmdlets stubbed. Needs PowerShell (pwsh); without it the
# test says so and passes.
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
if ! command -v pwsh >/dev/null; then echo "skip: no pwsh on this machine"; exit 0; fi

export USERPROFILE=$tmp/profile; mkdir -p "$USERPROFILE"
ST=$USERPROFILE/.coworker; TF=$USERPROFILE/.ouvrix/secrets/machine-heartbeat.token
SCRIPT=$USERPROFILE/.ouvrix/heartbeat/heartbeat.ps1
TOKEN=tok_$(printf 'a%.0s' {1..39})

cat >"$tmp/stubs.ps1" <<'PS'
function tailscale { "100.64.0.7" }
function Invoke-RestMethod($Method, $Uri, $TimeoutSec, $Headers, $ContentType, $Body) {
  Set-Content "$env:USERPROFILE/post" "$Method $Uri`n$($Headers.Authorization)`n$Body"
  if ($env:FAIL_POST) { throw "401 Unauthorized for $($Headers.Authorization)" }
}
function whoami.exe { "examplepc\alex" }
function icacls.exe { Add-Content "$env:USERPROFILE/icacls" "$args size=$((Get-Item $args[0]).Length)" }
function New-ScheduledTaskAction($Execute, $Argument) { "$Execute $Argument" }
function New-ScheduledTaskTrigger([switch]$AtStartup, [switch]$Once, $At, $RepetitionInterval) {
  if ($AtStartup) { "boot" } else { "every $($RepetitionInterval.TotalMinutes)m" }
}
function New-ScheduledTaskPrincipal($UserId, $LogonType, $RunLevel) { "$UserId $LogonType $RunLevel" }
function New-ScheduledTaskSettingsSet($MultipleInstances, $ExecutionTimeLimit, [switch]$AllowStartIfOnBatteries,
  [switch]$DontStopIfGoingOnBatteries, [switch]$StartWhenAvailable) { "$MultipleInstances" }
$null = New-Module {
  function Register-ScheduledTask { [CmdletBinding()] param([switch]$Force, $TaskName, $Action, $Trigger, $Principal, $Settings)
    if ($env:FAIL_REGISTER) { Write-Error "access denied"; return }
    Write-Host "register [$TaskName] [$Action] [$($Trigger -join ', ')] [$Principal]"
  }
  function Start-ScheduledTask { [CmdletBinding()] param($TaskName) Write-Host "start [$TaskName]" }
  function Unregister-ScheduledTask { [CmdletBinding(SupportsShouldProcess)] param($TaskName) Write-Host "unregister [$TaskName]" }
}
PS
run_ps() { pwsh -NoProfile -NonInteractive -Command ". '$tmp/stubs.ps1'; & '$kit_src/bin/$1' ${*:2}; exit \$LASTEXITCODE" 2>&1; }
send() { rm -f "$USERPROFILE/post"; run_ps heartbeat.ps1 -BoardUrl https://board.example.test/ -MachineKey office-pc "$@"; }
post() { cat "$USERPROFILE/post" 2>/dev/null; }
log() { tail -n 1 "$ST/logs/heartbeat.log" 2>/dev/null; }

# Install: the token comes on stdin.
out=$(echo "not-a-token" | run_ps heartbeat-install.ps1 -BoardUrl https://board.example.test -MachineKey office-pc); rc=$?
check "a wrong token: exit 1" "$rc" 1
hasnt "  is not repeated" "$out" "not-a-token"
check "  and nothing is stored" "$([[ -e $TF ]] && echo stored || echo none)" none
hasnt "  or registered" "$out" "register ["
out=$(echo "$TOKEN" | run_ps heartbeat-install.ps1 -BoardUrl http://board.example.test -MachineKey office-pc)
has "refuses plain http" "$out" "https://"
out=$(echo "$TOKEN" | run_ps heartbeat-install.ps1 -BoardUrl https://board.example.test -MachineKey "'Office PC'")
has "refuses a key that is not a Fleet key" "$out" "lower-case"

out=$(echo "$TOKEN" | run_ps heartbeat-install.ps1 -BoardUrl https://board.example.test -MachineKey office-pc); rc=$?
check "install: exit 0" "$rc" 0
check "the token is stored" "$(tr -d '\r\n' <"$TF")" "$TOKEN"
has "readable by this user, SYSTEM and Administrators only, locked while empty" "$(cat "$USERPROFILE/icacls")" \
  '/inheritance:r /grant:r examplepc\alex:F *S-1-5-18:F *S-1-5-32-544:F size=0'
check "the sender is copied" "$(cmp -s "$SCRIPT" "$kit_src/bin/heartbeat.ps1" && echo same)" same
has "starts at boot and every 5 minutes, signed out or not" "$out" "[boot, every 5m] [examplepc\alex S4U Limited]"
has "the task runs the copy" "$out" "heartbeat.ps1\" -BoardUrl https://board.example.test -MachineKey office-pc]"
has "starts it at once" "$out" "start [Ouvrix heartbeat]"
has "says installed" "$out" "installed:"
hasnt "the token is in no output or task command" "$out" "$TOKEN"
out=$(run_ps heartbeat-install.ps1 -BoardUrl https://board.example.test -MachineKey office-pc -KeepToken </dev/null); rc=$?
check "-KeepToken updates with no token given" "$rc|$(tr -d '\r\n' <"$TF")" "0|$TOKEN"
out=$(FAIL_REGISTER=1 run_ps heartbeat-install.ps1 -BoardUrl https://board.example.test -MachineKey office-pc -KeepToken </dev/null); rc=$?
check "registration fails: exit 1" "$rc" 1
hasnt "  does not say installed" "$out" "installed:"

# The sender.
out=$(send); rc=$?
check "sent: exit 0, no output" "$rc|$out" "0|"
has "posts to the heartbeat route" "$(post)" "Post https://board.example.test/api/machines/heartbeat"
has "the token is in the header" "$(post)" "Bearer $TOKEN"
has "names the machine and Windows" "$(post)" '{"machine":"office-pc","os":"Windows","off_jobs":[],"tailscale_ip":"100.64.0.7"}'
hasnt "no medic run: no medic_ok" "$(post)" medic_ok
has "the log has an ok line" "$(log)" "ok: office-pc"
check "the ok stamp is written" "$([[ -s $ST/heartbeat-ok ]] && echo yes)" yes

mkdir -p "$ST/jobs"
R=$ST/jobs/results.log
# ago <minutes>: a UTC stamp that long ago (BSD date, then GNU).
ago() { date -u -v-"$1"M +%FT%TZ 2>/dev/null || date -u -d "$1 minutes ago" +%FT%TZ; }
echo "$(ago 46) medic check ok, nothing to do" >"$R"; send >/dev/null
hasnt "an old ok result: no medic_ok" "$(post)" medic_ok
has "  the heartbeat still goes" "$(post)" '"machine":"office-pc"'
echo "$(ago 600) medic fail: disk" >"$R"; send >/dev/null
hasnt "an old failed result: no medic_ok" "$(post)" medic_ok
echo "not-a-time medic check ok, nothing to do" >"$R"; send >/dev/null
hasnt "a stamp that does not parse: no medic_ok" "$(post)" medic_ok
stamp=$(ago 40); echo "$stamp medic check ok, nothing to do" >"$R"; send >/dev/null
has "a 40 minute old ok check is recent" "$(post)" '"medic_ok":true'
has "  and goes with its own time, not the heartbeat's" "$(post)" "\"medic_at\":\"$stamp\""
stamp=$(date -u -v+30M +%FT%TZ 2>/dev/null || date -u -d "30 minutes" +%FT%TZ)
echo "$stamp medic check ok, nothing to do" >"$R"; send >/dev/null
has "  the stamp ahead is a real time" "$stamp" "Z"
hasnt "a stamp 30 minutes ahead of this clock: no medic_ok" "$(post)" medic_
echo "$(ago 10) medic fail: disk" >"$R"; send >/dev/null
has "a failed medic run: medic_ok false" "$(post)" '"medic_ok":false'
echo "$(ago 5) medic check ok, nothing to do" >>"$R"; send >/dev/null
has "a later ok check: medic_ok true" "$(post)" '"medic_ok":true'
echo "$(ago 1) medic exit=0 secs=3 :: x proof_after=1 fail" >>"$R"; send >/dev/null
has "a run that did not pass: false" "$(post)" '"medic_ok":false'

touch "$ST/jobs/off-robin-morning"; send >/dev/null
has "one off switch is still a list" "$(post)" '"off_jobs":["robin-morning"]'
touch "$ST/jobs/off"; send >/dev/null
has "jobs/off is *" "$(post)" '"off_jobs":["*","robin-morning"]'
rm -f "$ST/jobs/off" "$ST/jobs/off-robin-morning"

SL=$USERPROFILE/.ouvrix/proof-test/logs/sync.jsonl; mkdir -p "${SL%/*}"
run_line() { printf '{"ts":"%s","status":"%s"}\n' "$1" "$2" >>"$SL"; }
run_line 2026-12-25T10:00:00Z error; run_line 2026-12-25T10:01:00Z ok; send >/dev/null
has "an ok sync run" "$(post)" '"sync_at":"2026-12-25T10:01:00Z","sync_result":"ok"'
n=2
for s in error offline conflict push-failed; do
  run_line "2026-12-25T10:0$n:00Z" "$s"; send >/dev/null
  has "a $s run is fail" "$(post)" "\"sync_at\":\"2026-12-25T10:0$n:00Z\",\"sync_result\":\"fail\""
  n=$((n + 1))
done
run_line 2026-12-25T10:07:00Z ok; run_line 2026-12-25T10:08:00Z skipped; run_line 2026-12-25T10:09:00Z paused
printf '5\n{"ts":"2026-12-25T10:1' >>"$SL"; send >/dev/null
has "skipped, paused and half-written lines are passed over" "$(post)" '"sync_at":"2026-12-25T10:07:00Z","sync_result":"ok"'

# Failures: logged, exit 1, never the token.
rm -f "$ST/heartbeat-ok"; FAIL_POST=1 send >"$tmp/out"; rc=$?
check "post refused: exit 1" "$rc" 1
has "  the log says why" "$(log)" "fail: 401 Unauthorized for Bearer ***"
check "  no ok stamp" "$([[ -e $ST/heartbeat-ok ]] && echo yes || echo no)" no
hasnt "  the token is in no log or output" "$(cat "$ST/logs/heartbeat.log" "$tmp/out")" "$TOKEN"
echo "short secret" >"$TF"; send >/dev/null; rc=$?
check "a damaged token file: exit 1, nothing sent" "$rc|$(post)" "1|"
hasnt "  and its text is not logged" "$(log)" "short secret"

# -DryRun: the body only, no call, no write.
before=$(cat "$ST/logs/heartbeat.log")
out=$(send -DryRun)
has "dry run prints the body" "$out" '"machine":"office-pc"'
check "  sends nothing and logs nothing" "$(post)|$(cat "$ST/logs/heartbeat.log")" "|$before"

out=$(run_ps heartbeat-install.ps1 -Remove)
has "removes the task" "$out" "unregister [Ouvrix heartbeat]"
check "  the token and the script" "$([[ -e $TF || -e $SCRIPT ]] && echo left || echo gone)" gone
finish
