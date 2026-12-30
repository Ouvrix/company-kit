#!/bin/bash
# Tests for lib/run-tmp.sh: a normal end, a failure, a killed run and a live run (#877).
# Run: bash test/run-tmp.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
# A job or review runner exports these for its own run: the runs under test start without them (#890).
unset RUN_TMP RUN_TMP_OUTER RUN_TMP_OUTER_CLAUDE
root=$tmp/state/tmp; outer=$tmp/outer; mkdir -p "$outer"
# one <commands>: a runner that takes a folder, runs the commands and ends by its EXIT trap.
cat >"$tmp/one" <<R
#!/bin/bash
set -euo pipefail
. "$kit_src/lib/run-tmp.sh"
trap 'run_tmp_end || true' EXIT
run_tmp_start "$root" job
eval "\$1"
R
one() { TMPDIR=$outer bash "$tmp/one" "$1"; }
left() { find "$root" -mindepth 1 -maxdepth 1 ! -name bin | grep -c .; }

# --- Where a run's temp files go: every form with no template, from a child shell too.
# shellcheck disable=SC2016 # these are for the runner's shell
out=$(one 'echo "$TMPDIR"; mktemp -d; mktemp; mktemp -d -t foo; mktemp -dt bar; bash -c "mktemp -qd"; ls -A "$TMPDIR" | grep -c .')
own=$(head -n 1 <<<"$out")
has "TMPDIR is the run's own folder" "$own" "$root/job."
check "mktemp, -d, -t and -dt all land in it" "$(sed -n '2,6p' <<<"$out" | grep -c "^$own/")" "5"
check "  and it holds all five" "$(tail -n 1 <<<"$out")" "5"
check "-t keeps its prefix" "$(sed -n 4p <<<"$out" | grep -c '/foo\.')" "1"
# shellcheck disable=SC2016
check "claude's session folders go there too" "$(one 'echo "$(bash -c "echo \$CLAUDE_CODE_TMPDIR") $TMPDIR"' | awk '$1 == $2 {print "same"}')" "same"
check "a template is used as given" "$(one "mktemp -d '$outer/mine.XXXX'" | grep -c "^$outer/mine\.")" "1"
rm -rf "$outer"/mine.*

# --- The four ends.
check "a normal end leaves nothing" "$(left)" "0"
one 'mktemp -d >/dev/null; exit 3'; rc=$?
check "a failure keeps its exit code and leaves nothing" "$rc $(left)" "3 0"
# shellcheck disable=SC2016
one 'mkdir -p "$TMPDIR/ro/x"; chmod 500 "$TMPDIR/ro"'
check "a read-only folder is removed too" "$(left)" "0"
# shellcheck disable=SC2016
one 'kill -9 $$' 2>/dev/null
check "a killed run leaves its folder" "$(left)" "1"
one 'sleep 60 & run_tmp_own $!; echo $! >"'"$tmp"'/child"; kill -9 $$' 2>/dev/null
check "the next run removes it, and a run killed with its claude alive leaves one" "$(left)" "1"
one true
check "a folder in use by a live claude is kept" "$(left)" "1"
kill "$(cat "$tmp/child")"; sleep 0.5; one true
check "and removed once that claude ended" "$(left)" "0"
# A stopped runner (TERM) runs its trap: the folder stays while the claude it started is alive.
one 'sleep 60 & run_tmp_own $!; echo $! >"'"$tmp"'/child"; exit 0' >/dev/null
check "a run that ends before its claude leaves the folder to the next run" "$(left)" "1"
kill "$(cat "$tmp/child")"; sleep 0.5
one 'touch "'"$tmp"'/up"; sleep 3' & live=$!
for _ in $(seq 1 50); do [[ -e $tmp/up ]] && break; sleep 0.1; done
one true
check "a live run's folder is kept by another run" "$(left)" "1"
wait "$live"
check "and is gone when that run ends" "$(left)" "0"

# --- The 1Password CLI's background process would remake a removed folder: it is stopped first.
# A sleep under the process's name stands in for it.
# shellcheck disable=SC2016
daemon='d=$TMPDIR/com.agilebits.op.501; mkdir "$d"; (exec -a "$NAME" sleep 60) >/dev/null 2>&1 & echo $! >"$d/op-daemon.pid"; echo $!; sleep 1'
pid=$(NAME="op daemon" one "$daemon")
kill -0 "$pid" 2>/dev/null; check "a run's op daemon is stopped, and its folder goes" "$? $(left)" "1 0"
pid=$(NAME="other" one "$daemon")
kill -0 "$pid" 2>/dev/null; check "a reused PID that is another process is left running" "$? $(left)" "0 0"
kill "$pid"

# --- Only folders the runner made.
mkdir -p "$root/tmp.AbCdEf1234" "$root/notes" "$root/job.x.abcdef" "$tmp/elsewhere/job.99999999.abcdef" "$root/job.99999999.abcdef"
ln -s "$tmp/elsewhere" "$root/job.99999999.linked"; touch "$root/job.99999999.afile1"
one true
# shellcheck disable=SC2010 # the names are this test's own
check "other names, a link and a file stay; the dead run's folder goes" "$(ls "$root" | grep -vx bin | tr '\n' ' ')" \
  "job.99999999.afile1 job.99999999.linked job.x.abcdef notes tmp.AbCdEf1234 "
check "and nothing outside the root is touched" "$(ls "$tmp/elsewhere")" "job.99999999.abcdef"

# --- A process that outlives the run goes back to the TMPDIR from before it.
# shellcheck disable=SC2016
check "run_tmp_leave: the outer TMPDIR is back" "$(one 'run_tmp_start "'"$root"'" nested; run_tmp_leave; echo "$TMPDIR"')" "$outer"
# shellcheck disable=SC2016
# shellcheck disable=SC2016
check "  and claude's folder setting is unset again" "$(unset CLAUDE_CODE_TMPDIR; one 'run_tmp_start "'"$root"'" nested; run_tmp_leave; echo "${CLAUDE_CODE_TMPDIR-unset}"')" "unset"
# shellcheck disable=SC2016
check "  or back to what it was before the run" "$(export CLAUDE_CODE_TMPDIR=$outer/cc; one 'run_tmp_start "'"$root"'" nested; run_tmp_leave; echo "$CLAUDE_CODE_TMPDIR"')" "$outer/cc"
# shellcheck disable=SC2016
check "with TMPDIR's folder gone, mktemp still works" "$(one 'd=$(TMPDIR=/no/such/folder mktemp -d) && rmdir "$d" && echo ok')" "ok"

finish
