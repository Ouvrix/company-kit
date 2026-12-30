#!/bin/bash
# Tests for keeper.sh --say's submit check and --input (#584), with a fake tmux whose pane shows an
# input box. Enter is lost the first $LOSE times, as it was on a client's iMac. Run: bash test/say.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export KIT_CONF=$tmp/kit.conf
mkdir -p "$tmp/repo" "$tmp/fake" "$tmp/t"
write_conf "$KIT_CONF"
K=$kit_src/bin/keeper.sh; S=$tmp/state
# The pane: $T/box holds the input box text. send-keys -l types into it; Enter submits it unless
# $T/lose still holds a count above 0, in which case Enter is swallowed.
cat >"$tmp/fake/tmux" <<'F'
#!/bin/bash
case $1 in
has-session) exit 0 ;;
list-windows) echo "0 0" ;;
capture-pane)
  printf ' Welcome\n'; [[ -e $T/busy ]] && printf ' esc to interrupt\n'
  printf '╭────╮\n│ ❯ %s │\n╰────╯\n' "$(cat "$T/box" 2>/dev/null)" ;;
send-keys)
  shift; shift; shift
  if [[ $1 == -l ]]; then printf '%s' "$2" >>"$T/box"
  elif [[ $1 == Enter ]]; then
    n=$(cat "$T/lose" 2>/dev/null || echo 0); echo "$n" >/dev/null
    if ((n > 0)); then echo $((n - 1)) >"$T/lose"; else : >"$T/box"; fi
    echo Enter >>"$T/enters"
  fi ;;
*) exit 1 ;;
esac
F
chmod +x "$tmp/fake/tmux"
export KIT_TMUX=$tmp/fake/tmux T=$tmp/t KIT_SAY_WAIT=0
reset() { : >"$T/box"; echo "$1" >"$T/lose"; : >"$T/enters"; rm -f "$T/busy"; }

reset 0; bash "$K" --say "an order" 2>/dev/null; rc=$?
check "say: Enter accepted first time: exit 0, one Enter" "$rc $(grep -c Enter "$T/enters")" "0 1"
reset 1; bash "$K" --say "an order for the lead" 2>/dev/null; rc=$?
check "say: first Enter lost: retried once, exit 0" "$rc $(grep -c Enter "$T/enters")" "0 2"
check "say: box is empty after the retry" "$(cat "$T/box")" ""
reset 5; err=$(bash "$K" --say "an order" 2>&1); rc=$?
check "say: Enter lost twice: exit 1, no third Enter" "$rc $(grep -c Enter "$T/enters")" "1 2"
has "say: says why" "$err" "still in the lead's input box"
has "say: logged" "$(tail -n 1 "$S/logs/keeper.log")" "still unsent after a second Enter"

# --- --input and the tick's tracking: seconds the idle lead's box has held the same text.
reset 5; printf '%s' "stuck order" >"$T/box"
KIT_NOW=1000 bash "$K" --tick >/dev/null
check "input: first sight is 0 seconds" "$(KIT_NOW=1000 bash "$K" --input)" "0"
KIT_NOW=1000 bash "$K" --tick >/dev/null; KIT_NOW=2000 bash "$K" --tick >/dev/null
check "input: same text 1000 seconds later" "$(KIT_NOW=2000 bash "$K" --input)" "1000"
touch "$T/busy"
check "input: a working lead is not stuck" "$(KIT_NOW=3000 bash "$K" --input)" "0"
rm -f "$T/busy"; printf '%s' "other" >>"$T/box"
KIT_NOW=3000 bash "$K" --tick >/dev/null
check "input: new text restarts the clock" "$(KIT_NOW=3500 bash "$K" --input)" "500"
: >"$T/box"; KIT_NOW=4000 bash "$K" --tick >/dev/null
check "input: empty box is 0 and forgotten" "$(KIT_NOW=4000 bash "$K" --input) $(test -e "$S/keeper/input" && echo kept || echo gone)" "0 gone"

# --- a borderless box with a sent line in the transcript above it: the sent line is not input.
cat >"$tmp/fake/tmux" <<'F'
#!/bin/bash
case $1 in
has-session) exit 0 ;;
list-windows) echo "0 0" ;;
capture-pane)
  printf '> an order from Slack\n⏺ Done.\n\n──────────────\n> %s\n──────────────\n  ? for shortcuts\n' "$(cat "$T/box" 2>/dev/null)" ;;
send-keys) shift; shift; shift
  if [[ $1 == -l ]]; then printf '%s' "$2" >>"$T/box"; elif [[ $1 == Enter ]]; then : >"$T/box"; echo Enter >>"$T/enters"; fi ;;
*) exit 1 ;;
esac
F
reset 0
KIT_NOW=1000 bash "$K" --tick >/dev/null
check "input: borderless empty box with a sent line above is 0" "$(KIT_NOW=2000 bash "$K" --input)" "0"
bash "$K" --say "an order from Slack" 2>/dev/null; rc=$?
check "say: line also in the transcript: delivered, exit 0, one Enter" "$rc $(grep -c Enter "$T/enters")" "0 1"
printf '%s' "typed" >"$T/box"; KIT_NOW=1000 bash "$K" --tick >/dev/null
check "input: borderless box with text is read" "$(KIT_NOW=1500 bash "$K" --input)" "500"
finish
