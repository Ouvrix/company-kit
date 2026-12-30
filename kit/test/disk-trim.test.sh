#!/bin/bash
# test/disk-trim.test.sh: the medic's Colima trim (#419), with a fake colima. No real disk is trimmed.
here=$(cd "$(dirname "$0")" && pwd -P)
# shellcheck source=test/helpers.sh
. "$here/helpers.sh"
export KIT_CONF=$tmp/kit.conf; write_conf "$KIT_CONF"
log=$tmp/state/logs/disk-trim.log
mkdir -p "$tmp/fake" "$tmp/state"
cat >"$tmp/fake/colima" <<C
#!/bin/sh
[ "\$1" = status ] && exit \${COLIMA_DOWN:-0}
echo "\$*" >>"$tmp/calls"
C
chmod +x "$tmp/fake/colima"
trim() { PATH="$tmp/fake:$PATH" bash "$kit_src/bin/disk-trim.sh"; }
calls() { if [[ -f $tmp/calls ]]; then wc -l <"$tmp/calls" | tr -d " "; fi; }

out=$(KIT_FREE_GB=20 trim); check "enough room: no trim" "$(calls)" ""
COLIMA_DOWN=1 KIT_FREE_GB=8 trim; check "Colima stopped: no trim" "$(calls)" ""
out=$(KIT_FREE_GB=8 trim); rc=$?
check "low disk: trims once" "$(calls)" 1
check "prints nothing" "$out" ""
check "exit 0" "$rc" 0
has "runs fstrim in the VM" "$(cat "$tmp/calls")" "ssh -- sudo fstrim -av"
has "logs before and after" "$(cat "$log")" "colima fstrim exit 0: 8 GB free before, 8 GB after"
KIT_FREE_GB=8 trim; check "within the hour: no second trim" "$(calls)" 1
echo $(($(date +%s) - 3601)) >"$tmp/state/logs/disk-trim.at"
KIT_FREE_GB=8 trim; check "an hour later: trims again" "$(calls)" 2
# A hung colima is stopped at the limit, child processes included, and the log says so.
hang() { # <subcommand that hangs>
  cat >"$tmp/fake/colima" <<C
#!/bin/sh
[ "\$1" = $1 ] || exit 0
trap '' TERM ALRM
sleep 30 & echo \$! >"$tmp/child"
wait
C
  rm -f "$tmp/state/logs/disk-trim.at" "$tmp/child"
}
for sub in status ssh; do
  hang $sub; start=$SECONDS
  KIT_COLIMA_TIMEOUT=1 KIT_FREE_GB=8 trim; rc=$?
  check "hung $sub: exit 0" "$rc" 0
  check "hung $sub: stopped at the limit" "$((SECONDS - start < 10))" 1
  sleep 1
  check "hung $sub: its child is gone" "$(kill -0 "$(cat "$tmp/child")" 2>/dev/null && echo alive)" ""
done
has "hung status is logged" "$(cat "$log")" "colima status timed out: no trim, 8 GB free"
has "hung fstrim is logged" "$(cat "$log")" "colima fstrim exit 124"
if ((own_jobs)); then echo "skip: this company has its own jobs"; else
  has "the medic job runs it before doctor" "$(cat "$agents_src/medic/jobs/medic/CONTEXT.md")" "bin/disk-trim.sh; ./doctor.sh --fails"
fi
finish
