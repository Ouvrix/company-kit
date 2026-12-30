#!/bin/bash
# Tests for bin/workers.sh with a fake claude that sleeps. Run: bash test/workers.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export KIT_CONF=$tmp/kit.conf
mkdir -p "$tmp/repo" "$tmp/fake"
write_conf "$KIT_CONF" "MAX_WORKERS=2"
WK=$kit_src/bin/workers.sh; W=$tmp/state/workers
cat >"$tmp/fake/claude" <<'F'
#!/bin/bash
echo "tmpdir: $TMPDIR"; echo "brief: $2"; echo "model: $4"; echo "cwd: $(pwd -P)"; echo "seat: ${CLAUDE_CONFIG_DIR:-none}"
printf '%s\n' "$@" >"$(dirname "$0")/args"
sleep "$(cat "$(dirname "$0")/secs" 2>/dev/null || echo 30)"
echo "closed: 7"
F
chmod +x "$tmp/fake/claude"; echo 30 >"$tmp/fake/secs"
echo "Close item 7." >"$tmp/brief"
pids=()
cleanup() { for p in ${pids[@]+"${pids[@]}"}; do kill "$p" 2>/dev/null; done; rm -rf "$tmp"; }
trap cleanup EXIT

# --- A worker started from a run that then ends keeps running, and is counted by its PID.
out=$(bash -c "bash '$WK' start team-a '$tmp/brief'; exit 0"); rc=$?
has "start: says which worker and its PID" "$out" "started: team-a pid "
read -r pa _ <"$W/team-a.pid"; pids+=("$pa")
sleep 1
check "start: the worker outlives the run that started it" "$(kill -0 "$pa" 2>/dev/null && echo alive)" "alive"
kill -HUP "$pa" 2>/dev/null; sleep 1
check "start: the hangup at the end of a run doesn't stop it" "$(kill -0 "$pa" 2>/dev/null && echo alive)" "alive"
check "count: one live worker" "$(bash "$WK" count)" "workers: 1"
wtmp=$(sed -n 's/^tmpdir: //p' "$W/team-a.log")
has "start: the worker has its own TMPDIR (#877)" "$wtmp" "$tmp/state/tmp/worker-team-a."
has "start: the worker got the brief" "$(cat "$W/team-a.log")" "brief: Close item 7."
# An absolute path in a permission rule starts with //. With one slash the deny blocks nothing (#875).
sleep 1; args=$(tr '\n' ' ' <"$tmp/fake/args")
has "deny: ~/.ssh by an absolute-path rule" "$args" " Read(/$HOME/.ssh/**) "
has "deny: <state>/secrets by an absolute-path rule" "$args" " Read(/$tmp/state/secrets/**) "
has "start: the heavy model" "$(cat "$W/team-a.log")" "model: heavy-model"

# --- A process that only looks like a worker is not counted (the count once said 4 for 0).
(exec -a "claude -p decoy" sleep 30) & pids+=("$!")
echo "99999999 2026-12-19T00:00:00Z" >"$W/ghost.pid"
check "count: a look-alike process and a dead PID are not workers" "$(bash "$WK" count)" "workers: 1"
check "count: the dead PID's file is dropped" "$(test -e "$W/ghost.pid" && echo kept || echo dropped)" "dropped"

# --- The same name twice, and MAX_WORKERS.
bash "$WK" start team-a "$tmp/brief" >/dev/null 2>"$tmp/err"; rc=$?
check "start: the same name twice is refused" "$rc $(cat "$tmp/err")" "1 refused: worker team-a is still running"
bash "$WK" start team-b "$tmp/brief" >/dev/null
check "start: another start keeps a live worker's TMPDIR (#877)" "$(test -d "$wtmp" && echo kept || echo gone)" "kept"
read -r pb _ <"$W/team-b.pid"; pids+=("$pb")
bash "$WK" start qa "$tmp/brief" >/dev/null 2>"$tmp/err"; rc=$?
check "start: refused at MAX_WORKERS" "$rc $(cat "$tmp/err")" "1 refused: 2 workers running, the most is 2"
mkdir -p "$tmp/state/keeper"; echo "kate: paused" >"$tmp/state/keeper/pause"
bash "$WK" start team-c "$tmp/brief" >/dev/null 2>"$tmp/err"; rc=$?
check "start: refused while the keeper is paused (#469 fix 4)" "$rc $(cat "$tmp/err")" "1 refused: the lead is paused (kate: paused)"
rm "$tmp/state/keeper/pause"
check "list: one line per live worker" "$(bash "$WK" list | cut -d' ' -f1-2 | sort | tr '\n' ' ')" "team-a pid team-b pid "
check "show: a live worker is running" "$(bash "$WK" show team-a | head -n 1)" "running"

