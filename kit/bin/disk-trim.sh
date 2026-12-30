#!/bin/bash
# bin/disk-trim.sh: the medic job runs this before doctor.sh (#419). Under 15 GB free with Colima
# running, it returns the Docker VM's freed blocks to the machine (`colima ssh -- sudo fstrim -av`),
# at most once an hour: the VM's disk file grows back within hours. Each trim logs its before and
# after figures to <state>/logs/disk-trim.log. Prints nothing, because doctor.sh judges the disk.
# Each colima call has a time limit (status 30 s, fstrim 5 min), because a hung one would hold the
# medic's lock and stop the heartbeat and doctor.sh. A call that runs out exits 124 and is logged.
# Test seams: KIT_CONF, KIT_COLIMA_TIMEOUT (seconds, for both calls).
set -uo pipefail
# shellcheck source=../lib/common.sh
. "$(cd "$(dirname "$0")" && pwd -P)/../lib/common.sh"
conf_load >/dev/null 2>&1 || exit 0 # doctor.sh reports a bad kit.conf

# limited <seconds> <command>...: the command in its own process group, killed whole when the time is
# up, so what colima starts (limactl, ssh) goes too. KILL, because a Go program ignores SIGALRM.
limited() {
  perl -e '$t = shift; $p = fork // exit 125; if (!$p) { setpgrp; exec @ARGV; exit 127 }
    $SIG{ALRM} = sub { kill "KILL", -$p; exit 124 }; alarm $t; waitpid $p, 0;
    exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' "${KIT_COLIMA_TIMEOUT:-$1}" "${@:2}"
}

before=$(free_gb "$STATE_DIR"); [[ $before =~ ^[0-9]+$ ]] || exit 0
((before < 15)) || exit 0
command -v colima >/dev/null 2>&1 || exit 0
L=$STATE_DIR/logs
limited 30 colima status >/dev/null 2>&1; rc=$?
((rc == 124)) && mkdir -p "$L" && echo "$(date -u +%FT%TZ) colima status timed out: no trim, $before GB free" >>"$L/disk-trim.log"
((rc == 0)) || exit 0
mkdir -p "$L" || exit 0
now=$(date +%s); last=$(cat "$L/disk-trim.at" 2>/dev/null); [[ $last =~ ^[0-9]+$ ]] || last=0
((now - last >= 3600)) || exit 0
echo "$now" >"$L/disk-trim.at"
limited 300 colima ssh -- sudo fstrim -av >/dev/null 2>&1; rc=$?
echo "$(date -u +%FT%TZ) colima fstrim exit $rc: $before GB free before, $(free_gb "$STATE_DIR") GB after" >>"$L/disk-trim.log"
