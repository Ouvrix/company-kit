#!/bin/bash
# medic.sh start | status | off "<name>" "<reason>": a person turns the Medic on their own computer
# on, asks about it, or turns it off (one-folder-every-agent S6.5). The medic-switch skill runs it.
# start installs the medic's timer and nothing else. On an employee computer it also writes
# <state>/medic-only, so install-timers.sh never adds the lead or other jobs there, and doctor.sh
# checks only what that computer runs. No model starts here.
# Test seams: KIT_CONF, KIT_PLATFORM, KIT_UNAME, KIT_NOW (epoch seconds).
set -uo pipefail
# shellcheck source=../lib/common.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/common.sh"
cannot() { echo "Could not turn the Medic on: $*"; exit 1; }
cmd=${1:-}
case $cmd in start | status | off) ;; *) echo 'usage: medic.sh start | status | off "<name>" "<reason>"' >&2; exit 2 ;; esac
case ${KIT_UNAME:-$(uname -s)} in Darwin | Linux) ;; *) cannot "it does not run on Windows yet." ;; esac
err=$(conf_load 2>&1) || cannot "$err"
conf_load
J=$STATE_DIR/jobs; mkdir -p "$J" "$STATE_DIR/logs" || cannot "can't write $STATE_DIR"
platform=$(kit_platform); now=${KIT_NOW:-$(date +%s)}
loaded() {
  if [[ $platform == macos ]]; then launchctl list "$CLIENT_SLUG.job.medic" >/dev/null 2>&1
  else systemctl --user is-active "$CLIENT_SLUG-job-medic.timer" >/dev/null 2>&1; fi
}
# The timer starts every 5 minutes, on the 5s.
next_check() { local t=$(((now / 300 + 1) * 300)); date -d "@$t" +%H:%M 2>/dev/null || date -r "$t" +%H:%M; }
# The doctor's FAIL lines, or nothing.
needs() { "$KIT_DIR/doctor.sh" --fails 2>/dev/null | grep '^FAIL'; }
report_needs() {
  local f; f=$(needs)
  if [[ -n $f ]]; then echo "Needs you:"; echo "$f"; else echo "Nothing is waiting for you."; fi
}

if [[ $cmd == off ]]; then
  [[ -n ${2:-} && -n ${3:-} ]] || { echo "Say your name and why, then I can turn the Medic off." >&2; exit 2; }
  printf '%s: %s (%s)\n' "$2" "$3" "$(now_iso)" >"$J/off-medic" || exit 1
  echo "Medic is off. Recorded: $(cat "$J/off-medic")"
  exit 0
fi

if [[ $cmd == status ]]; then
  for f in "$J/off" "$J/off-medic"; do
    [[ -f $f ]] && { echo "Medic is off. $(head -n 1 "$f")"; exit 0; }
  done
  loaded || { echo "Medic is not on. Say: Start my computer's Medic"; exit 1; }
  last=$(grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z medic ' "$J/results.log" 2>/dev/null | tail -n 1 | cut -d' ' -f1)
  if [[ -n $last ]]; then
    t=$(date -u -d "$last" +%s 2>/dev/null || date -u -j -f %FT%TZ "$last" +%s)
    echo "Medic is on. Last check: $(((now - t) / 60)) minutes ago. Next check: $(next_check)."
  else echo "Medic is on. No check yet. Next check: $(next_check)."; fi
  report_needs
  exit 0
fi

[[ -f $J/off ]] && cannot "every job on this computer was turned off: $(head -n 1 "$J/off")"
# kit.conf holds the always-on box's claude path; this computer may keep its own.
if ! command -v "$CLAUDE_BIN" >/dev/null 2>&1; then
  found=$(command -v claude) || cannot "Claude Code is not installed on this computer."
  printf '\nCLAUDE_BIN=%s\n' "$found" >>"$KIT_CONF.local"; CLAUDE_BIN=$found
fi
# A computer where nobody installed the kit's timers runs the medic alone. The committed kit.conf
# holds the always-on box's role, so only this computer's own kit.conf.local can say it is that box.
if [[ ! -f $STATE_DIR/installed && $(grep '^MACHINE_ROLE=' "$KIT_CONF.local" 2>/dev/null | tail -n 1) != MACHINE_ROLE=always-on ]]; then
  : >"$STATE_DIR/medic-only"
fi
out=$("$KIT_DIR/bin/install-timers.sh" --apply --only medic 2>&1) || cannot "$(tail -n 3 <<<"$out")"
loaded || cannot "its timer did not load. $(tail -n 3 <<<"$out")"
rm -f "$J/off-medic"
# One run with no model: it reads the job from the main branch and runs its check.
out=$("$KIT_DIR/bin/run-job.sh" medic --dry 2>&1) || cannot "its first check did not run. $(tail -n 1 "$J/results.log" 2>/dev/null)"
echo "Medic is on. Checked just now. Next check: $(next_check)."
report_needs
