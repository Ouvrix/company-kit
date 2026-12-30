#!/bin/bash
# heartbeat.sh [--job-start <coworker> <job> | --job-end <coworker> <job> ok|fail [<result line>]]: tell the client's Board this machine is alive (fleet-page S6.1.4). The medic job's
# check runs it first, every 5 minutes, with no model and no Claude open, and bin/run-job.sh keeps running
# it every 5 minutes while a medic run lasts longer (#561). It POSTs
# $BOARD_URL/api/machines/heartbeat with this machine's own token.
#
# kit.conf: BOARD_URL, MACHINE_KEY (the machine's key on the Fleet page; default: the host name in
# lower case) and MACHINE_TOKEN_FILE or MACHINE_TOKEN_CMD (the token shown once when the machine was
# added; kept in the client's 1Password and this machine's keychain, never in kit.conf).
# Where the sync service runs, the heartbeat also carries its last run (sync_at, sync_result), read
# from its log, ~/.ouvrix/proof-test/logs/sync.jsonl; with no log it sends neither (#880).
# --job-start and --job-end report one run of a job on the same route and token, as `job_run`, with the
# run's result line at the end (one-folder-every-agent S11.5); bin/run-job.sh calls them. They send no
# machine facts, and leave heartbeat-ok to the medic's own heartbeat, which the doctor watches.
# With no BOARD_URL or no token set the machine isn't on the Fleet page yet: it does nothing, exit 0.
# Prints nothing, so the medic's check output stays the doctor's; each run adds one line to
# <state>/logs/heartbeat.log, and a good run stamps <state>/heartbeat-ok (doctor.sh reads it).
# The token goes to curl on standard input, never on a command line, and is never printed.
# Exit 0 sent or not set up; 1 the post failed. Test seams: CURL, KIT_CONF.
set -uo pipefail
# shellcheck source=../lib/common.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/common.sh"
conf_load || exit 2
run='' what=''
case ${1:-} in
'') ;;
--job-start | --job-end)
  [[ -n ${2:-} && -n ${3:-} ]] || { echo "heartbeat: $1 needs a coworker and a job" >&2; exit 2; }
  what=" ${1#--} $3"
  # The Board takes a result line of up to 300 UTF-16 units, where an emoji is two; jq counts it as one.
  run=$(jq -cn --arg e "${1#--job-}" --arg c "$2" --arg j "$3" --arg s "${4:-}" --arg r "${5:-}" \
    'def cut($n): reduce explode[] as $c ({left: $n, out: []}; (if $c > 65535 then 2 else 1 end) as $w
       | if .left < $w then .left = 0 else .left -= $w | .out += [$c] end) | .out | implode;
     {coworker: $c, job: $j, event: $e} + (if $e == "end" then {status: $s} + (if $r != "" then {result: $r[0:300] | cut(300)} else {} end) else {} end)') || exit 1
  ;;
*) echo "heartbeat: unknown option $1" >&2; exit 2 ;;
esac
[[ -n $BOARD_URL && ( -n $MACHINE_TOKEN_FILE || -n $MACHINE_TOKEN_CMD ) ]] || exit 0
mkdir -p "$STATE_DIR/logs"
log() { printf '%s %s\n' "$(now_iso)" "$*" >>"$STATE_DIR/logs/heartbeat.log"; }

t=""
if [[ -n $MACHINE_TOKEN_FILE ]]; then t=$(head -n 1 "$MACHINE_TOKEN_FILE" 2>/dev/null) || t=""
else t=$(bash -c "$MACHINE_TOKEN_CMD" 2>/dev/null | head -n 1) || t=""; fi
t=${t//[$'\r\t ']/}
[[ -n $t ]] || { log "fail:$what no token from MACHINE_TOKEN_FILE or MACHINE_TOKEN_CMD"; exit 1; }

key=${MACHINE_KEY:-$(hostname -s 2>/dev/null | tr '[:upper:]' '[:lower:]')}

# post <body>: send it; the Board's answer goes to $answer, curl's error to $err.
post() {
  answer=$(printf 'header = "Authorization: Bearer %s"\n' "$t" |
    "${CURL:-curl}" -sS -f --max-time 20 -K - -H 'Content-Type: application/json' -d "$1" \
      "${BOARD_URL%/}/api/machines/heartbeat" 2>&1) && return 0
  err=$(tail -n 1 <<<"$answer" | cut -c1-160); return 1
}

if [[ -n $run ]]; then
  post "$(jq -cn --arg m "$key" --argjson r "$run" '{machine: $m, job_run: $r}')" || { log "fail:$what $err"; exit 1; }
  # A Board from before S11.5 answers 200 and ignores job_run, so only its own echo counts as recorded.
  jq -e '.job_run' >/dev/null 2>&1 <<<"$answer" || { log "fail:$what the Board did not record it"; exit 1; }
  log "ok:$what"; exit 0
fi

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
# The sync service's last run (#880): ok is ok; offline, error, conflict and push-failed are fail. A
# skipped or paused run synced nothing, so the run before it counts. Only the sync service writes the
# log; this reads its end, and a line that doesn't parse (half written) is passed over.
sync={}
log_file=$HOME/.ouvrix/proof-test/logs/sync.jsonl
if [[ -f $log_file ]]; then
  sync=$(tail -n 500 "$log_file" | jq -Rnc '[inputs | fromjson? | objects
    | select((.ts | type) == "string" and (.ts | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")))
    | select(.status | IN("ok", "offline", "error", "conflict", "push-failed"))]
    | last | if . then {sync_at: .ts, sync_result: (if .status == "ok" then "ok" else "fail" end)} else {} end' 2>/dev/null) || sync={}
fi
body=$(jq -cn --argjson sync "${sync:-"{}"}" --arg m "$key" --arg os "$os" --arg ip "$ip" --argjson ok "$medic" --argjson off "$offj" \
  '{machine: $m, os: $os, medic_ok: $ok, off_jobs: $off} + (if $ip != "" then {tailscale_ip: $ip} else {} end) + $sync')

if post "$body"; then log "ok: $key"; now_iso >"$STATE_DIR/heartbeat-ok"; exit 0; fi
log "fail: $err"; exit 1
