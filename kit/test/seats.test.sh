#!/bin/bash
# Tests for bin/seats.sh with fake claude processes. Run: bash test/seats.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export KIT_CONF=$tmp/kit.conf KIT_TOP=$tmp/top
mkdir -p "$tmp/repo" "$tmp/fake" "$tmp/seatA" "$tmp/seatB" "$tmp/launch"
write_conf "$KIT_CONF" "CLAUDE_CONFIG_DIR=$tmp/seatA" "CLAUDE_CONFIG_DIR_BACKUP=$tmp/seatB"
job_at "$tmp/top" lead seat-job "schedule: \"0 7 * * *\"" "class: routine"
job_at "$tmp/top" lead plain-job
SE=$kit_src/bin/seats.sh; ST=$tmp/state
pids=()
cleanup() { for p in ${pids[@]+"${pids[@]}"}; do kill "$p" 2>/dev/null; done; rm -rf "$tmp"; }
trap cleanup EXIT
# fake <seat dir> <name>: a process that ps shows as `claude -p <name>`, on that seat; its PID is $fp.
# macOS hides the environment of a system program such as sleep, so the seat is also written to
# KIT_SEAT_DIR/<pid>, which the script reads instead of `ps eww`; the real read is checked by hand.
mkdir -p "$tmp/seatof"; export KIT_SEAT_DIR=$tmp/seatof
fake() { env CLAUDE_CONFIG_DIR="$1" bash -c "exec -a 'claude -p $2' sleep 600" & fp=$!; pids+=("$fp"); echo "$1" >"$tmp/seatof/$fp"; }
export KIT_IDLE_SECS=2
fake "$tmp/seatA" stray;  stray=$fp
fake "$tmp/seatB" jobrun; jobrun=$fp
fake "$tmp/seatA" worker; worker=$fp
fake "$tmp/seatA" lead;   lead=$fp
mkdir -p "$ST/jobs/locks/seat-job" "$ST/workers" "$tmp/fake"
echo "$jobrun" >"$ST/jobs/locks/seat-job/claude.pid"
echo "$worker 2026-12-20T00:00:00Z 1" >"$ST/workers/team-a.pid"
# shellcheck disable=SC2016 # the fake tmux expands its own $1
printf '#!/bin/bash\n[[ $1 == list-panes ]] && echo %s\n' "$lead" >"$tmp/fake/tmux"; chmod +x "$tmp/fake/tmux"
export KIT_TMUX=$tmp/fake/tmux
export KIT_CLAUDE_PIDS="$stray $jobrun $worker $lead"
sleep 3

out=$(bash "$SE" list)
has "list: the stray, with its seat and no owner" "$out" "process $stray seat=primary"
has "list: the stray has no owner" "$(grep "process $stray " <<<"$out")" "owner=none"
has "list: a job's process is its job's, on the backup seat" "$(grep "process $jobrun " <<<"$out")" "seat=backup age=0h idle=0h owner=job:seat-job"
has "list: a worker's process" "$(grep "process $worker " <<<"$out")" "owner=worker:team-a"
has "list: the lead's session" "$(grep "process $lead " <<<"$out")" "owner=lead"
has "list: a scheduled job with its seat" "$out" 'job seat-job schedule="0 7 * * *" seat=primary on'
hasnt "list: a job with no schedule is not listed" "$out" "plain-job"

# --- A timer outside the kit that starts claude is listed.
printf '#!/bin/bash\necho "0 9 * * * %s -p hello"\n' "$tmp/fake/claude" >"$tmp/fake/crontab"; chmod +x "$tmp/fake/crontab"
echo "<string>$tmp/fake/claude</string>" >"$tmp/launch/com.other.plist"; echo "<string>$tmp/fake/claude</string>" >"$tmp/launch/acme.job.x.plist"
out=$(KIT_CRONTAB=$tmp/fake/crontab KIT_LAUNCH_DIR=$tmp/launch bash "$SE" list)
has "list: a cron line that starts claude" "$out" "cron: 0 9 * * *"
has "list: another launchd agent" "$out" "launchd: $tmp/launch/com.other.plist"
hasnt "list: the client's own agent is not 'outside'" "$out" "acme.job.x.plist"

