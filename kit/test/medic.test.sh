#!/bin/bash
# Tests for bin/medic.sh (start, status, off) on a person's own computer, with fake claude and
# launchctl. Run: bash test/medic.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
command -v jq >/dev/null || { echo "skip: no jq"; finish; exit 0; }
export HOME=$tmp/home KIT_PLATFORM=macos KIT_UNAME=Darwin KIT_FREE_GB=100 KIT_CONF=$tmp/repo/kit/kit.conf
mkdir -p "$HOME" "$tmp/fake"
# shellcheck disable=SC2016 # the fake claude expands its own $1
printf '#!/bin/bash\n[[ $1 == auth ]] && exit "${FAKE_AUTH:-0}"\nexit 0\n' >"$tmp/fake/claude"
# launchctl: bootstrap remembers the label, list answers for a remembered one.
cat >"$tmp/fake/launchctl" <<F
#!/bin/bash
case \$1 in
bootstrap) basename "\$3" .plist >>"$tmp/loaded" ;;
list) grep -qxF "\$2" "$tmp/loaded" ;;
esac
F
chmod +x "$tmp/fake/"*; export PATH=$tmp/fake:$PATH

# A company repo: the kit, the medic job and one other job, with an origin to read the job from.
git init -q --bare -b main "$tmp/origin.git"
git init -q -b main "$tmp/repo"; git -C "$tmp/repo" remote add origin "$tmp/origin.git"
cp -R "$kit_src" "$tmp/repo/kit"; rm -f "$tmp/repo/kit/kit.conf" "$tmp/repo/kit/kit.conf.local"
job_at "$tmp/repo" medic medic 'schedule: "*/5 * * * *"' 'check: "./doctor.sh --fails"'
job_at "$tmp/repo" lead pm-pass 'schedule: "0 8 * * *"'
write_conf "$KIT_CONF"
git -C "$tmp/repo" add -A; git -C "$tmp/repo" -c user.name=t -c user.email=t@t commit -qm x
git -C "$tmp/repo" push -q origin main
M=$tmp/repo/kit/bin/medic.sh ST=$tmp/state

out=$(bash "$M" status 2>&1)
has "status before start says it is not on" "$out" "Medic is not on"
out=$(bash "$M" start 2>&1); rc=$?
check "start: exit 0" "$rc" "0"
has "start: on and checked" "$out" "Medic is on. Checked just now. Next check: "
has "start: nothing waiting on a healthy computer" "$out" "Nothing is waiting for you."
check "start: only the medic timer" "$(ls "$HOME/Library/LaunchAgents")" "acme.job.medic.plist"

out=$(bash "$tmp/repo/kit/bin/install-timers.sh" --apply 2>&1)
has "a later --apply says the computer is medic-only" "$out" "medic-only computer"
check "  and still adds no other job or keeper" "$(ls "$HOME/Library/LaunchAgents")" "acme.job.medic.plist"

out=$(bash "$M" status 2>&1)
has "status: on, with the last check" "$out" "Medic is on. Last check: 0 minutes ago."
out=$(FAKE_AUTH=1 bash "$M" status 2>&1)
has "status: signed out needs the person" "$out" "you are signed out of Claude"
hasnt "  and no lead or keeper failure" "$out" "keeper"

out=$(bash "$M" off 2>&1); rc=$?
check "off with no name is refused" "$rc" "2"
out=$(bash "$M" off "Marie Tremblay" "on leave" 2>&1)
has "off records who and why" "$out" "Marie Tremblay: on leave"
has "status says it is off" "$(bash "$M" status 2>&1)" "Medic is off. Marie Tremblay: on leave"
bash "$M" start >/dev/null 2>&1
check "start turns it on again" "$([[ -e $ST/jobs/off-medic ]] && echo off || echo on)" "on"

# The committed kit.conf holds the always-on box's role and heartbeat token. An employee's clone
# inherits both, and must still get the medic alone.
rm -rf "$ST" "$HOME/Library/LaunchAgents" "$tmp/loaded"
printf 'MACHINE_ROLE=always-on\nBOARD_URL=https://board.invalid\nMACHINE_TOKEN_FILE=%s\n' "$tmp/no-token" >>"$KIT_CONF"
out=$(bash "$M" start 2>&1); rc=$?
check "always-on in kit.conf: start exit 0" "$rc" "0"
check "  writes medic-only" "$([[ -f $ST/medic-only ]] && echo yes || echo no)" "yes"
has "  nothing waiting: no lead, keeper or heartbeat FAIL" "$out" "Nothing is waiting for you."
check "  sends no heartbeat as the box" "$([[ -e $ST/logs/heartbeat.log ]] && echo sent || echo none)" "none"
bash "$tmp/repo/kit/bin/install-timers.sh" --apply >/dev/null 2>&1
check "  a later --apply adds no other job or keeper" "$(ls "$HOME/Library/LaunchAgents")" "acme.job.medic.plist"

# The box says so in its own kit.conf.local, and keeps its role.
rm -rf "$ST" "$HOME/Library/LaunchAgents" "$tmp/loaded"
echo 'MACHINE_ROLE=always-on' >>"$KIT_CONF.local"
bash "$M" start >/dev/null 2>&1
check "always-on in kit.conf.local: not medic-only" "$([[ -f $ST/medic-only ]] && echo yes || echo no)" "no"
rm -f "$KIT_CONF.local"

out=$(KIT_UNAME=MINGW64_NT bash "$M" start 2>&1); rc=$?
check "Windows: exit 1" "$rc" "1"
has "Windows: says it could not" "$out" "Could not turn the Medic on: it does not run on Windows yet."
finish
