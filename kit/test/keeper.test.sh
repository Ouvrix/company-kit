#!/bin/bash
# Tests for bin/keeper.sh, install.sh and doctor.sh with a fake tmux. No real tmux session is made.
# Run: bash test/keeper.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export KIT_CONF=$tmp/kit.conf
mkdir -p "$tmp/repo" "$tmp/fake" "$tmp/t"
write_conf "$KIT_CONF"
K=$kit_src/bin/keeper.sh; S=$tmp/state

# Fake tmux: the session exists when $T/session does; $T/windows holds list-windows' answer.
cat >"$tmp/fake/tmux" <<'F'
#!/bin/bash
case $1 in
has-session) [[ -e $T/session ]] ;;
list-windows) [[ -e $T/session ]] && cat "$T/windows" 2>/dev/null ;;
new-session) printf '%s\n' "$*" >>"$T/calls"; : >"$T/session"; echo "0 0" >"$T/windows" ;;
new-window | respawn-pane) printf '%s\n' "$*" >>"$T/calls"; echo "0 0" >"$T/windows" ;;
capture-pane) cat "$T/screen" 2>/dev/null ;;
send-keys) printf '%s\n' "$*" >>"$T/sent"; rm -f "$T/screen" ;;
*) echo "fake tmux: unexpected $*" >&2; exit 1 ;;
esac
F
chmod +x "$tmp/fake/tmux"
export KIT_TMUX=$tmp/fake/tmux T=$tmp/t
calls() { if [[ -f $T/calls ]]; then grep -c . "$T/calls"; else echo 0; fi; }

# --- No session: one is started, with the lead's settings.
out=$(bash "$K" --status); rc=$?
check "status with no session: down, exit 1" "$out $rc" "down: no live window 0 in tmux session acme-lead 1"
bash "$K" --tick >/dev/null; rc=$?
check "no session: tick starts one" "$rc $(calls)" "0 1"
c=$(cat "$T/calls")
has "start: a new session named for the client" "$c" "new-session -d -s acme-lead -n lead"
has "start: in the lead's folder" "$c" "-c $tmp/repo "
has "start: the configured claude" "$c" "'$tmp/fake/claude' --model 'opus' --permission-mode 'acceptEdits'"
has "start: the first message names the lead" "$c" "You are Alex, the lead AI coworker at acme."
has "start: the lead reads and writes the run-state folder by rule (#500)" "$c" "'mcp__orders' 'Read(/$S/**)' 'Edit(/$S/**)'"
hasnt "start: no --add-dir, whose question stops every unattended restart (#500)" "$c" "--add-dir"
has "start: the lead gets the tool allowlist (#462 fix 15)" "$c" "--allowedTools 'Bash' 'Read' 'mcp__orders'"
hasnt "start: no deny list when DENIED_TOOLS is empty" "$c" "--disallowedTools"
has "start: an unattended lead never stops to ask (#462 fix 2)" "$c" "never stop to ask a question. Write it to $S/for-director.md"
has "start: the lead accepts only what it or a job requested (#462 fix 5)" "$c" "the person who requested an item accepts it"
has "start: logged" "$(tail -n 1 "$S/logs/keeper.log")" "started one in tmux session acme-lead, window 0"

# --- A live window 0: nothing more is started.
bash "$K" --tick >/dev/null; bash "$K" --tick >/dev/null
check "live session: no second start" "$(calls)" "1"
check "status: running" "$(bash "$K" --status)" "running: tmux session acme-lead, window 0"

