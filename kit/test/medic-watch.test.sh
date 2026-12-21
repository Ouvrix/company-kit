#!/bin/bash
# Tests for bin/medic-watch.sh and MACHINE_ROLE. Run: bash test/medic-watch.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export KIT_CONF=$tmp/kit.conf; mkdir -p "$tmp/repo" "$tmp/state/jobs"
W=$kit_src/bin/medic-watch.sh; S=$tmp/state
t0=1766188800 # 2025-12-20T00:00:00Z
iso() { date -u -d "@$1" +%FT%TZ 2>/dev/null || date -u -r "$1" +%FT%TZ; }

write_conf "$KIT_CONF"
out=$(KIT_NOW=$t0 bash "$W"); rc=$?
check "employee (default): silent, exit 0" "$out|$rc|$(ls "$S/for-director.md" 2>&1 | grep -c 'No such')" "|0|1"
write_conf "$KIT_CONF" MACHINE_ROLE=bogus
out=$(bash "$W" 2>&1); rc=$?
has "bad role is refused" "$out" "MACHINE_ROLE must be employee or always-on"; check "bad role exit 2" "$rc" "2"

write_conf "$KIT_CONF" MACHINE_ROLE=always-on
out=$(KIT_NOW=$t0 bash "$W"); rc=$?
has "always-on, just watched: ok (grace from first watch)" "$out" "ok: medic ran 0 min ago"
echo "$(iso $((t0 + 600))) medic check ok, no model run: ok: every check passed" >"$S/jobs/results.log"
out=$(KIT_NOW=$((t0 + 1500)) bash "$W"); rc=$?
check "medic ran 15 min ago: ok" "$rc" "0"
out=$(KIT_NOW=$((t0 + 600 + 46 * 60)) bash "$W"); rc=$?
has "medic silent 46 min: alert" "$out" "ALERT: medic stopped"; check "alert exit 1" "$rc" "1"
has "alert is on for-director.md" "$(cat "$S/for-director.md")" "ALERT: the medic on this always-on box has not run for 46 minutes"
KIT_NOW=$((t0 + 600 + 60 * 60)) bash "$W" >/dev/null
check "one alert per outage" "$(grep -c ALERT "$S/for-director.md")" "1"
echo "$(iso $((t0 + 600 + 61 * 60))) medic check ok, no model run: ok" >>"$S/jobs/results.log"
out=$(KIT_NOW=$((t0 + 600 + 62 * 60)) bash "$W"); rc=$?
check "medic back: ok and flag cleared" "$rc $(ls "$S/keeper/said-medic-down" 2>&1 | grep -c 'No such')" "0 1"
write_conf "$KIT_CONF" MACHINE_ROLE=employee
echo "$(iso $((t0 - 86400))) medic check ok" >"$S/jobs/results.log"; : >"$S/for-director.md"
KIT_NOW=$((t0 + 86400)) bash "$W"; check "employee: a dead medic writes nothing" "$(wc -c <"$S/for-director.md" | tr -d ' ')" "0"
finish
