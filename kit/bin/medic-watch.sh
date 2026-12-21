#!/bin/bash
# medic-watch.sh: on the always-on box, alert loud when the medic has stopped running.
#   MACHINE_ROLE=employee   does nothing: an employee machine heals quietly, and a stopped medic is
#                           caught by the next `doctor.sh` and the lead's own checks.
#   MACHINE_ROLE=always-on  the medic job writes a line to <state>/jobs/results.log on every run
#                           (every 15 minutes). If the newest one is over MEDIC_STALE_MIN minutes old
#                           (default 45, three missed runs), this writes one ALERT line to
#                           <state>/for-director.md and the keeper log, once per outage, and exits 1.
# The keeper calls it on every check, because the keeper is a separate service from the medic's timer.
# Test seams: KIT_CONF, KIT_NOW (epoch seconds), MEDIC_STALE_MIN.
set -uo pipefail
# shellcheck source=../lib/common.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/common.sh"
conf_load || exit 2
[[ $MACHINE_ROLE == always-on ]] || exit 0
now=${KIT_NOW:-$(date +%s)}; stale=$(( ${MEDIC_STALE_MIN:-45} * 60 ))
w=$STATE_DIR/keeper; mkdir -p "$w" "$STATE_DIR/logs"
[[ -f $w/medic-watch-since ]] || echo "$now" >"$w/medic-watch-since"
# The newest medic line in the results log, as epoch seconds (UTC stamp at the line's start).
last=$(grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z medic ' "$STATE_DIR/jobs/results.log" 2>/dev/null | tail -n 1 | cut -d' ' -f1)
t=0
if [[ -n $last ]]; then
  t=$(date -u -d "$last" +%s 2>/dev/null || date -u -j -f %FT%TZ "$last" +%s 2>/dev/null || echo 0)
fi
since=$(cat "$w/medic-watch-since"); ((since > t)) && t=$since
age=$((now - t))
if ((age > stale)); then
  if [[ ! -e $w/said-medic-down ]]; then
    line="ALERT: the medic on this always-on box has not run for $((age / 60)) minutes (it runs every 15). Check bin/install-timers.sh --apply and ./doctor.sh."
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M %Z')" "$line" >>"$STATE_DIR/for-director.md"
    printf '%s medic-watch: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')" "$line" >>"$STATE_DIR/logs/keeper.log"
    : >"$w/said-medic-down"
  fi
  echo "ALERT: medic stopped ($((age / 60)) min)"; exit 1
fi
rm -f "$w/said-medic-down"; echo "ok: medic ran $((age / 60)) min ago"