# --- A worker that finishes leaves the count, and its log holds its report.
kill "$pa" "$pb" 2>/dev/null; wait "$pa" "$pb" 2>/dev/null; sleep 1
check "count: finished workers leave the count" "$(bash "$WK" count)" "workers: 0"
echo 0 >"$tmp/fake/secs"
bash "$WK" start team-c "$tmp/brief" >/dev/null; sleep 2
out=$(bash "$WK" show team-c)
check "show: a worker that ended is finished" "$(head -n 1 <<<"$out")" "finished"
has "show: its report is in the log" "$out" "closed: 7"
bash "$WK" show nobody >/dev/null 2>&1; rc=$?
check "show: an unknown worker exits 1" "$rc" "1"

# --- Every start is a model run in the results log, and the daily cap holds workers too (#472).
R=$tmp/state/jobs/results.log
check "cap: each start is logged as a model run" "$(grep -c " model-run pid " "$R")" "3"
has "cap: the heavy model by default" "$(grep " worker-team-c model-run " "$R")" "model heavy-model"
bash "$WK" start team-r "$tmp/brief" routine >/dev/null; sleep 1
has "start routine: the routine model" "$(cat "$W/team-r.log")" "model: routine-model"
bash "$WK" start team-x "$tmp/brief" giant >/dev/null 2>&1; rc=$?
check "start: an unknown model class is a usage error" "$rc" "2"
write_conf "$KIT_CONF" "MAX_WORKERS=2" "MAX_MODEL_RUNS_PER_DAY=5"
echo "$(date -u +%FT%TZ) medic exit=0 model_exit=0 :: x" >>"$R"
bash "$WK" start team-d "$tmp/brief" >/dev/null 2>"$tmp/err"; rc=$?
check "cap: job runs and worker runs add up to the cap, and the worker is refused" "$rc $(cat "$tmp/err")" "1 refused: usage cap, 5 model runs today (cap 5)"
has "cap: the refusal is logged with why" "$(tail -n 1 "$R")" "worker-team-d held: usage cap, 5 model runs today (cap 5)"
check "cap: no worker was started" "$(test -e "$W/team-d.pid" && echo started || echo none)" "none"
echo "2000-01-01T00:00:00Z medic exit=0 :: x" >>"$R"
write_conf "$KIT_CONF" "MAX_WORKERS=2" "MAX_MODEL_RUNS_PER_DAY=6"
bash "$WK" start team-d "$tmp/brief" >/dev/null 2>&1; rc=$?
check "cap: an earlier day's runs don't count" "$rc" "0"

