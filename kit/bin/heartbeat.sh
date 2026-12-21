#!/bin/bash
# heartbeat.sh: tell the client's Board this machine is alive (fleet-page S6.1.4). The medic job's
# check runs it first, every 5 minutes, with no model and no Claude open: it POSTs
# $BOARD_URL/api/machines/heartbeat with this machine's own token.
#
# kit.conf: BOARD_URL, MACHINE_KEY (the machine's key on the Fleet page; default: the host name in
# lower case) and MACHINE_TOKEN_FILE or MACHINE_TOKEN_CMD (the token shown once when the machine was
# added; kept in the client's 1Password and this machine's keychain, never in kit.conf).
# With no BOARD_URL or no token set the machine isn't on the Fleet page yet: it does nothing, exit 0.
# Prints nothing, so the medic's check output stays the doctor's; each run adds one line to
# <state>/logs/heartbeat.log, and a good run stamps <state>/heartbeat-ok (doctor.sh reads it).
# The token goes to curl on standard input, never on a command line, and is never printed.
# Exit 0 sent or not set up; 1 the post failed. Test seams: CURL, KIT_CONF.
set -uo pipefail
# shellcheck source=../lib/common.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/common.sh"
conf_load || exit 2
[[ -n $BOARD_URL && ( -n $MACHINE_TOKEN_FILE || -n $MACHINE_TOKEN_CMD ) ]] || exit 0
mkdir -p "$STATE_DIR/logs"
log() { printf '%s %s\n' "$(now_iso)" "$*" >>"$STATE_DIR/logs/heartbeat.log"; }

t=""
if [[ -n $MACHINE_TOKEN_FILE ]]; then t=$(head -n 1 "$MACHINE_TOKEN_FILE" 2>/dev/null) || t=""
else t=$(bash -c "$MACHINE_TOKEN_CMD" 2>/dev/null | head -n 1) || t=""; fi
t=${t//[$'\r\t ']/}
[[ -n $t ]] || { log "fail: no token from MACHINE_TOKEN_FILE or MACHINE_TOKEN_CMD"; exit 1; }

key=${MACHINE_KEY:-$(hostname -s 2>/dev/null | tr 'A-Z' 'a-z')}
case $(uname -s) in Darwin) os=macOS ;; Linux) os=Linux ;; *) os=$(uname -s) ;; esac
ip=$(tailscale ip -4 2>/dev/null | head -n 1)
# The medic is well when its own job's last run did not fail.
# (failed-jobs.sh exits 1 when any job failed, so its output is read, not its exit code.)
failed=$("$KIT_DIR/bin/failed-jobs.sh" 2>/dev/null); medic=true
[[ $failed == *$'job medic '* || $failed == "job medic "* ]] && medic=false
# The off switches on this machine (one-folder-every-agent S11.6): <state>/jobs/off-<key> stops one job,
# <state>/jobs/off stops all ("*"). Sent every time, so the Fleet page never hides one and clears a removed one.
off=()
[[ -f $STATE_DIR/jobs/off ]] && off+=("*")
for f in "$STATE_DIR"/jobs/off-*; do [[ -f $f ]] && off+=("${f##*/off-}"); done
offj=$(printf '%s\n' "${off[@]+"${off[@]}"}" | jq -R . | jq -cs 'map(select(. != ""))')
body=$(jq -cn --arg m "$key" --arg os "$os" --arg ip "$ip" --argjson ok "$medic" --argjson off "$offj" \
  '{machine: $m, os: $os, medic_ok: $ok, off_jobs: $off} + (if $ip != "" then {tailscale_ip: $ip} else {} end)')

if err=$(printf 'header = "Authorization: Bearer %s"\n' "$t" |
  "${CURL:-curl}" -sS -f --max-time 20 -K - -H 'Content-Type: application/json' -d "$body" \
    "${BOARD_URL%/}/api/machines/heartbeat" 2>&1 >/dev/null); then
  log "ok: $key"; now_iso >"$STATE_DIR/heartbeat-ok"; exit 0
fi
log "fail: $(tail -n 1 <<<"$err" | cut -c1-160)"; exit 1