# --- A prompt on the lead's screen is declined and noted; the lead keeps its window (#462 fix 15).
printf ' Bash command\n   curl https://example.com\n Do you want to proceed?\n > 1. Yes\n   2. No\n' >"$T/screen"
bash "$K" --tick >/dev/null
check "prompt: Escape sent to window 0" "$(cat "$T/sent" 2>/dev/null)" "send-keys -t =acme-lead:0 Escape"
has "prompt: one line for the Director, naming the tool" "$(cat "$S/for-director.md")" "declined a prompt in the lead session: Bash command"
check "prompt: no restart" "$(calls)" "1"
bash "$K" --tick >/dev/null
check "prompt gone: nothing more sent or written" "$(grep -c . "$T/sent") $(grep -c . "$S/for-director.md")" "1 1"
printf ' Do you trust the files in this folder?\n > 1. Yes, proceed\n   2. No, exit\n Enter to confirm, Esc to exit\n' >"$T/screen"
bash "$K" --tick >/dev/null; bash "$K" --tick >/dev/null
check "trust prompt: no Escape sent, no restart" "$(grep -c . "$T/sent") $(calls)" "1 1"
has "trust prompt: noted for the Director" "$(tail -n 1 "$S/for-director.md")" "left it: open the session and accept it once"
check "trust prompt: noted once over two ticks" "$(grep -c . "$S/for-director.md")" "2"
rm -f "$T/screen"; bash "$K" --tick >/dev/null
# The trust prompt as current Claude Code words it (#467 fix 21): left on screen, noted once.
printf ' Is this a project you created or one you trust?\n > 1. Yes, I trust this folder\n   2. No, exit\n' >"$T/screen"
bash "$K" --tick >/dev/null; bash "$K" --tick >/dev/null
check "new trust prompt: no Escape sent, no restart" "$(grep -c . "$T/sent") $(calls)" "1 1"
check "new trust prompt: noted once over two ticks" "$(grep -c . "$S/for-director.md")" "3"
rm -f "$T/screen"; bash "$K" --tick >/dev/null
# Claude Code 2.1's trust prompt, as it showed on a real start (#500): unnumbered, "No, exit" first.
printf ' Accessing workspace:\n Quick safety check: Is this a project you created or one you trust?\n \xe2\x9d\xaf No, exit\n   Yes, I trust this folder\n enter to confirm \xc2\xb7 esc to cancel\n' >"$T/screen"
bash "$K" --tick >/dev/null; bash "$K" --tick >/dev/null
check "2.1 trust prompt: no key sent, no restart" "$(grep -c . "$T/sent") $(calls)" "1 1"
check "2.1 trust prompt: noted once over two ticks" "$(grep -c . "$S/for-director.md")" "4"
rm -f "$T/screen"; bash "$K" --tick >/dev/null
# An "Adding a new directory" prompt (an --add-dir in LEAD_EXTRA_ARGS): Escape exits, so it is left.
printf ' Adding a new directory:\n /x/other\n \xe2\x9d\xaf No, start without it\n   Yes, add it\n enter to confirm \xc2\xb7 esc to exit\n' >"$T/screen"
bash "$K" --tick >/dev/null
check "add-dir prompt: no key sent, noted" "$(grep -c . "$T/sent") $(grep -c . "$S/for-director.md")" "1 5"
rm -f "$T/screen"; bash "$K" --tick >/dev/null
# The ready prompt after a restart: nothing to answer, nothing sent or written.
printf ' \xe2\x9d\xaf \n  \xe2\x8f\xb5\xe2\x8f\xb5 accept edits on (shift+tab to cycle)\n' >"$T/screen"
bash "$K" --tick >/dev/null
check "ready prompt: nothing sent or written" "$(grep -c . "$T/sent") $(grep -c . "$S/for-director.md")" "1 5"
rm -f "$T/screen"
# The prompt phrase without its option lines is the lead's own text, not a live prompt (#476 fix 3).
printf ' I will not answer "Do you want to proceed?" for Dana.\n Carrying on with the work list.\n' >"$T/screen"
bash "$K" --tick >/dev/null
check "phrase only: no Escape sent, nothing written" "$(grep -c . "$T/sent") $(grep -c . "$S/for-director.md")" "1 5"
printf ' Bash command\n   rm -rf build\n Do you want to proceed?\n \xe2\x9d\xaf 1. Yes\n   2. Yes, and don'"'"'t ask again\n   3. No, and tell Claude what to do differently (esc)\n' >"$T/screen"
bash "$K" --tick >/dev/null
check "live prompt with the ❯ marker: declined" "$(grep -c . "$T/sent") $(grep -c . "$S/for-director.md")" "2 6"
rm -f "$T/screen"; bash "$K" --tick >/dev/null
# The loop restarts itself when its code changes (#467 fix 20): a copy of the kit, edited while it runs.
mkdir -p "$tmp/kc"; cp -R "$kit_src/bin" "$kit_src/lib" "$tmp/kc/"
KIT_KEEPER_INTERVAL=1 bash "$tmp/kc/bin/keeper.sh" >/dev/null 2>&1 & kp=$!
sleep 2; echo "# updated" >>"$tmp/kc/bin/keeper.sh"; sleep 3
# The keeper restarts with exec, so it keeps its PID: stop it by that PID alone (#476 fix 4).
kill "$kp" 2>/dev/null; wait "$kp" 2>/dev/null
has "update: the loop restarts itself when keeper.sh changes" "$(cat "$S/logs/keeper.log")" "kit code or kit.conf changed: restarting the keeper"