# --- WORKER_TIMEOUT: a worker past its limit is stopped by its PID, with one line for the Director.
echo 30 >"$tmp/fake/secs"
for f in "$W"/*.pid; do read -r p _ <"$f"; kill "$p" 2>/dev/null; done; sleep 1; rm -f "$W"/*.pid
write_conf "$KIT_CONF" "MAX_WORKERS=2" "WORKER_TIMEOUT=90m"
bash "$WK" start late "$tmp/brief" >/dev/null; read -r pl _ <"$W/late.pid"; pids+=("$pl")
bash "$WK" start fresh "$tmp/brief" >/dev/null; read -r pf _ <"$W/fresh.pid"; pids+=("$pf")
check "timeout: the PID file holds the start time as an epoch" "$(awk '{print ($3 ~ /^[0-9]+$/)}' "$W/late.pid")" "1"
read -r p s e <"$W/late.pid"; echo "$p $s $((e - 91 * 60))" >"$W/late.pid"
out=$(bash "$WK" count 2>"$tmp/err")
check "timeout: the late worker leaves the count" "$out" "workers: 1"
has "timeout: it says which worker it stopped" "$(cat "$tmp/err")" "stopped: late pid $pl, past 90m"
sleep 1
check "timeout: the late worker's process is stopped" "$(kill -0 "$pl" 2>/dev/null && echo alive || echo stopped)" "stopped"
check "timeout: a worker under the limit keeps running" "$(kill -0 "$pf" 2>/dev/null && echo alive || echo stopped)" "alive"
check "timeout: one line for the Director" "$(grep -c "Worker late (pid $pl) was stopped after 91 minutes, past the 90m limit" "$tmp/state/for-director.md")" "1"
has "timeout: the results log says why" "$(tail -n 1 "$R")" "worker-late stopped: past WORKER_TIMEOUT 90m"
echo "$pf 2026-12-19T00:00:00Z" >"$W/fresh.pid"
check "timeout: a PID file without a start epoch is left alone" "$(bash "$WK" count 2>/dev/null)" "workers: 1"
# --- --seat, --dir and stop (#602): a worker on the backup seat, in another folder, stopped with its children.
for f in "$W"/*.pid; do read -r p _ <"$f"; kill "$p" 2>/dev/null; done; sleep 1; rm -f "$W"/*.pid
write_conf "$KIT_CONF" "MAX_WORKERS=2"
mkdir -p "$tmp/wt" "$tmp/seat2"; echo 0 >"$tmp/fake/secs"
bash "$WK" start s-b "$tmp/brief" --seat backup >/dev/null 2>"$tmp/err"; rc=$?
check "seat: backup refused when kit.conf names none" "$rc $(cat "$tmp/err")" "1 refused: kit.conf names no backup seat (CLAUDE_CONFIG_DIR_BACKUP)"
write_conf "$KIT_CONF" "MAX_WORKERS=2" "CLAUDE_CONFIG_DIR_BACKUP=$tmp/seat2"
(cd "$tmp/wt" && echo "Relative." >rel.md && bash "$WK" start s-b rel.md routine --seat backup --dir "$tmp/wt" >/dev/null); sleep 2
out=$(bash "$WK" show s-b)
has "seat: the worker ran on the backup seat" "$out" "seat: $tmp/seat2"
has "dir: the worker ran in the folder given" "$out" "cwd: $tmp/wt"
has "dir: a relative brief still arrives" "$out" "brief: Relative."
has "seat: the results log names the seat" "$(grep " worker-s-b model-run " "$R")" "seat backup"
bash "$WK" start s-x "$tmp/brief" --seat other >/dev/null 2>&1; check "seat: an unknown seat is a usage error" "$?" "2"
bash "$WK" start s-x "$tmp/brief" --dir "$tmp/nowhere" >/dev/null 2>&1; check "dir: a missing folder is a usage error" "$?" "2"
: >"$tmp/empty"; bash "$WK" start s-x "$tmp/empty" >/dev/null 2>&1; check "start: an empty brief is refused" "$?" "1"
cp "$tmp/fake/claude" "$tmp/fake/claude.keep"
cat >"$tmp/fake/claude" <<'F'
#!/bin/bash
sleep 300 &
echo $! >"$(dirname "$0")/child"
wait
F
bash "$WK" start s-k "$tmp/brief" >/dev/null; read -r pk _ <"$W/s-k.pid"; pids+=("$pk"); sleep 1
kid=$(cat "$tmp/fake/child"); pids+=("$kid")
check "stop: says it stopped the worker" "$(bash "$WK" stop s-k)" "stopped: s-k"
sleep 1
check "stop: the worker ends" "$(kill -0 "$pk" 2>/dev/null && echo alive || echo dead)" "dead"
check "stop: what the worker started ends too" "$(kill -0 "$kid" 2>/dev/null && echo alive || echo dead)" "dead"
check "stop: the worker leaves the count" "$(bash "$WK" count 2>/dev/null)" "workers: 0"
has "stop: the results log says the lead stopped it" "$(tail -n 1 "$R")" "worker-s-k stopped by the lead, pid $pk"
check "stop: a worker not running says so" "$(bash "$WK" stop s-k)" "not running: s-k"
bash "$WK" stop 'bad name' >/dev/null 2>&1; check "stop: a bad name is a usage error" "$?" "2"
mv "$tmp/fake/claude.keep" "$tmp/fake/claude"
write_conf "$KIT_CONF" "WORKER_TIMEOUT=soon"
bash "$WK" count >/dev/null 2>"$tmp/err"; rc=$?
check "timeout: a WORKER_TIMEOUT that isn't minutes is a config error" "$rc $(cat "$tmp/err")" "2 kit: WORKER_TIMEOUT must be whole minutes, such as 90m"
finish
