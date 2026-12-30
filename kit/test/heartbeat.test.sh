#!/bin/bash
# Tests for bin/heartbeat.sh (fleet-page S6.1.4) with a fake curl, and for the medic's stale-heartbeat FAIL.
# Run: bash test/heartbeat.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export KIT_CONF=$tmp/kit.conf; mkdir -p "$tmp/fake" "$tmp/repo"
export HOME=$tmp/home # the sync log is read from here, never from this machine's own
HB=$kit_src/bin/heartbeat.sh; ST=$tmp/state; TOKEN=tok_$(printf 'a%.0s' {1..39})
# shellcheck disable=SC2016 # the fake curl expands its own $@ and $FAKE_FAIL
printf '#!/bin/bash\ncat >"%s/cfg"; printf "%%s\\n" "$@" >"%s/args"\n[[ -n ${FAKE_FAIL:-} ]] && { echo "curl: (22) The requested URL returned error: 401" >&2; exit 22; }\necho "{}"\n' "$tmp" "$tmp" >"$tmp/fake/curl"
chmod +x "$tmp/fake/curl"; export CURL=$tmp/fake/curl
printf '#!/bin/bash\necho 100.64.0.7\n' >"$tmp/fake/tailscale"; chmod +x "$tmp/fake/tailscale"; export PATH=$tmp/fake:$PATH

# Not set up: no output, no call, exit 0.
write_conf "$KIT_CONF"; rm -f "$tmp/args"
out=$(bash "$HB" 2>&1); rc=$?
check "no BOARD_URL or token: exit 0" "$rc" "0"
check "  and says nothing" "$out" ""
check "  and calls nothing" "$([[ -e $tmp/args ]] && echo called || echo none)" "none"

# Set up: one POST to the Board, the token on stdin only.
echo "$TOKEN" >"$tmp/token"
write_conf "$KIT_CONF" "BOARD_URL=https://app.example.test/" "MACHINE_KEY=office-imac" "MACHINE_TOKEN_FILE=$tmp/token"
out=$(bash "$HB" 2>&1); rc=$?
check "sent: exit 0, no output" "$rc|$out" "0|"
args=$(cat "$tmp/args")
has "posts to the heartbeat route" "$args" "https://app.example.test/api/machines/heartbeat"
has "names the machine" "$args" '"machine":"office-imac"'
has "says the medic is well" "$args" '"medic_ok":true'
has "carries the Tailscale IP" "$args" '"tailscale_ip":"100.64.0.7"'
has "no off switch: an empty off_jobs list" "$args" '"off_jobs":[]'
has "the token reaches curl on stdin" "$(cat "$tmp/cfg")" "Bearer $TOKEN"
hasnt "the token is on no command line" "$args" "$TOKEN"
has "the log has one ok line" "$(cat "$ST/logs/heartbeat.log")" "ok: office-imac"
check "the ok stamp is written" "$([[ -s $ST/heartbeat-ok ]] && echo yes)" "yes"

# The token from a command, and a failed medic run reported.
write_conf "$KIT_CONF" "BOARD_URL=https://app.example.test" "MACHINE_KEY=office-imac" "MACHINE_TOKEN_CMD=echo $TOKEN"
mkdir -p "$ST/jobs"; echo "$(now_iso 2>/dev/null || date -u +%FT%TZ) medic fail: disk" >"$ST/jobs/results.log"
mkdir -p "$tmp/top/01-agents/medic/jobs/medic"; printf -- '---\nkey: medic\nowner: m\n---\n' >"$tmp/top/01-agents/medic/jobs/medic/CONTEXT.md"
export KIT_TOP=$tmp/top
bash "$HB"; has "token from a command works" "$(cat "$tmp/cfg")" "Bearer $TOKEN"
has "a failed medic run sends medic_ok false" "$(cat "$tmp/args")" '"medic_ok":false'

# The off switches (one-folder-every-agent S11.6): each off-<key> file, and jobs/off as "*", so the Fleet page shows them.
touch "$ST/jobs/off-robin-morning"; bash "$HB"
has "an off-<key> file is reported" "$(cat "$tmp/args")" '"off_jobs":["robin-morning"]'
touch "$ST/jobs/off"; bash "$HB"
has "jobs/off is reported as *" "$(cat "$tmp/args")" '"off_jobs":["*","robin-morning"]'
rm -f "$ST/jobs/off" "$ST/jobs/off-robin-morning"; bash "$HB"
has "a removed switch clears" "$(cat "$tmp/args")" '"off_jobs":[]'

