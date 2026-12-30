#!/bin/bash
# keeper.sh: keep the lead's Claude Code session open in window 0 of one tmux session.
#
#   keeper.sh            the loop the machine's service runs: one check every 20 seconds
#   keeper.sh --tick     one check, exactly as the loop makes it
#   keeper.sh --print-cmd  the session, folder and command a start would use; starts nothing
#   keeper.sh --status   one line: running, waiting (on the external-imports prompt, exit 1), down
#                        (exit 1), or off with who and why (paused adds who and why)
#   keeper.sh --say <text>  type one line into the lead's window and press Enter (a listener wakes
#                        the lead this way); exit 3 and type nothing when a person has typed text in
#                        the input line (retry later, #605) or the external-imports prompt shows, because
#                        Enter answers it (#565); then check the line left the input box,
#                        pressing Enter once more if not (#584); exit 1 when the lead's window is down
#                        or the line is still unsent
#   keeper.sh --input    seconds the idle lead's input box has held the same unsent text; 0 if none
#                        (kit-watch reports 900 or more as a fault, #584)
#
# The session is tmux session <slug>-lead (LEAD_SESSION in kit.conf keeps an existing name), started
# in LEAD_DIR from kit.conf. LEAD_REMOTE_NAME is the lead's Remote Control name, which may hold
# spaces. LEAD_EXTRA_ARGS adds one-word arguments to the lead's claude; LEAD_START_PROMPT_FILE names the client's own wake-up checklist. Window 0 belongs to
# the lead: when the lead's claude exits, the window closes, and the next check opens a new one,
# so the lead is back within a minute. Watch it with `tmux attach -t <slug>-lead`.
#
# Off switch: while <state>/keeper/off exists the keeper starts nothing. Write who and why in it:
#   echo "dana: testing, back by 15:00" > ~/.coworker/keeper/off
# Pause: while <state>/keeper/pause exists (who and why inside) the keeper keeps the lead's session
# alive, but no worker starts and the lead loop does not run. A paused lead stays paused.
# Crash guard: after 3 starts in 30 minutes it starts nothing more until the oldest is 30 minutes old.
# The lead starts with ALLOWED_TOOLS as its allowlist and DENIED_TOOLS as its deny list, so a tool
# outside the list is refused, not asked about. If a permission or consent prompt shows anyway, each
# check declines it and writes one line to <state>/for-director.md, so the lead never sits waiting.
# Two prompts are left on screen for a person, with one ALERT or note there: folder trust, and
# "Allow external CLAUDE.md file imports?" (#565). The keeper never answers either.
# Second seat (kit.conf CLAUDE_CONFIG_DIR_BACKUP): when the idle lead's screen ends in the CLI's own
# refusal (usage limit, signed out, no credit), the keeper restarts the lead on the other seat and
# writes its name to <state>/keeper/seat. The lead stays there until that seat refuses too, or a
# person removes the file. It does not go back to a seat that refused in the last hour (#502).
# After a kit update (keeper.sh, lib/common.sh or kit.conf changes) the loop restarts itself.
# Log: <state>/logs/keeper.log. Install it with bin/install-timers.sh (the `keeper` entry).
# Test seams: KIT_CONF, KIT_TMUX, KIT_KEEPER_INTERVAL, KIT_NOW, KIT_SAY_WAIT.
set -uo pipefail
# shellcheck source=../lib/common.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/common.sh"
# shellcheck source=../lib/run-tmp.sh
. "$KIT_DIR/lib/run-tmp.sh"
conf_load || exit 2
run_tmp_leave # a job can call --tick: the lead it starts outlives that job's TMPDIR (#877)
mode=${1:-loop}
tm=${KIT_TMUX:-tmux}
session=${LEAD_SESSION:-$CLIENT_SLUG-lead}
state=$STATE_DIR/keeper; off=$state/off; pause=$state/pause
mkdir -p "$state" "$STATE_DIR/logs"
unset TMUX # a check made from inside tmux must still reach the server
log() { printf '%s keeper: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')" "$*" | tee -a "$STATE_DIR/logs/keeper.log"; }
now() { echo "${KIT_NOW:-$(date +%s)}"; }