# --- The lead's claude exited: the window is gone, or its pane is dead.
echo "1 0" >"$T/windows"
bash "$K" --tick >/dev/null
has "no window 0: a new window 0" "$(tail -n 1 "$T/calls")" "new-window -d -t =acme-lead:0"
echo "0 1" >"$T/windows"
bash "$K" --tick >/dev/null
has "dead pane in window 0: respawned" "$(tail -n 1 "$T/calls")" "respawn-pane -k -t =acme-lead:0"
check "three starts so far" "$(calls)" "3"

# --- Crash guard: 3 starts in 30 minutes, then nothing until the oldest is 30 minutes old.
rm "$T/session"
bash "$K" --tick >/dev/null; rc=$?
check "crash guard: the fourth start is held" "$rc $(calls)" "1 3"
has "crash guard: logged once" "$(tail -n 1 "$S/logs/keeper.log")" "3 starts in 30 minutes"
KIT_NOW=$(($(date +%s) + 1801)) bash "$K" --tick >/dev/null
check "crash guard: starts again 30 minutes later" "$(calls)" "4"

# --- Off switch.
rm "$T/session" "$S/keeper/starts"
echo "dana: moving the machine, back Monday" >"$S/keeper/off"
bash "$K" --tick >/dev/null; bash "$K" --tick >/dev/null; rc=$?
check "off: nothing is started" "$rc $(calls)" "0 4"
check "off: logged once, with who and why" "$(grep -c 'off switch is on (dana: moving the machine, back Monday)' "$S/logs/keeper.log")" "1"
check "status: off, with who and why" "$(bash "$K" --status)" "off: dana: moving the machine, back Monday"
rm "$S/keeper/off"
bash "$K" --tick >/dev/null
check "off removed: the lead comes back at the next check" "$(calls)" "5"

# --- Pause (#469 fix 4): the session stays alive, and status says who paused it and why.
echo "kate: captain paused" >"$S/keeper/pause"
rm -f "$T/session"; bash "$K" --tick >/dev/null
check "pause: the lead session is still kept alive" "$(calls)" "6"
has "pause: status names who and why" "$(bash "$K" --status)" "(paused: kate: captain paused)"
check "pause: logged once over two ticks" "$(bash "$K" --tick >/dev/null; grep -c 'paused (kate: captain paused)' "$S/logs/keeper.log")" "1"
rm "$S/keeper/pause"

# --- --say types one line into the lead's window and presses Enter.
: >"$T/sent"; bash "$K" --say "slack: Dana wrote in #ops" >/dev/null; rc=$?
check "say: exit 0, the text then Enter" "$rc $(tr '\n' '|' <"$T/sent")" "0 send-keys -t =acme-lead:0 -l slack: Dana wrote in #ops|send-keys -t =acme-lead:0 Enter|"
rm -f "$T/session"; bash "$K" --say "hello" 2>/dev/null; rc=$?
check "say: exit 1 when the lead's window is down" "$rc" "1"

# --- LEAD_SESSION, LEAD_EXTRA_ARGS and LEAD_START_PROMPT_FILE (#469 fix 3).
write_conf "$KIT_CONF" "LEAD_SESSION=robin" "LEAD_EXTRA_ARGS=--remote-control llama" "LEAD_START_PROMPT_FILE=$tmp/repo/wake.md"
: >"$T/calls"; rm -f "$T/session"; bash "$K" --tick >/dev/null
c=$(cat "$T/calls")
has "options: the existing session name is kept" "$c" "new-session -d -s robin -n lead"
has "options: extra arguments reach claude" "$c" "'--remote-control' 'llama' -- "
write_conf "$KIT_CONF" "LEAD_SESSION=robin" "LEAD_REMOTE_NAME=Robin on Office Mac"
: >"$T/calls"; rm -f "$T/session" "$S/keeper/starts"; bash "$K" --tick >/dev/null
has "options: a Remote Control name with spaces is one argument" "$(cat "$T/calls")" "--remote-control 'Robin on Office Mac' -- "
: >"$T/session"; echo "0 0" >"$T/windows"
has "doctor: the lead is looked for under LEAD_SESSION" "$(GH=$tmp/fake/none KIT_PLATFORM=linux bash "$kit_src/doctor.sh")" "ok    lead: tmux session robin, window 0"
rm -f "$T/session"
has "options: the wake-up checklist is named in the first message" "$c" "First follow your wake-up checklist in $tmp/repo/wake.md."
write_conf "$KIT_CONF"; rm -f "$T/session"