# --- reap stops only the unowned idle one.
out=$(bash "$SE" reap)
has "reap: says it stopped the stray" "$out" "stopped: pid $stray seat=primary"
has "reap: count" "$out" "stopped: 1"
sleep 1
check "reap: the stray is gone" "$(kill -0 "$stray" 2>/dev/null && echo alive || echo gone)" "gone"
for p in $jobrun $worker $lead; do check "reap: owned process $p still runs" "$(kill -0 "$p" 2>/dev/null && echo alive)" "alive"; done
has "reap: for-director.md has a dated line" "$(cat "$ST/for-director.md")" "stopped idle Claude session pid $stray on the primary seat"
has "reap: seats.log has the line" "$(cat "$ST/logs/seats.log")" "stopped pid $stray"
has "reap: a 24 h limit stops nothing young (the seam is off)" "$(KIT_IDLE_SECS='' bash "$SE" reap --hours 24)" "stopped: 0"

# --- A session's recent transcript makes it not idle, however old the process is.
fake "$tmp/seatA" busy; busy=$fp; export KIT_CLAUDE_PIDS="$KIT_CLAUDE_PIDS $busy"; sleep 3
d=$tmp/seatA/projects/$(lsof -a -p "$busy" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -n 1 | sed 's|[^A-Za-z0-9]|-|g')
mkdir -p "$d"; : >"$d/s.jsonl"
KIT_IDLE_SECS=100 bash "$SE" reap >/dev/null
check "reap: a session with a fresh transcript is kept" "$(kill -0 "$busy" 2>/dev/null && echo alive)" "alive"

# --- A working folder with _, a space or accents still finds its transcript (Claude turns every
# non-alphanumeric into -), with or without a locale. The folder names are written out, and the
# processes are older than the limit, so only the transcript keeps them.
top=$(cd "$tmp" && pwd -P | tr -c 'A-Za-z0-9\n' '-')
in_folder() { # <folder> <transcript folder>: a session working there; its PID is $fp
  mkdir -p "$tmp/$1" "$tmp/seatA/projects/$top-$2"
  (cd "$tmp/$1" && exec env CLAUDE_CONFIG_DIR="$tmp/seatA" bash -c "exec -a 'claude -p folder' sleep 600") & fp=$!
  pids+=("$fp"); echo "$tmp/seatA" >"$tmp/seatof/$fp"
}
in_folder "my_work dir.x" "my-work-dir-x"; under=$fp
in_folder "Café Été" "Caf---t-"; accent=$fp
in_folder "no transcript" "elsewhere"; none=$fp
sleep 31 # older than the 30-second limit below, which leaves a slow machine time to look
for loc in C en_US.UTF-8; do
  : >"$tmp/seatA/projects/$top-my-work-dir-x/s.jsonl"; : >"$tmp/seatA/projects/$top-Caf---t-/s.jsonl"
  LC_ALL=$loc KIT_CLAUDE_PIDS="$under $accent $none" KIT_IDLE_SECS=30 bash "$SE" reap >/dev/null
  check "reap ($loc): a busy session whose folder has _ and a space is kept" "$(kill -0 "$under" 2>/dev/null && echo alive)" "alive"
  check "reap ($loc): a busy session whose folder has accents is kept" "$(kill -0 "$accent" 2>/dev/null && echo alive)" "alive"
done
check "reap: the same session with no transcript is stopped" "$(kill -0 "$none" 2>/dev/null && echo alive)" ""

