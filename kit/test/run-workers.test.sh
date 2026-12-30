#!/bin/bash
# Tests the run-workers skill's wrapper over bin/workers.sh with a fake claude: a worker starts in
# its own worktree on a named seat, its log is readable, stop works, the cap holds.
# Run: bash test/run-workers.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
skill=$kit_src/../.claude/skills/run-workers
[[ -d $skill ]] || skill=$kit_src/../company-template/.claude/skills/run-workers
if [[ ! -d $skill && -f $kit_src/kit.conf ]]; then echo "skip: this company has no run-workers skill"; finish; exit; fi
RW=$skill/run-workers.sh
check "the skill and its script exist" "$([[ -f $skill/SKILL.md && -x $RW ]] && echo yes)" "yes"
mkdir -p "$tmp/fake" "$tmp/seat2" "$tmp/co"
cat >"$tmp/fake/claude" <<'F'
#!/bin/bash
echo "cwd: $(pwd -P)"; echo "seat: ${CLAUDE_CONFIG_DIR:-none}"; echo "tok: ${GH_TOKEN:-unset}"; echo "brief: $2"
sleep "$(cat "$(dirname "$0")/secs" 2>/dev/null || echo 30)"
echo "done: ok"
F
chmod +x "$tmp/fake/claude"; echo 30 >"$tmp/fake/secs"
export KIT_CONF=$tmp/kit.conf GH_TOKEN=secret
write_conf "$KIT_CONF" "MAX_WORKERS=2" "CLAUDE_CONFIG_DIR_BACKUP=$tmp/seat2"
cd "$tmp/co" && git init -q -b main . && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p kit/bin && cp -R "$kit_src/lib" kit/ && cp "$kit_src/bin/workers.sh" kit/bin/
export WORKERS_SH=$tmp/co/kit/bin/workers.sh
echo "Do the thing." >"$tmp/brief"
rw() { (cd "$tmp/co" && bash "$RW" "$@"); }
cleanup() { for n in a b c; do rw stop "$n" >/dev/null 2>&1; done; rm -rf "$tmp"; }
trap cleanup EXIT
export CLAUDE_BIN=$tmp/fake/claude

out=$(rw start a "$tmp/brief" --seat backup); has "start: says the worker started" "$out" "started: a pid "
has "start: names the worktree" "$out" "worktree: $tmp/co-worker-a"
sleep 1
check "start: its own worktree on branch worker/a" "$(git -C "$tmp/co-worker-a" branch --show-current)" "worker/a"
has "list: a is running" "$(rw list)" "a pid "
out=$(rw show a)
has "show: running" "$out" "running"
has "show: ran in its worktree" "$out" "cwd: $tmp/co-worker-a"
has "show: on the backup seat" "$out" "seat: $tmp/seat2"
has "show: no token passed down" "$out" "tok: unset"
has "show: the brief arrived" "$out" "brief: Do the thing."
rw start a "$tmp/brief" >/dev/null 2>&1; check "start: same name refused" "$?" "1"
rw start b "$tmp/brief" >/dev/null; sleep 1
rw start c "$tmp/brief" >/dev/null 2>"$tmp/err"; rc=$?
check "start: refused at the cap" "$rc $(cat "$tmp/err")" "1 refused: 2 workers running, the most is 2"
check "start: a refused worker leaves no worktree" "$([[ -e $tmp/co-worker-c ]] && echo yes || echo no)" "no"
check "start: a refused worker leaves no branch" "$(git -C "$tmp/co" branch --list worker/c | grep -c .)" "0"
rw stop a >/dev/null; sleep 1
check "stop: a leaves the list" "$(rw list | grep -c '^a ')" "0"
has "show: a is finished" "$(rw show a)" "finished"
rw remove b >/dev/null 2>&1; check "remove: a running worker is refused" "$?" "1"
rw stop b >/dev/null; sleep 1

# A worker that finishes: its answer is in the log.
echo 0 >"$tmp/fake/secs"
rw remove a >/dev/null; check "remove: the worktree is gone" "$([[ -e $tmp/co-worker-a ]] && echo yes || echo no)" "no"
check "remove: the branch stays" "$(git -C "$tmp/co" branch --list worker/a | grep -c .)" "1"
rw start a "$tmp/brief" >/dev/null; sleep 2
out=$(rw show a); has "show: finished" "$out" "finished"; has "show: the worker's answer" "$out" "done: ok"
echo wip >"$tmp/co-worker-a/wip.txt"
rw remove a >/dev/null 2>&1; check "remove: uncommitted work refused" "$?" "1"
rw remove a --force >/dev/null; check "remove --force: the worktree is gone" "$([[ -e $tmp/co-worker-a ]] && echo yes || echo no)" "no"
rw remove b >/dev/null
# A brief given as a relative path still arrives, and an unknown seat is refused.
(cd "$tmp/co" && echo "Relative brief." >rel.md && bash "$RW" start a rel.md >/dev/null); sleep 2
has "start: a relative brief arrives" "$(rw show a)" "brief: Relative brief."
rw remove a --force >/dev/null
rw start a "$tmp/brief" --seat nope >/dev/null 2>&1; check "start: unknown seat refused" "$?" "2"
check "start: an unknown seat leaves no worktree" "$([[ -e $tmp/co-worker-a ]] && echo yes || echo no)" "no"
finish
