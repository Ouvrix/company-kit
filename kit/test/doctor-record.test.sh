#!/bin/bash
# Tests for doctor.sh --record: the medic's run writes <state>/doctor-last, a bare run does not (#586).
# Run: bash test/doctor-record.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export KIT_CONF=$tmp/kit.conf; mkdir -p "$tmp/repo" "$tmp/fake"
ST=$tmp/state; D=$kit_src/doctor.sh
write_conf "$KIT_CONF"; mkdir -p "$ST/jobs"
printf '%s x\n' "$(date +%s)" >"$ST/jobs/worker-ok"   # the worker check starts no model
export KIT_TMUX=true GH=$tmp/fake/none KIT_PLATFORM=linux

KIT_FREE_GB=3 bash "$D" --fails >/dev/null
check "a bare run writes no result file" "$([[ -e $ST/doctor-last ]] && echo yes || echo no)" "no"

before=$(date +%s)
out=$(KIT_FREE_GB=3 bash "$D" --fails --record); rc=$?
check "--record keeps the exit code" "$rc" "1"
has "--record still prints the FAIL" "$out" "FAIL  disk: 3 GB free"
f=$ST/doctor-last
check "line 1 is epoch seconds, now" "$(( $(sed -n 1p "$f") >= before ))" "1"
has "line 2 is a UTC time" "$(sed -n 2p "$f")" "Z"
check "line 3 is the exit code" "$(sed -n 3p "$f")" "1"
has "the rest is the lines printed" "$(sed -n '4,$p' "$f")" "FAIL  disk: 3 GB free"
check "no temp file left" "$([[ -e $f.tmp ]] && echo yes || echo no)" "no"

KIT_FREE_GB=3 bash "$D" --fails >/dev/null
check "a bare run later leaves the result alone" "$(sed -n 3p "$f")" "1"
finish
