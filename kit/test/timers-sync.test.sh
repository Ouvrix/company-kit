#!/bin/bash
# Tests for bin/timers-sync.sh (S11.4): timers follow main. A bare repo is the origin, a clone is the
# company repo, and a fake install-timers.sh records its calls. Run: bash test/timers-sync.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export KIT_CONF=$tmp/kit.conf GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
ST=$tmp/state; TS=$kit_src/bin/timers-sync.sh
git init -q --bare -b main "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/co" 2>/dev/null; export KIT_TOP=$tmp/co
job_at "$tmp/co" medic medic "schedule: \"*/5 * * * *\""
git -C "$tmp/co" add -A; git -C "$tmp/co" commit -qm one; git -C "$tmp/co" push -q origin HEAD:main 2>/dev/null
git -C "$tmp/co" branch -q --set-upstream-to=origin/main main 2>/dev/null
mkdir -p "$tmp/fake"; printf '#!/bin/bash\necho "$@" >>"%s/installs"\n' "$tmp" >"$tmp/fake/install"; chmod +x "$tmp/fake/install"
export INSTALL_TIMERS=$tmp/fake/install FETCH_EVERY=0
write_conf "$KIT_CONF" "BRANCH=main"; sed -i.bak "s#^REPO_DIR=.*#REPO_DIR=$tmp/co#" "$KIT_CONF"
push_change() { # <file-under-repo> <text> [new]: a second clone pushes a commit to origin; new replaces the file
  rm -rf "$tmp/other"; git clone -q "$tmp/origin.git" "$tmp/other" 2>/dev/null
  [[ ${3:-} == new ]] && rm -f "$tmp/other/$1"
  mkdir -p "$(dirname "$tmp/other/$1")"; echo "$2" >>"$tmp/other/$1"
  git -C "$tmp/other" add -A; git -C "$tmp/other" commit -qm change; git -C "$tmp/other" push -q origin HEAD:main 2>/dev/null
}
installs() { cat "$tmp/installs" 2>/dev/null | wc -l | tr -d ' '; }

out=$(bash "$TS" 2>&1); check "not installed: exit 0, silent, no state" "$?|$out|$([[ -e $ST/jobs/applied-commit ]] && echo mark)" "0||"
mkdir -p "$ST"; : >"$ST/installed"
out=$(bash "$TS" 2>&1); check "first run: silent, exit 0" "$?|$out" "0|"
check "first run: HEAD is the baseline" "$(cat "$ST/jobs/applied-commit")" "$(git -C "$tmp/co" rev-parse HEAD)"
check "first run: applies nothing" "$(installs)" "0"

push_change README.md "not a job"
bash "$TS"; check "a non-job change: no install" "$(installs)" "0"
check "  but the clone follows and the mark moves" "$(cat "$ST/jobs/applied-commit")" "$(git -C "$tmp/origin.git" rev-parse main)"

push_change 01-agents/medic/jobs/medic/CONTEXT.md "a new line"
out=$(bash "$TS" 2>&1); check "a job file change: exit 0, silent" "$?|$out" "0|"
check "  install-timers --apply ran once" "$(cat "$tmp/installs")" "--apply"
check "  the clone is at origin/main" "$(git -C "$tmp/co" rev-parse HEAD)" "$(git -C "$tmp/origin.git" rev-parse main)"
check "  the mark moved" "$(cat "$ST/jobs/applied-commit")" "$(git -C "$tmp/co" rev-parse HEAD)"
has "  the log says applied" "$(tail -n 1 "$ST/logs/timers-sync.log")" "applied:"
grep -q "new line" "$tmp/co/01-agents/medic/jobs/medic/CONTEXT.md"; check "  the working tree has the new job file" "$?" "0"

bash "$TS"; check "nothing new: no second install" "$(installs)" "1"

# A dirty clone that cannot fast-forward: logged, exit 1, nothing applied, the mark stays.
echo local >>"$tmp/co/01-agents/medic/jobs/medic/CONTEXT.md"
push_change 01-agents/medic/jobs/medic/CONTEXT.md "conflicting line"
mark=$(cat "$ST/jobs/applied-commit")
bash "$TS"; rc=$?
check "blocked fast-forward: exit 1" "$rc" "1"
check "  nothing applied, mark unchanged" "$(installs)|$(cat "$ST/jobs/applied-commit")" "1|$mark"
has "  the log line is a fail" "$(tail -n 1 "$ST/logs/timers-sync.log")" " fail: "
git -C "$tmp/co" checkout -q -- .
bash "$TS"; check "after the clone is clean the change applies" "$(installs)" "2"

