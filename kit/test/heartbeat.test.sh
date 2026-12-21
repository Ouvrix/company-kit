#!/bin/bash
# Tests for bin/heartbeat.sh (fleet-page S6.1.4) with a fake curl, and for the medic's stale-heartbeat FAIL.
# Run: bash test/heartbeat.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export KIT_CONF=$tmp/kit.conf; mkdir -p "$tmp/fake" "$tmp/repo"
HB=$kit_src/bin/heartbeat.sh; ST=$tmp/state; TOKEN=tok_$(printf 'a%.0s' {1..39})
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
finish