# --- DENIED_TOOLS reaches the lead's session (#462 fix 4).
write_conf "$KIT_CONF" "DENIED_TOOLS=mcp__mail__send Bash(rm:*)"
rm -f "$T/session" "$S/keeper/starts"; bash "$K" --tick >/dev/null
has "deny list: passed to the lead" "$(tail -n 1 "$T/calls")" "--disallowedTools 'mcp__mail__send' 'Bash(rm:*)' -- 'The keeper started"
write_conf "$KIT_CONF" "ALLOWED_TOOLS="
rm -f "$T/session" "$S/keeper/starts"; bash "$K" --tick >/dev/null
has "empty allowlist: the run-state rules still reach the lead (#500)" "$(tail -n 1 "$T/calls")" "--allowedTools 'Read(/$S/**)' 'Edit(/$S/**)' -- 'The keeper started"
write_conf "$KIT_CONF"; : >"$T/session"; echo "0 0" >"$T/windows"

# --- install.sh writes kit.conf from the example and stops; it changes nothing outside its folder.
mkdir "$tmp/kit2"; cp -R "$kit_src/bin" "$kit_src/lib" "$kit_src/adapters" "$tmp/kit2/"; cp -R "$agents_src" "$tmp/01-agents"
cp "$kit_src/install.sh" "$kit_src/doctor.sh" "$kit_src/kit.conf.example" "$kit_src/goals.example.md" "$tmp/kit2/"
out=$(env -u KIT_CONF HOME="$tmp/home" bash "$tmp/kit2/install.sh"); rc=$?
check "install, first run: exit 0" "$rc" "0"
has "install, first run: wrote kit.conf" "$out" "Wrote $tmp/kit2/kit.conf from the example."
check "install, first run: kit.conf equals the example" "$(cmp -s "$tmp/kit2/kit.conf" "$kit_src/kit.conf.example" && echo same)" "same"
check "install, first run: nothing written in the home folder" "$(find "$tmp/home" -type f 2>/dev/null | grep -c .)" "0"
# Second run, with programs it can find: a plan of timers and the next commands.
mkdir -p "$tmp/home"
{ grep -vE '^(CLAUDE_BIN|REPO_DIR|STATE_DIR)=' "$kit_src/kit.conf.example"; echo "CLAUDE_BIN=$tmp/fake/tmux"; echo "REPO_DIR=$tmp/repo"; echo "STATE_DIR=$tmp/home/.coworker"; } >"$tmp/kit2/kit.conf"
out=$(env -u KIT_CONF HOME="$tmp/home" GH=jq KIT_PLATFORM=linux bash "$tmp/kit2/install.sh"); rc=$?
check "install, second run: exit 0" "$rc" "0"
has "install: shows the timer plan" "$out" "medic: */5 * * * * -> example-job-medic.timer"
has "install: prints the next commands" "$out" "$tmp/kit2/bin/install-timers.sh --apply"
has "install: wrote goals.md" "$out" "Wrote $tmp/kit2/goals.md from the example"
check "install: only run-state folders in the home folder, no file" "$(find "$tmp/home" -type f | grep -c .)" "0"
check "install: no timer folder was made" "$(find "$tmp/home" -name 'systemd' -o -name 'LaunchAgents' | grep -c .)" "0"