prompt="The keeper started this session because none was running. You are $LEAD_NAME, the lead AI coworker at $CLIENT_SLUG. Read $KIT_DIR/README.md, and $STATE_DIR/STATE.md if it exists, then carry on with the work list. Nobody watches this session: never stop to ask a question. Write it to $STATE_DIR/for-director.md and carry on with other work. Close an item as accepted only when you or a job requested it; the person who requested an item accepts it."
[[ -n $LEAD_PROMPT ]] && prompt=$LEAD_PROMPT
[[ -n $LEAD_START_PROMPT_FILE ]] && prompt="$prompt First follow your wake-up checklist in $LEAD_START_PROMPT_FILE."
case "$KIT_DIR$LEAD_DIR$STATE_DIR$CLAUDE_BIN$CLAUDE_CONFIG_DIR$CLAUDE_CONFIG_DIR_BACKUP$ALLOWED_TOOLS$DENIED_TOOLS$LEAD_EXTRA_ARGS$LEAD_START_PROMPT_FILE$LEAD_REMOTE_NAME$LEAD_PROMPT$LEAD_ENV_FILE$LEAD_PATH" in *\'*) echo "keeper: a path or tool name holds a single quote" >&2; exit 2 ;; esac
pre="" # what the shell does before "exec env"; run_cmd adds the seat
# tmux runs the command in a plain, non-login shell, which lacks Homebrew's PATH on a Mac. LEAD_PATH
# is put in front of PATH (a leading ~/ in an entry is expanded) so gh, op, node, jq and tmux resolve.
if [[ -n $LEAD_PATH ]]; then
  _lp=${LEAD_PATH//:\~\//:$HOME/}; _lp=${_lp/#\~\//$HOME/}
  pre="export PATH='$_lp':\"\$PATH\"; "
fi
# LEAD_ENV_FILE is sourced first; a sign-in token it or the tmux server holds would override the
# seat's own sign-in, so both are dropped after it.
[[ -n $LEAD_ENV_FILE ]] && pre="[ -r '$LEAD_ENV_FILE' ] && . '$LEAD_ENV_FILE'; unset CLAUDE_CODE_OAUTH_TOKEN OP_SERVICE_ACCOUNT_TOKEN; $pre"
cmd="'$CLAUDE_BIN' --model '$MODEL_LEAD' --permission-mode '$LEAD_PERMISSION_MODE'"
# The run-state folder sits outside LEAD_DIR, so the lead gets Read and Edit rules for it: without
# them every Read of STATE.md or write to for-director.md asks, and the keeper declines it. Not
# --add-dir: Claude Code asks "Adding a new directory" at every start for that, and an unattended
# restart would sit on the question (#500). "//" starts an absolute path in a permission rule.
read -r -a _allow <<<"$ALLOWED_TOOLS"
_allow+=("Read(/$STATE_DIR/**)" "Edit(/$STATE_DIR/**)")
cmd="$cmd --allowedTools"; for t in "${_allow[@]}"; do cmd="$cmd '$t'"; done
read -r -a _deny <<<"$DENIED_TOOLS"
((${#_deny[@]})) && { cmd="$cmd --disallowedTools"; for t in "${_deny[@]}"; do cmd="$cmd '$t'"; done; }
# The Remote Control name is one argument, spaces and all; LEAD_EXTRA_ARGS is split on spaces.
[[ -n $LEAD_REMOTE_NAME ]] && cmd="$cmd --remote-control '$LEAD_REMOTE_NAME'"
read -r -a _extra <<<"$LEAD_EXTRA_ARGS"
((${#_extra[@]})) && for a in "${_extra[@]}"; do cmd="$cmd '$a'"; done
cmd="$cmd -- '$prompt'"

# A permission or consent prompt on the lead's screen: decline it (Escape), note it, and move on.
# The folder-trust prompt is the exception: it is noted once and left for the Director.
# The same text the doctor looks for, plus the consent and trust prompts.
# Claude Code has worded the trust prompt two ways; both are matched (#467 fix 21). "Adding a new
# directory" (an --add-dir in LEAD_EXTRA_ARGS) is a trust prompt too: Escape there exits Claude.
trust_re='Do you trust the files|Is this a project you created or one you trust|Yes, I trust this folder|Adding a new directory'
prompt_re="Do you want to proceed|Do you want to make this edit|Do you want to allow|$trust_re"
# A live prompt also shows its options: "❯ 1. Yes" and a numbered "No" line. The phrase alone in the
# lead's own output (quoting a prompt, say) is not a prompt and is left alone (#476 fix 3).
yes_re='^[[:space:]]*(❯|>)?[[:space:]]*1\.[[:space:]]*Yes'
no_re='^[[:space:]]*(❯|>)?[[:space:]]*[0-9]+\.[[:space:]]*No'
decline_prompt() {
  local screen tool
  screen=$(lead_screen "$tm" "$session")
  # A security consent, and Escape answers it ("esc to disable"): press nothing, say so once.
  if imports_prompt <<<"$screen"; then
    [[ -e $state/said-imports ]] && return 0
    : >"$state/said-imports"
    printf '%s ALERT: the lead is not working: it waits on "Allow external CLAUDE.md file imports?". A person must answer it: tmux attach -t %s\n' \
      "$(date '+%Y-%m-%d %H:%M %Z')" "$session" >>"$STATE_DIR/for-director.md"
    log "left the external-imports prompt in the lead session for a person"
    return 0
  fi
  rm -f "$state/said-imports"
  local trusted=$STATE_DIR/logs/keeper-trust-prompt
  # Claude Code 2.1 shows the trust prompts unnumbered ("❯ No, exit" above "Yes, I trust this
  # folder"), so those options are matched without a number (#500).
  local tyes='^[[:space:]]*(❯|>)?[[:space:]]*(1\.[[:space:]]*)?Yes' tno='^[[:space:]]*(❯|>)?[[:space:]]*([0-9]+\.[[:space:]]*)?No,'
  if grep -qE "$trust_re" <<<"$screen" && grep -qE "$tyes" <<<"$screen" && grep -qE "$tno" <<<"$screen"; then :
  elif ! { grep -qE "$prompt_re" <<<"$screen" && grep -qE "$yes_re" <<<"$screen" && grep -qE "$no_re" <<<"$screen"; }; then
    rm -f "$trusted"; return 0
  fi
  # Escape on the folder-trust prompt exits Claude, and the keeper would restart it into the same
  # prompt until the crash guard stops it. So that prompt is left on screen and noted once.
  if grep -qE "$trust_re" <<<"$screen"; then
    [[ -f $trusted ]] && return 0
    : >"$trusted"
    printf '%s keeper found the folder-trust prompt in the lead session and left it: open the session and accept it once, in %s.\n' \
      "$(date '+%Y-%m-%d %H:%M %Z')" "$LEAD_DIR" >>"$STATE_DIR/for-director.md"
    log "left the folder-trust prompt in the lead session for the Director"
    return 0
  fi
  tool=$(grep -E '^[[:space:]]*(Bash|Read|Edit|Write|WebFetch|Grep|Glob|mcp__[A-Za-z0-9_-]+|[A-Z][A-Za-z]+)(\(| command| tool|$)' <<<"$screen" | head -n 1 | sed 's/^[[:space:]]*//' | cut -c1-120)
  "$tm" send-keys -t "=$session:0" Escape
  printf '%s keeper declined a prompt in the lead session: %s. Allow it in kit.conf ALLOWED_TOOLS if the lead needs it.\n' \
    "$(date '+%Y-%m-%d %H:%M %Z')" "${tool:-$(grep -E "$prompt_re" <<<"$screen" | head -n 1 | sed 's/^[[:space:]]*//' | cut -c1-120)}" >>"$STATE_DIR/for-director.md"
  log "declined a prompt in the lead session: ${tool:-unknown tool}"
}

# The text a person has typed in the lead's input line, empty when the line is empty. The input
# line is the last one that starts with the prompt mark (">" or "❯"), inside the box or not.
# Claude Code's grey placeholder (Try "...") is not typed text (#605).
typed_text() {
  "$tm" capture-pane -p -t "=$session:0" 2>/dev/null | grep -E '^[[:space:]│|]*(❯|>)([[:space:]]|$)' | tail -n 1 |
    sed -E 's/^[[:space:]│|]*(❯|>)[[:space:]]*//; s/[[:space:]│|]+$//' | grep -vE '^Try "' || true
}
# The text sitting in the lead's input box while the lead is idle; empty when the box is empty or the
# lead is working. The input line starts with the prompt mark (Claude Code's box wraps it in │ ... │);
# a numbered option ("❯ 1. Yes") is a prompt, not input (#584).
input_text() {
  local screen rules a b
  screen=$("$tm" capture-pane -p -t "=$session:0" 2>/dev/null | tail -n 12)
  grep -qiE 'esc to interrupt' <<<"$screen" && return 0
  # Only the box counts: the lines between the last two horizontal rules. A sent line in the
  # transcript above it also starts with "> " and must not count as stuck text.
  rules=$(grep -nE '^[[:space:]]*(╭|╰)?(─){3,}' <<<"$screen" | cut -d: -f1 | tail -n 2)
  [[ $(wc -l <<<"$rules") -ge 2 ]] || return 0
  a=$(sed -n 1p <<<"$rules"); b=$(sed -n 2p <<<"$rules")
  sed -n "$((a + 1)),$((b - 1))p" <<<"$screen" |
    grep -E '^[[:space:]│]*(❯|>)[[:space:]]+[^[:space:]│]' | grep -vE '^[[:space:]│]*(❯|>)[[:space:]]+[0-9]+\.' |
    tail -n 1 | sed -E 's/^[[:space:]│]*(❯|>)[[:space:]]+//; s/[[:space:]│]+$//'
}
# Records how long the same text has sat in the input box: "<first-seen epoch> <text>".
track_input() {
  local t cur prev
  cur=$(input_text); t=$(now)
  if [[ -z $cur ]]; then rm -f "$state/input"; return 0; fi
  prev=$(cut -d' ' -f2- "$state/input" 2>/dev/null)
  [[ $prev == "$cur" ]] || printf '%s %s\n' "$t" "$cur" >"$state/input"
}

# "0" when window 0 holds a live pane, "1" when its pane is dead, empty when there is no window 0.
window0() { "$tm" list-windows -t "=$session" -F '#{window_index} #{pane_dead}' 2>/dev/null | sed -n 's/^0 //p'; }

# The seat the lead runs on: backup only while <state>/keeper/seat says so and kit.conf names one.
lead_seat() {
  if [[ -n $CLAUDE_CONFIG_DIR_BACKUP && $(head -n 1 "$state/seat" 2>/dev/null) == backup ]]; then echo backup; else echo primary; fi
}

# The CLI's refusal messages (Claude Code 2.1), each with whatever it adds after a "·" or a full stop.
_more='((\.| (·|∙))( .*)?)?'
refusal_re="you've hit your( [a-z0-9'-]+)* limit$_more"
refusal_re+="|you're out of (usage credits|extra usage)$_more"
refusal_re+="|(5-hour|weekly|session|daily|usage|claude usage) limit reached$_more"
refusal_re+="|credit balance (is )?too low$_more"
refusal_re+="|(not logged in|invalid api key|login expired|login reached its time limit|oauth token revoked) (·|∙) please run /login( .*)?"
refusal_re+="|please run /login( in claude code .*)?"
refusal_re+="|oauth token (has expired|has been revoked)( (·|∙) please run /login( .*)?)?"

# 0 when the idle lead's last message is the CLI's own refusal. On screen (Claude Code 2.1) that is a
# "⎿" line above the input box. A tool's output also shows under "⎿", as the first one after its
# "⏺ Tool(...)" line, so that one does not count, and neither does a refusal the lead has since answered.
refused_on_screen() {
  local screen rule above last block
  screen=$("$tm" capture-pane -p -t "=$session:0" 2>/dev/null)
  grep -qiE 'esc to interrupt' <<<"$screen" && return 1
  rule=$(grep -nE '^[[:space:]]*(╭|╰)?(─){3,}' <<<"$screen" | cut -d: -f1 | tail -n 2 | head -n 1)
  [[ -n $rule ]] || return 1
  above=$(head -n "$((rule - 1))" <<<"$screen" | grep -v '^[[:space:]]*$')
  last=$(grep -nE '^[[:space:]]*(❯|⏺|●|⎿)' <<<"$above" | tail -n 1 | cut -d: -f1)
  [[ -n $last ]] || return 1
  # The nearest "⏺" line above, and what follows it: a tool call with no "⎿" yet owns this one.
  block=$(awk -v l="$last" 'NR >= l { exit } /^(⏺|●)/ { b = "" } { b = b $0 "\n" } END { printf "%s", b }' <<<"$above")
  grep -qE '^(⏺|●) [A-Za-z0-9_:-]+( [A-Za-z]+)?\(' <<<"$block" && ! grep -qE '^[[:space:]]*⎿' <<<"$block" && return 1
  sed -n "${last}p" <<<"$above" | grep -qiE "^[[:space:]]*⎿[[:space:]]+($refusal_re)[[:space:]]*$"
}

# Restart the lead on the other seat after a refusal. Each refusal's time is kept, so two refusing
# seats never swap back and forth.
switch_seat() {
  local from to t other
  from=$(lead_seat); to=backup; [[ $from == backup ]] && to=primary
  t=$(now); echo "$t" >"$state/refused-$from"
  other=$(cat "$state/refused-$to" 2>/dev/null)
  if [[ $other =~ ^[0-9]+$ ]] && ((t - other < 3600)); then
    [[ -e $state/said-refused ]] || { log "the $from seat refused, and the $to seat did within the last hour; leaving the lead where it is"; printf '%s keeper: both Claude seats refused the lead (usage limit, signed out or no credit). Check both sign-ins.\n' "$(date '+%Y-%m-%d %H:%M %Z')" >>"$STATE_DIR/for-director.md"; : >"$state/said-refused"; }
    return 0
  fi
  if (($(recent_starts) >= 3)); then
    [[ -e $state/said-held ]] || { log "the $from seat refused the lead, but 3 starts in 30 minutes; not switching until the oldest is 30 minutes old"; : >"$state/said-held"; }
    return 0
  fi
  echo "$to" >"$state/seat"
  if start; then
    now >>"$state/starts"; rm -f "$state/said-refused" "$state/said-held" "$state/input"
    log "the $from seat refused the lead; restarted it on the $to seat"
  else
    echo "$from" >"$state/seat"; log "the $from seat refused the lead; could not restart it on the $to seat"
    return 1
  fi
}

# The command a start runs, on the lead's current seat.
run_cmd() {
  local dir run="${pre}exec env"
  dir=$(seat_dir "$(lead_seat)")
  [[ -n $dir ]] && run="$run CLAUDE_CONFIG_DIR='$dir'"
  printf '%s %s' "$run" "$cmd"
}

start() {
  local run; run=$(run_cmd)
  if ! "$tm" has-session -t "=$session" 2>/dev/null; then
    "$tm" new-session -d -s "$session" -n lead -x 200 -y 50 -c "$LEAD_DIR" "$run"
  elif [[ -z $(window0) ]]; then
    "$tm" new-window -d -t "=$session:0" -n lead -c "$LEAD_DIR" "$run"
  else
    "$tm" respawn-pane -k -t "=$session:0" -c "$LEAD_DIR" "$run"
  fi
}

# Starts in the last 30 minutes, keeping only those in the starts file. Prints the count.
recent_starts() {
  local t s n=0 keep=""
  t=$(now)
  while IFS= read -r s; do
    [[ $s =~ ^[0-9]+$ ]] || continue
    ((t - s < 1800)) || continue
    n=$((n + 1)); keep="$keep$s"$'\n'
  done <"$state/starts"
  printf '%s' "$keep" >"$state/starts"
  echo "$n"
}

tick() {
  touch "$state/starts"
  # The medic runs on its own timer; the keeper is a separate service, so it can see the medic stop.
  "$KIT_DIR/bin/medic-watch.sh" >/dev/null 2>&1
  if [[ -e $off ]]; then
    [[ -e $state/said-off ]] || { log "off switch is on ($(head -n 1 "$off" | cut -c1-120)); starting nothing"; : >"$state/said-off"; }
    return 0
  fi
  rm -f "$state/said-off"
  if [[ -e $pause ]]; then
    [[ -e $state/said-pause ]] || { log "paused ($(head -n 1 "$pause" | cut -c1-120)); the session stays up, no worker or lead loop starts"; : >"$state/said-pause"; }
  else rm -f "$state/said-pause"; fi
  if [[ $(window0) == 0 ]]; then
    rm -f "$state/said-guard"; decline_prompt
    if [[ -n $CLAUDE_CONFIG_DIR_BACKUP ]] && refused_on_screen; then switch_seat; return; fi
    rm -f "$state/said-refused" "$state/said-held"; track_input; return 0
  fi
  if (($(recent_starts) >= 3)); then
    [[ -e $state/said-guard ]] || { log "3 starts in 30 minutes; starting nothing more until the oldest is 30 minutes old"; : >"$state/said-guard"; }
    return 1
  fi
  if start; then
    now >>"$state/starts"
    log "no lead session; started one in tmux session $session, window 0"
  else
    log "could not start the lead in tmux session $session; trying again at the next check"
    return 1
  fi
}

case $mode in
--status)
  paused=""; [[ -e $pause ]] && paused=" (paused: $(head -n 1 "$pause"))"
  if [[ -e $off ]]; then echo "off: $(head -n 1 "$off")"
  elif [[ $(window0) == 0 ]] && imports_prompt <<<"$(lead_screen "$tm" "$session")"; then
    echo "waiting: tmux session $session, window 0, on the external-imports prompt; a person must answer it$paused"; exit 1
  elif [[ $(window0) == 0 ]]; then
    seat=""; [[ $(lead_seat) == backup ]] && seat=" (backup seat)"
    echo "running: tmux session $session, window 0$seat$paused"
  else echo "down: no live window 0 in tmux session $session"; exit 1; fi ;;
--tick) tick ;;
--print-cmd) printf 'tmux session %s, window 0, in %s:\n%s\n' "$session" "$LEAD_DIR" "$(run_cmd)" ;;
--say)
  [[ -n ${2:-} ]] || { echo "usage: keeper.sh --say <text>" >&2; exit 2; }
  [[ $(window0) == 0 ]] || { echo "keeper: no live lead window in tmux session $session" >&2; exit 1; }
  # Enter would answer this security consent, so nothing is typed into it (#565).
  if imports_prompt <<<"$(lead_screen "$tm" "$session")"; then
    echo "keeper: the lead waits on the external-imports prompt; nothing was typed, a person must answer it" >&2; exit 3
  fi
  held=$(typed_text)
  if [[ -n $held ]]; then
    log "did not say to the lead: a person has typed text in its input line; try again at the next tick" >/dev/null
    echo "keeper: text is typed in the lead's input line; nothing was typed, try again later" >&2; exit 3
  fi
  line=${2//$'\n'/ }
  "$tm" send-keys -t "=$session:0" -l "$line" && "$tm" send-keys -t "=$session:0" Enter || exit 1
  # An Enter can be lost: the text then sits in the input box unsent (#584). Check, retry once.
  head=$(cut -c1-40 <<<"$line"); sent=no
  for try in 1 2; do
    sleep "${KIT_SAY_WAIT:-2}"
    if [[ -z $head ]] || ! grep -qF -- "$head" <<<"$(input_text)"; then sent=yes; break; fi
    ((try == 1)) && { "$tm" send-keys -t "=$session:0" Enter || exit 1; log "said to the lead: Enter did not submit; pressed it again" >/dev/null; }
  done
  [[ $sent == yes ]] || { echo "keeper: the line is still in the lead's input box after a second Enter" >&2; log "said to the lead: still unsent after a second Enter: $(cut -c1-80 <<<"$2")"; exit 1; }
  log "said to the lead: $(cut -c1-80 <<<"$2")" >/dev/null ;;
--input)
  if [[ -s $state/input ]] && [[ -n $(input_text) ]]; then echo $(($(now) - $(cut -d' ' -f1 "$state/input")))
  else echo 0; fi ;;
# The loop is one long-lived process. When a kit update changes its own code, it starts itself
# again, so the lead is never started with an old command line (#467 fix 20).
loop)
  code() { cat "$KIT_DIR/bin/keeper.sh" "$KIT_DIR/lib/common.sh" "$KIT_CONF" 2>/dev/null | cksum; }
  started=$(code)
  while :; do
    tick; sleep "${KIT_KEEPER_INTERVAL:-20}"
    [[ $(code) == "$started" ]] || { log "kit code or kit.conf changed: restarting the keeper"; exec bash "$KIT_DIR/bin/keeper.sh"; }
  done ;;
*) echo "usage: keeper.sh [--tick | --status | --print-cmd | --input | --say <text>]" >&2; exit 2 ;;
esac