# The sync service's last run (#880), read from its log.
hasnt "no sync log: no sync_at" "$(cat "$tmp/args")" '"sync_at"'
hasnt "  and no sync_result" "$(cat "$tmp/args")" '"sync_result"'
SL=$HOME/.ouvrix/proof-test/logs/sync.jsonl; mkdir -p "${SL%/*}"
run_line() { printf '{"ts":"%s","machine":"testbox","status":"%s","note":""}\n' "$1" "$2" >>"$SL"; }
run_line 2026-12-25T10:00:00Z error; run_line 2026-12-25T10:01:00Z ok
bash "$HB"
has "an ok run: its time" "$(cat "$tmp/args")" '"sync_at":"2026-12-25T10:01:00Z"'
has "  and ok" "$(cat "$tmp/args")" '"sync_result":"ok"'
n=2
for st in error offline conflict push-failed; do
  run_line "2026-12-25T10:0$n:00Z" "$st"; bash "$HB"
  has "a $st run: its time" "$(cat "$tmp/args")" "\"sync_at\":\"2026-12-25T10:0$n:00Z\""
  has "  and fail" "$(cat "$tmp/args")" '"sync_result":"fail"'
  n=$((n + 1))
done
run_line 2026-12-25T10:07:00Z ok; run_line 2026-12-25T10:08:00Z skipped; run_line 2026-12-25T10:09:00Z paused
printf '5\n{"ts":"2026-12-25T10:1' >>"$SL"
bash "$HB"
has "skipped, paused and half-written lines are passed over" "$(cat "$tmp/args")" '"sync_at":"2026-12-25T10:07:00Z","sync_result":"ok"'
cp "$SL" "$tmp/sync.before"; FAKE_FAIL=1 bash "$HB"
check "a failed post leaves the sync log as it was" "$(cmp -s "$SL" "$tmp/sync.before" && echo same || echo changed)" "same"
echo "not json" >"$SL"; bash "$HB"; rc=$?
check "an unreadable log: the heartbeat is still sent" "$rc" "0"
hasnt "  with no sync_at" "$(cat "$tmp/args")" '"sync_at"'
rm -f "$SL"