# --- doctor.sh: FAIL lines for what is missing, and the lead frozen on a permission prompt.
: >"$T/session"; echo "0 0" >"$T/windows"; echo " Do you want to proceed?" >"$T/screen"
# The jobs are found in $tmp/01-agents, copied for the install test above.
out=$(KIT_TOP=$tmp GH=$tmp/fake/none KIT_PLATFORM=linux KIT_FREE_GB=3 bash "$kit_src/doctor.sh"); rc=$?
check "doctor: exit 1 when a check fails" "$rc" "1"
has "doctor: kit.conf read" "$out" "ok    kit.conf: client acme, lead Alex, Director Dana T."
has "doctor: disk under 5 GB" "$out" "FAIL  disk: 3 GB free; jobs are held under 5"
has "doctor: the lead is alive" "$out" "ok    lead: tmux session acme-lead, window 0"
has "doctor: the lead waits on a permission prompt" "$out" "FAIL  lead: waiting on a permission prompt"
has "doctor: a missing timer" "$out" "FAIL  timer: medic is not installed"
has "doctor: a missing program" "$out" "FAIL  program: $tmp/fake/none is not installed"
has "doctor: boot-survival reminder" "$out" "boot test: restart the machine, wait two minutes, then run this again."
out=$(GH=$tmp/fake/none KIT_PLATFORM=linux KIT_FREE_GB=3 bash "$kit_src/doctor.sh" --fails)
check "doctor --fails: only FAIL lines" "$(grep -vc '^FAIL  ' <<<"$out")" "0"
# --- doctor.sh: the worker path (#464 fix 16), with a fake claude.
cat >"$tmp/fake/claude" <<'F'
#!/bin/bash
word=$(printf '%s\n' "$@" | grep -oE 'kit[0-9]+-done' | head -n 1)
printf '%s\n' "$@" >"$tmp_args"
case ${FAKE_WORKER:-ok} in
ok) echo "$word" ;;
silent) echo "I could not do that." ;;
hang) sleep 30 ;;
esac
F
chmod +x "$tmp/fake/claude"; export tmp_args=$tmp/claude-args
# A ps that hides runs older than an hour from doctor's process list (and only that call), so the real
# claude -p runs on the machine running the test are not mistaken for stuck workers.
cat >"$tmp/fake/ps" <<'F'
#!/bin/bash
[[ $* == "-axo pid=,etime=,args=" ]] || exec /bin/ps "$@"
/bin/ps "$@" | awk '$2 !~ /-/ && $2 !~ /^[0-9]+:[0-9]+:[0-9]+$/'
F
chmod +x "$tmp/fake/ps"
dr() { PATH=$tmp/fake:$PATH GH=$tmp/fake/none KIT_PLATFORM=linux KIT_WORKER_SECS=3 bash "$kit_src/doctor.sh" "$@"; }
rm -f "$S/jobs/worker-ok"
out=$(dr)
has "doctor: a worker started and reported back" "$out" "ok    worker: one worker started and reported back"
has "doctor: the worker is started the lead's way, by workers.sh (#464 fix 18)" "$(test -e "$S/workers/doctor-check.log" && echo yes)" "yes"
has "doctor: the worker check runs on the routine model (#472)" "$(cat "$tmp_args")" "$(sed -n 's/^MODEL_ROUTINE=//p' "$KIT_CONF")"
hasnt "  not the heavy model" "$(cat "$tmp_args")" "$(sed -n 's/^MODEL_HEAVY=//p' "$KIT_CONF")"
has "doctor: the worker check counts as a model run (#472)" "$(cat "$S/jobs/results.log")" "worker-doctor-check model-run pid "
check "doctor: the pass is stamped" "$(test -s "$S/jobs/worker-ok" && echo yes)" "yes"
: >"$tmp_args"; out=$(FAKE_WORKER=hang dr --fails)
hasnt "doctor --fails: a pass under 24 hours old is not run again" "$out" "worker:"
check "  and no model was started" "$(grep -c . "$tmp_args")" "0"
: >"$tmp_args"; out=$(FAKE_WORKER=hang dr)
has "doctor: the full check also skips a pass under 24 hours old" "$out" "ok    worker: passed at "
check "  and no model was started" "$(grep -c . "$tmp_args")" "0"
rm -f "$S/jobs/worker-ok"
out=$(FAKE_WORKER=silent dr)
has "doctor: no result from the worker is a FAIL" "$out" "FAIL  worker: a worker started but its result never came back"
out=$(FAKE_WORKER=hang dr)
has "doctor: a worker that hangs is a FAIL" "$out" "FAIL  worker: no result within 3s"
check "  and nothing is stamped" "$(test -e "$S/jobs/worker-ok" && echo stamped || echo none)" "none"
# At MAX_WORKERS the lead is using every slot: a note, not a FAIL, so the medic starts no model.
{ cat "$KIT_CONF"; echo "MAX_WORKERS=0"; } >"$tmp/conf-full"
out=$(KIT_CONF=$tmp/conf-full dr --fails)
hasnt "doctor --fails: every worker slot in use is no FAIL" "$out" "worker:"
out=$(KIT_CONF=$tmp/conf-full dr)
has "doctor: every worker slot in use is a note" "$out" "note  worker: not checked, the lead has every worker slot in use"
# The day's cap reached: the check starts no model and is a note, not a FAIL (#472).
{ cat "$KIT_CONF"; echo "MAX_MODEL_RUNS_PER_DAY=0"; } >"$tmp/conf-cap"
: >"$tmp_args"; out=$(KIT_CONF=$tmp/conf-cap dr)
has "doctor: the cap reached is a note" "$out" "note  worker: not checked today, usage cap"
hasnt "  not a FAIL" "$out" "FAIL  worker"
check "  and no model was started" "$(grep -c . "$tmp_args")" "0"
rm -f "$tmp/fake/claude"
echo "dana: paused" >"$S/keeper/off"
out=$(GH=$tmp/fake/none KIT_PLATFORM=linux bash "$kit_src/doctor.sh")
has "doctor: a lead turned off is a note, not a failure" "$out" "note  lead: off (dana: paused)"

finish