# The fetch is rate-limited.
export FETCH_EVERY=900; push_change 01-agents/medic/jobs/medic/CONTEXT.md "later"
bash "$TS"; bash "$TS"; check "within the fetch interval: nothing new is seen" "$(installs)" "2"
rm -f "$ST/jobs/last-fetch"; bash "$TS"; check "after the interval: applied" "$(installs)" "3"

# A clone on another branch is not touched: fail line, exit 1, that branch stays where it was.
git -C "$tmp/co" checkout -q -b side; side=$(git -C "$tmp/co" rev-parse HEAD)
push_change 01-agents/medic/jobs/medic/CONTEXT.md "while on side"; rm -f "$ST/jobs/last-fetch"
bash "$TS"; rc=$?
check "clone on another branch: exit 1, side branch not moved, nothing applied" "$rc|$(git -C "$tmp/co" rev-parse HEAD)|$(installs)" "1|$side|3"
has "  the log says which branch" "$(tail -n 1 "$ST/logs/timers-sync.log")" "not main"
git -C "$tmp/co" checkout -q main; bash "$TS"; check "  back on main it applies" "$(installs)" "4"

# The applied commit is gone (force-push): the diff error is a fail, the mark does not move.
echo deadbeefdeadbeefdeadbeefdeadbeefdeadbeef >"$ST/jobs/applied-commit"; push_change README.md "x"; rm -f "$ST/jobs/last-fetch"
bash "$TS"; rc=$?
check "missing applied commit: exit 1, mark kept, nothing applied" "$rc|$(cat "$ST/jobs/applied-commit" | cut -c1-8)|$(installs)" "1|deadbeef|4"
has "  the log line is a fail" "$(tail -n 1 "$ST/logs/timers-sync.log")" " fail: git diff"

# doctor.sh shows a failed sync (the log's last line).
out=$(KIT_TMUX=true bash "$kit_src/doctor.sh" --fails 2>&1)
has "doctor.sh: FAIL names the timers-sync failure" "$out" "timers-sync: fail: git diff"
# A later good run with no job change writes an ok line, and the doctor's FAIL clears.
git -C "$tmp/co" rev-parse HEAD >"$ST/jobs/applied-commit"; rm -f "$ST/jobs/last-fetch"
bash "$TS"; rc=$?
check "recovery with no job change: exit 0, nothing applied" "$rc|$(installs)" "0|4"
has "  the log says ok" "$(tail -n 1 "$ST/logs/timers-sync.log")" " ok: in sync at "
out=$(KIT_TMUX=true bash "$kit_src/doctor.sh" --fails 2>&1)
check "  doctor.sh: the FAIL is gone" "$(grep -c 'timers-sync' <<<"$out")" "0"
n=$(wc -l <"$ST/logs/timers-sync.log"); bash "$TS"
check "  a quiet run after that adds no line" "$(wc -l <"$ST/logs/timers-sync.log")" "$n"

# A failed fetch (origin unreachable), then the origin is back with nothing new: ok line, FAIL clears.
mv "$tmp/origin.git" "$tmp/origin.away"; rm -f "$ST/jobs/last-fetch"
bash "$TS"; rc=$?
check "fetch fails: exit 1" "$rc" "1"
has "  the log line is a fail" "$(tail -n 1 "$ST/logs/timers-sync.log")" " fail: git fetch"
has "  doctor.sh shows it" "$(KIT_TMUX=true bash "$kit_src/doctor.sh" --fails 2>&1)" "timers-sync: fail: git fetch"
mv "$tmp/origin.away" "$tmp/origin.git"
bash "$TS"; rc=$?
check "origin back, nothing new: exit 0, ok line" "$rc|$(tail -n 1 "$ST/logs/timers-sync.log" | grep -c ' ok: ')" "0|1"
check "  doctor.sh: the FAIL is gone" "$(KIT_TMUX=true bash "$kit_src/doctor.sh" --fails 2>&1 | grep -c 'timers-sync')" "0"