# The sender stops working (the Board refuses): exit 1, a fail line, and the doctor's FAIL after 30 minutes.
rm -f "$ST/heartbeat-ok"; FAKE_FAIL=1 bash "$HB"; rc=$?
check "post refused: exit 1" "$rc" "1"
has "the log says why" "$(tail -n 1 "$ST/logs/heartbeat.log")" "fail: curl: (22)"
check "no ok stamp after a failure" "$([[ -e $ST/heartbeat-ok ]] && echo yes || echo no)" "no"
write_conf "$KIT_CONF" "BOARD_URL=https://app.example.test" "MACHINE_TOKEN_FILE=$tmp/token"
touch "$ST/jobs/worker-ok"; printf '%s %s\n' "$(date +%s)" x >"$ST/jobs/worker-ok"
out=$(KIT_TMUX=true bash "$kit_src/doctor.sh" --fails 2>&1)
has "doctor: no heartbeat ever is a FAIL" "$out" "FAIL  heartbeat: the Board has not heard from this machine in 30 minutes"
# The FAIL text must not change between runs (no timestamp), or run-job.sh never skips the model.
rm -f "$ST/heartbeat-ok"; FAKE_FAIL=1 bash "$HB"
o1=$(KIT_TMUX=true bash "$kit_src/doctor.sh" --fails 2>&1 | grep 'heartbeat:')
sleep 1; FAKE_FAIL=1 bash "$HB"
o2=$(KIT_TMUX=true bash "$kit_src/doctor.sh" --fails 2>&1 | grep 'heartbeat:')
has "the FAIL quotes the log" "$o1" "fail: curl: (22)"
check "the FAIL is identical across two failed heartbeats" "$o2" "$o1"
bash "$HB"
out=$(KIT_TMUX=true bash "$kit_src/doctor.sh" 2>&1)
has "doctor: a fresh heartbeat is ok" "$out" "ok    heartbeat: reached the Board within 30 minutes"
iso_old=$(date -u -r $(($(date +%s) - 3600)) +%FT%TZ 2>/dev/null || date -u -d '-1 hour' +%FT%TZ); echo "$iso_old" >"$ST/heartbeat-ok"
out=$(KIT_TMUX=true bash "$kit_src/doctor.sh" --fails 2>&1)
has "doctor: an hour-old heartbeat is a FAIL" "$out" "FAIL  heartbeat:"
# --- One run of a job on the same route and token (one-folder-every-agent S11.5).
# shellcheck disable=SC2016 # the fake curl expands its own variables
printf '#!/bin/bash\ncat >"%s/cfg"; printf "%%s\\n" "$@" >"%s/args"\n[[ -n ${FAKE_FAIL:-} ]] && { echo "curl: (22) The requested URL returned error: 400" >&2; exit 22; }\necho "$FAKE_ANSWER"\n' "$tmp" "$tmp" >"$tmp/fake/curl"
write_conf "$KIT_CONF" "BOARD_URL=https://app.example.test/" "MACHINE_KEY=office-imac" "MACHINE_TOKEN_FILE=$tmp/token"
sent() { sed -n '/^{/p' "$tmp/args"; }
export FAKE_ANSWER='{"ok":true,"job_run":{"job":"replies"}}'
rm -f "$ST/heartbeat-ok"
out=$(bash "$HB" --job-start casey replies 2>&1); rc=$?
check "job start: exit 0, no output" "$rc|$out" "0|"
check "job start: the body" "$(sent)" '{"machine":"office-imac","job_run":{"coworker":"casey","job":"replies","event":"start"}}'
has "job start: the same route" "$(cat "$tmp/args")" "https://app.example.test/api/machines/heartbeat"
hasnt "job start: the token is on no command line" "$(cat "$tmp/args")" "$TOKEN"
check "job start: logged" "$(tail -n 1 "$ST/logs/heartbeat.log" | cut -d' ' -f2-)" "ok: job-start replies"
check "job start: the medic's own stamp is left alone" "$([[ -e $ST/heartbeat-ok ]] && echo yes || echo no)" "no"
line='2026-12-26T10:00:00Z replies proof_before=3 proof_after=0 pass said "bonjour" to 3'
bash "$HB" --job-end casey replies ok "$line"
check "job end: carries the result line as it is" "$(sent | jq -r '.job_run | .event, .status, .result')" "$(printf 'end\nok\n%s' "$line")"
bash "$HB" --job-end casey replies ok "$(printf 'x%.0s' {1..400})"
check "job end: a long line is cut to what the Board takes" "$(sent | jq '.job_run.result | length')" "300"
# The Board counts UTF-16 units, two for each emoji (Grace, PR 917): 230 of them are 460.
units() { sent | jq '.job_run.result | [explode[] | if . > 65535 then 2 else 1 end] | add'; }
bash "$HB" --job-end casey replies ok "$line$(printf '😀%.0s' {1..230})"
check "job end: a line of emoji is cut to 300 of the Board's units, or 299" "$(($(units) >= 299 && $(units) <= 300))" "1"
has "  and keeps its start" "$(sent | jq -r .job_run.result)" "$line"
bash "$HB" --job-end casey replies fail ""
check "job end: no result line sends none" "$(sent | jq -c .job_run)" '{"coworker":"casey","job":"replies","event":"end","status":"fail"}'
FAKE_ANSWER='{"ok":true}' bash "$HB" --job-end casey replies ok "$line"; rc=$?
check "a Board that ignores job_run is not logged as recorded" "$rc $(tail -n 1 "$ST/logs/heartbeat.log" | cut -d' ' -f2-)" "1 fail: job-end replies the Board did not record it"
FAKE_FAIL=1 bash "$HB" --job-end casey replies ok "$line"; rc=$?
check "a refused post: exit 1" "$rc" "1"
has "  and the log names the job" "$(tail -n 1 "$ST/logs/heartbeat.log")" "fail: job-end replies curl: (22)"
bash "$HB" --job-start casey 2>/dev/null; check "no job named: exit 2" "$?" "2"
# The doctor quotes the medic's own heartbeat, never a job's line, and a machine called job-box still counts.
rm -f "$ST/heartbeat-ok"
printf '%s\n' "2026-12-26T10:00:00Z fail: curl: (6) no host" "2026-12-26T10:01:00Z ok: job-start replies" \
  "2026-12-26T10:02:00Z fail: job-end replies stopped after 30s" >"$ST/logs/heartbeat.log"
has "doctor: a job's line is not quoted as the heartbeat's" "$(KIT_TMUX=true bash "$kit_src/doctor.sh" --fails 2>&1 | grep 'heartbeat:')" "fail: curl: (6) no host"
echo "2026-12-26T10:03:00Z ok: job-box" >>"$ST/logs/heartbeat.log"
has "doctor: a machine named job-box is not taken for a job" "$(KIT_TMUX=true bash "$kit_src/doctor.sh" --fails 2>&1 | grep 'heartbeat:')" "ok: job-box"
write_conf "$KIT_CONF"; rm -f "$tmp/args"
bash "$HB" --job-start casey replies; rc=$?
check "job run, machine not on the Fleet page: exit 0, nothing sent" "$rc $([[ -e $tmp/args ]] && echo sent || echo none)" "0 none"

finish
