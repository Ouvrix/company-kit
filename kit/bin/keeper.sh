#!/bin/bash
# keeper.sh: keep the lead's Claude Code session open in window 0 of one tmux session.
#
#   keeper.sh            the loop the machine's service runs: one check every 20 seconds
#   keeper.sh --tick     one check, exactly as the loop makes it
#   keeper.sh --status   one line: running, down, or off with who and why (paused adds who and why)
#   keeper.sh --say <text>  type one line into the lead's window and press Enter (a listener wakes
#                        the lead this way); exit 1 when the lead's window is down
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
# After a kit update (keeper.sh, lib/common.sh or kit.conf changes) the loop restarts itself.
# Log: <state>/logs/keeper.log. Install it with bin/install-timers.sh (the `keeper` entry).
# Test seams: KIT_CONF, KIT_TMUX, KIT_KEEPER_INTERVAL, KIT_NOW.
set -uo pipefail
# shellcheck source=../lib/common.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/common.sh"
conf_load || exit 2
mode=${1:-loop}
tm=${KIT_TMUX:-tmux}
session=${LEAD_SESSION:-$CLIENT_SLUG-lead}
state=$STATE_DIR/keeper; off=$state/off; pause=$state/pause
mkdir -p "$state" "$STATE_DIR/logs"
unset TMUX # a check made from inside tmux must still reach the server
log() { printf '%s keeper: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')" "$*" | tee -a "$STATE_DIR/logs/keeper.log"; }
now() { echo "${KIT_NOW:-$(date +%s)}"; }

prompt="The keeper started this session because none was running. You are $LEAD_NAME, the lead AI coworker at $CLIENT_SLUG. Read $KIT_DIR/README.md, and $STATE_DIR/STATE.md if it exists, then carry on with the work list. Nobody watches this session: never stop to ask a question. Write it to $STATE_DIR/for-director.md and carry on with other work. Close an item as accepted only when you or a job requested it; the person who requested an item accepts it."
[[ -n $LEAD_START_PROMPT_FILE ]] && prompt="$prompt First follow your wake-up checklist in $LEAD_START_PROMPT_FILE."
case "$KIT_DIR$LEAD_DIR$STATE_DIR$CLAUDE_BIN$CLAUDE_CONFIG_DIR$ALLOWED_TOOLS$DENIED_TOOLS$LEAD_EXTRA_ARGS$LEAD_START_PROMPT_FILE$LEAD_REMOTE_NAME" in *\'*) echo "keeper: a path or tool name holds a single quote" >&2; exit 2 ;; esac
cmd="exec env"
[[ -n $CLAUDE_CONFIG_DIR ]] && cmd="$cmd CLAUDE_CONFIG_DIR='$CLAUDE_CONFIG_DIR'"
cmd="$cmd '$CLAUDE_BIN' --model '$MODEL_LEAD' --permission-mode '$LEAD_PERMISSION_MODE'"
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
  screen=$("$tm" capture-pane -p -t "=$session:0" 2>/dev/null | tail -n 25)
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

# "0" when window 0 holds a live pane, "1" when its pane is dead, empty when there is no window 0.
window0() { "$tm" list-windows -t "=$session" -F '#{window_index} #{pane_dead}' 2>/dev/null | sed -n 's/^0 //p'; }

start() {
  if ! "$tm" has-session -t "=$session" 2>/dev/null; then
    "$tm" new-session -d -s "$session" -n lead -x 200 -y 50 -c "$LEAD_DIR" "$cmd"
  elif [[ -z $(window0) ]]; then
    "$tm" new-window -d -t "=$session:0" -n lead -c "$LEAD_DIR" "$cmd"
  else
    "$tm" respawn-pane -k -t "=$session:0" -c "$LEAD_DIR" "$cmd"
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
  [[ $(window0) == 0 ]] && { rm -f "$state/said-guard"; decline_prompt; return 0; }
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
  elif [[ $(window0) == 0 ]]; then echo "running: tmux session $session, window 0$paused"
  else echo "down: no live window 0 in tmux session $session"; exit 1; fi ;;
--tick) tick ;;
--say)
  [[ -n ${2:-} ]] || { echo "usage: keeper.sh --say <text>" >&2; exit 2; }
  [[ $(window0) == 0 ]] || { echo "keeper: no live lead window in tmux session $session" >&2; exit 1; }
  "$tm" send-keys -t "=$session:0" -l "${2//$'\n'/ }" && "$tm" send-keys -t "=$session:0" Enter || exit 1
  log "said to the lead: $(cut -c1-80 <<<"$2")" >/dev/null ;;
# The loop is one long-lived process. When a kit update changes its own code, it starts itself
# again, so the lead is never started with an old command line (#467 fix 20).
loop)
  code() { cat "$KIT_DIR/bin/keeper.sh" "$KIT_DIR/lib/common.sh" "$KIT_CONF" 2>/dev/null | cksum; }
  started=$(code)
  while :; do
    tick; sleep "${KIT_KEEPER_INTERVAL:-20}"
    [[ $(code) == "$started" ]] || { log "kit code or kit.conf changed: restarting the keeper"; exec bash "$KIT_DIR/bin/keeper.sh"; }
  done ;;
*) echo "usage: keeper.sh [--tick | --status | --say <text>]" >&2; exit 2 ;;
esac