# --- Another kit's seat is listed but never stopped.
fake "$tmp/seatZ" foreign; foreign=$fp; export KIT_CLAUDE_PIDS="$KIT_CLAUDE_PIDS $foreign"; sleep 3
has "list: a process on another kit's seat shows as other:" "$(bash "$SE" list)" "process $foreign seat=other:$tmp/seatZ"
KIT_IDLE_SECS=2 bash "$SE" reap >/dev/null
check "reap: a process on another kit's seat is not stopped" "$(kill -0 "$foreign" 2>/dev/null && echo alive)" "alive"

# --- A process whose environment can't be read (no seat file in the seam) is unknown: listed, never stopped.
fake "$tmp/seatA" hidden; hidden=$fp; rm -f "$tmp/seatof/$hidden"; export KIT_CLAUDE_PIDS="$KIT_CLAUDE_PIDS $hidden"; sleep 3
has "list: an unreadable environment shows as seat=unknown" "$(bash "$SE" list)" "process $hidden seat=unknown"
KIT_IDLE_SECS=2 bash "$SE" reap >/dev/null
check "reap: a process on an unknown seat is not stopped" "$(kill -0 "$hidden" 2>/dev/null && echo alive)" "alive"

# --- check: reaps, lists, exits 1.
bash "$SE" check >"$tmp/out"; rc=$?
check "check: exit 1 so the model run starts" "$rc" "1"
has "check: shows the list" "$(cat "$tmp/out")" "claude processes:"

# --- move, room, balance.
check "move: to backup" "$(bash "$SE" move seat-job backup)" "moved: seat-job to backup"
check "move: the seat is remembered" "$(head -n 1 "$ST/jobs/seat-seat-job")" "backup"
check "move: again is unchanged" "$(bash "$SE" move seat-job backup)" "unchanged: seat-job stays on backup"
bash "$SE" move nosuch backup >/dev/null 2>&1; check "move: an unknown job is refused" "$?" "1"
bash "$SE" move seat-job third >/dev/null 2>&1; check "move: an unknown seat is refused" "$?" "2"
bash "$SE" room primary 150 >/dev/null 2>&1; check "room: over 100 is refused" "$?" "2"
rm "$ST/jobs/seat-seat-job"
has "balance: asks for both rooms first" "$(bash "$SE" balance)" "record both rooms first"
bash "$SE" room primary 10 >/dev/null; bash "$SE" room backup 70 >/dev/null
out=$(bash "$SE" balance)
has "balance: moves the job to the seat with room" "$out" "moved: seat-job to backup"
has "balance: reports the rooms" "$out" "primary 10%, backup 70%"
bash "$SE" room primary 60 >/dev/null
has "balance: within 20 points moves nothing" "$(bash "$SE" balance)" "within 20 points; nothing moved"
bash "$SE" room primary 90 >/dev/null
has "balance: moves back when the primary has room" "$(bash "$SE" balance)" "moved: seat-job to primary"
# one seat only
write_conf "$KIT_CONF" "CLAUDE_CONFIG_DIR=$tmp/seatA"
has "balance: one seat, nothing to move" "$(bash "$SE" balance)" "one seat only"
bash "$SE" move seat-job backup >/dev/null 2>&1; check "move: backup refused with one seat" "$?" "1"

# --- run-job reads the seat: --dry names no seat, but job_seat/seat_dir do.
write_conf "$KIT_CONF" "CLAUDE_CONFIG_DIR=$tmp/seatA" "CLAUDE_CONFIG_DIR_BACKUP=$tmp/seatB"
# shellcheck source=../lib/common.sh
. "$kit_src/lib/common.sh"; conf_load
echo backup >"$ST/jobs/seat-seat-job"
check "run-job: a moved job gets the backup folder" "$(seat_dir "$(job_seat seat-job)")" "$tmp/seatB"
check "run-job: a job with no file gets the primary" "$(seat_dir "$(job_seat plain-job)")" "$tmp/seatA"
# shellcheck disable=SC2016 # the literal text run-job.sh holds
grep -q 'seat_dir "$(job_seat "$key")"' "$kit_src/bin/run-job.sh"; check "run-job.sh uses the seat" "$?" "0"
finish