# A failed fetch, then a non-job change lands: the clone follows and the FAIL clears.
mv "$tmp/origin.git" "$tmp/origin.away"; rm -f "$ST/jobs/last-fetch"; bash "$TS"
mv "$tmp/origin.away" "$tmp/origin.git"; push_change README.md "after the blip"
bash "$TS"; rc=$?
check "fetch fail then a non-job change: exit 0, clone at origin, ok line" \
  "$rc|$(git -C "$tmp/co" rev-parse HEAD)|$(tail -n 1 "$ST/logs/timers-sync.log" | grep -c ' ok: ')" \
  "0|$(git -C "$tmp/origin.git" rev-parse main)|1"

# Unsaved changes to a file the update brings, with no job change: a fail line, not silence.
echo local >>"$tmp/co/README.md"; push_change README.md "upstream"; rm -f "$ST/jobs/last-fetch"; mark=$(cat "$ST/jobs/applied-commit")
bash "$TS"; rc=$?
check "dirty clone, non-job change: exit 1, mark kept" "$rc|$(cat "$ST/jobs/applied-commit")" "1|$mark"
has "  the log line is a fail" "$(tail -n 1 "$ST/logs/timers-sync.log")" " fail: can't fast-forward"
git -C "$tmp/co" checkout -q -- .; rm -f "$ST/jobs/last-fetch"; bash "$TS"
check "  clean again: it follows, ok line" "$(tail -n 1 "$ST/logs/timers-sync.log" | grep -c ' ok: ')" "1"

# Unsaved changes to another file do not stop a fast-forward; they stay.
echo mine >>"$tmp/co/notes.txt"; push_change 01-agents/medic/jobs/medic/CONTEXT.md "with local notes"; rm -f "$ST/jobs/last-fetch"
bash "$TS"; rc=$?
check "unsaved change elsewhere: exit 0, applied, local file kept" "$rc|$(installs)|$(cat "$tmp/co/notes.txt")" "0|5|mine"
# The medic job runs it from its own detached worktree under <state>/wt: the shared clone's copy runs.
mkdir -p "$tmp/co/kit"; cp -R "$kit_src/bin" "$kit_src/lib" "$tmp/co/kit/"
git -C "$tmp/co" add kit; git -C "$tmp/co" commit -qm kit; git -C "$tmp/co" push -q origin HEAD:main 2>/dev/null
git -C "$tmp/co" worktree add -q --detach "$ST/wt/medic" HEAD
push_change 01-agents/medic/jobs/medic/CONTEXT.md "seen from a job worktree"; rm -f "$ST/jobs/last-fetch"
(unset KIT_TOP; bash "$ST/wt/medic/kit/bin/timers-sync.sh"); rc=$?
check "from a job worktree: exit 0, the shared clone follows, applied" \
  "$rc|$(git -C "$tmp/co" rev-parse HEAD)|$(installs)" "0|$(git -C "$tmp/origin.git" rev-parse main)|6"

# A pause merged on main removes the job's timer at the next sync, and a resume puts it back (#924). The
# real installer runs here, writing into a folder and loading nothing.
printf '#!/bin/bash\nexec bash "%s/bin/install-timers.sh" "$@" --platform linux --out "%s"\n' "$kit_src" "$tmp/units" >"$tmp/fake/real"
export INSTALL_TIMERS=$tmp/fake/real; mkdir "$tmp/units"
set_job() { # <true|false>: the nightly job lands on main with it, then the sync runs
  push_change 01-agents/ops/jobs/nightly/CONTEXT.md "$(printf -- '---\nkey: nightly\nobjective: o\nproof: p\nschedule: "0 2 * * *"\nenabled: %s\n---' "$1")" new
  rm -f "$ST/jobs/last-fetch"; bash "$TS"
}
nightly() { find "$tmp/units" -name 'acme-job-nightly.*' | grep -c .; }
set_job true; check "sync: an enabled job gets its timer" "$?|$(nightly)" "0|2"
set_job false; check "sync: a merged pause removes it" "$?|$(nightly)" "0|0"
set_job true; check "sync: a merged resume installs it again" "$?|$(nightly)" "0|2"
finish
