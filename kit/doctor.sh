#!/bin/bash
# doctor.sh [--fails]: one screen of pass or fail for every piece of the kit on this machine.
# It writes only <state>/jobs/worker-ok, the time the worker check last passed, and, with --record,
# <state>/doctor-last.
#   doctor.sh          every check, one line each: `ok`, `FAIL` or `note`
#   doctor.sh --fails  only the FAIL lines, or one `ok` line; this is the medic job's check.
#   doctor.sh --fails --record  the same, and also writes <state>/doctor-last: line 1 the epoch seconds,
#                      line 2 the UTC time, line 3 the exit code, then the lines printed. The medic job
#                      runs this under launchd or systemd, where the login keychain is readable. Kit watch
#                      reads that file instead of running doctor over SSH, where `gh` and `claude` can't
#                      read the keychain and report failures the machine doesn't have (#586).
# Both modes run the worker check (9) only when its last pass is over 24 hours old, because that
# check is one real model run. Delete <state>/jobs/worker-ok to run it now.
# Exit 0 when nothing failed, 1 when a check failed.
# Test seams: KIT_CONF, KIT_PLATFORM, KIT_TMUX, KIT_FREE_GB, KIT_WORKER_SECS.
set -uo pipefail
# shellcheck source=lib/common.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/common.sh"
quiet=0; record=0
for a in "$@"; do [[ $a == --fails ]] && quiet=1; [[ $a == --record ]] && record=1; done
if ((record)); then
  # Run this script again without --record, keep what it prints, and write the result file with it.
  # A bare doctor run (a person's, or one over SSH) never writes the file.
  args=(); ((quiet)) && args=(--fails)
  out=$(bash "$0" ${args[@]+"${args[@]}"}); rc=$?
  printf '%s\n' "$out"
  if conf_load 2>/dev/null && [[ -d $STATE_DIR ]]; then
    { date +%s; date -u +%FT%TZ; echo "$rc"; printf '%s\n' "$out"; } >"$STATE_DIR/doctor-last.tmp" &&
      mv "$STATE_DIR/doctor-last.tmp" "$STATE_DIR/doctor-last"
  fi
  exit "$rc"
fi
fails=0
ok() { ((quiet)) || echo "ok    $*"; }
bad() { echo "FAIL  $*"; fails=$((fails + 1)); }
note() { ((quiet)) || echo "note  $*"; }

if ! conf_load 2>/dev/null; then
  bad "kit.conf: $(conf_load 2>&1)"
  exit 1
fi
ok "kit.conf: client $CLIENT_SLUG, lead $LEAD_NAME, Director $DIRECTOR, role $MACHINE_ROLE"
platform=$(kit_platform); tm=${KIT_TMUX:-tmux}; J=$STATE_DIR/jobs
# A person's own computer runs the medic alone (bin/medic.sh): no lead, work list or workers there.
solo=0; [[ -f $STATE_DIR/medic-only ]] && solo=1

# 1. Programs.
tool=""; [[ $WORKLIST_ADAPTER == github ]] && tool=${GH:-gh}
need=("$CLAUDE_BIN" git "$tm" jq); [[ -n $tool ]] && need+=("$tool")
((solo)) && need=("$CLAUDE_BIN" git jq)
for p in "${need[@]}"; do
  if command -v "$p" >/dev/null 2>&1; then ok "program: $p"; else bad "program: $p is not installed or not on the PATH"; fi
done

# 2. The repo and the run-state folder.
if git -C "$REPO_DIR" remote get-url origin >/dev/null 2>&1; then ok "repo: $REPO_DIR is a clone with an origin"
else bad "repo: $REPO_DIR is not a git clone with an origin"; fi
if mkdir -p "$J" 2>/dev/null && [[ -w $STATE_DIR ]]; then ok "run state: $STATE_DIR"; else bad "run state: can't write $STATE_DIR"; fi
gb=$(free_gb "$STATE_DIR"); [[ $gb =~ ^[0-9]+$ ]] || gb=0
if ((gb < 5)); then bad "disk: $gb GB free; jobs are held under 5"
elif ((gb < 15)); then bad "disk: $gb GB free (alarm under 15; jobs are held under 5)"
else ok "disk: $gb GB free"; fi

# 3. The work list.
if ((solo)); then
  if (
    [[ -n $CLAUDE_CONFIG_DIR ]] && export CLAUDE_CONFIG_DIR
    "$CLAUDE_BIN" auth status >/dev/null 2>&1
  ); then ok "sign-in: Claude is signed in"; else bad "sign-in: you are signed out of Claude. Sign in again."; fi
elif open=$("$KIT_DIR/bin/worklist" open-count 2>&1); then ok "work list ($WORKLIST_ADAPTER): $open"
# The adapter's last line only says "can't list"; the reason (an expired sign-in, no network) is above it.
else bad "work list ($WORKLIST_ADAPTER): $(grep -v '^[[:space:]]*$' <<<"$open" | tail -n 3 | tr '\n' ' ' | cut -c1-300)"; fi

# 4. Timers and the keeper's service.
loaded() { # job key, or keeper
  if [[ $platform == macos ]]; then
    if [[ $1 == keeper ]]; then launchctl list "$CLIENT_SLUG.keeper" >/dev/null 2>&1
    else launchctl list "$CLIENT_SLUG.job.$1" >/dev/null 2>&1; fi
  elif [[ $1 == keeper ]]; then systemctl --user is-active "$CLIENT_SLUG-keeper.service" >/dev/null 2>&1
  else systemctl --user is-active "$CLIENT_SLUG-job-$1.timer" >/dev/null 2>&1; fi
}
while IFS= read -r f; do
  key=$(fm key "$f"); [[ -n $key ]] || continue
  read -r _ _ _ _ c5 _ <<<"$(fm schedule "$f") - - - - -"
  [[ $c5 == - ]] && continue
  ((solo)) && [[ $key != medic ]] && continue
  if [[ -f $J/off-$key ]]; then note "job $key: off ($(head -n 1 "$J/off-$key"))"
  elif job_paused "$f"; then note "job $key: paused in its file (enabled: false)"
  elif loaded "$key"; then ok "timer: $key"
  else bad "timer: $key is not installed (bin/install-timers.sh --apply)"; fi
done < <(job_files "$(kit_top)" "$KIT_DIR")
[[ -f $J/off ]] && note "every job is off: $J/off ($(head -n 1 "$J/off"))"
if ((solo)); then :
elif loaded keeper; then ok "keeper: service loaded"; else bad "keeper: service is not installed (bin/install-timers.sh --apply --only keeper)"; fi

# 5. The lead's session.
session=${LEAD_SESSION:-$CLIENT_SLUG-lead}
if ((solo)); then :
elif [[ -f $STATE_DIR/keeper/off ]]; then note "lead: off ($(head -n 1 "$STATE_DIR/keeper/off"))"
elif [[ $("$tm" list-windows -t "=$session" -F '#{window_index} #{pane_dead}' 2>/dev/null | sed -n 's/^0 //p') == 0 ]]; then
  ok "lead: tmux session $session, window 0"
  # A session waiting on a permission prompt looks alive and does nothing.
  screen=$(lead_screen "$tm" "$session")
  if imports_prompt <<<"$screen"; then
    bad "lead: waiting on the external-imports prompt; a person must answer it (tmux attach -t $session)"
  elif grep -qE 'Do you want to proceed|Do you want to make this edit' <<<"$screen"; then
    bad "lead: waiting on a permission prompt; a person must answer it (tmux attach -t $session)"
  fi
else bad "lead: no live window 0 in tmux session $session"; fi

# 6. Workers past their time: any `claude -p` run older than 50 minutes.
while read -r pid etime args; do
  [[ $args == *" -p "* && $args == *claude* ]] || continue
  secs=$(awk -F'[-:]' '{ n = NF; s = $n + $(n-1) * 60; if (n >= 3) s += $(n-2) * 3600; if (n >= 4) s += $(n-3) * 86400; print s }' <<<"$etime")
  ((!solo && secs > 3000)) && bad "worker: claude -p pid $pid has run for $etime"
done < <(ps -axo pid=,etime=,args= 2>/dev/null)

# 7. Each job's last run. --fails (the medic's check) leaves this out: the project manager pass and
# the retro own failed jobs, so these lines would only start the medic's model for nothing.
# On 2026-12-18/19 they started it 66 times on the same two Mail failures.
if ((!quiet)); then
  if out=$("$KIT_DIR/bin/failed-jobs.sh" 2>&1); then ok "jobs: no job's last run failed"
  else while IFS= read -r line; do [[ $line == job\ * && $line != *" waiting on a person: "* ]] && bad "$line"; done <<<"$out"; fi
  while IFS= read -r line; do [[ $line == job\ *" waiting on a person: "* ]] && note "$line"; done <<<"$out"
fi

# 8. Will it come back after a restart?
if ((solo)); then note "boot: the medic starts when this user logs in."
elif [[ $platform == linux ]]; then
  if [[ $(loginctl show-user "$(id -un)" -p Linger 2>/dev/null) == Linger=yes ]]; then ok "boot: lingering is on, so timers run with nobody logged in"
  else bad "boot: lingering is off; run \`loginctl enable-linger $(id -un)\`"; fi
  grep -qi microsoft /proc/version 2>/dev/null &&
    note "boot: this is WSL. Check that the distro starts when Windows boots and that /etc/wsl.conf has systemd=true under [boot]."
else
  note "boot: macOS loads these agents when this user logs in. Turn on automatic login, or log in after every restart."
fi
note "boot test: restart the machine, wait two minutes, then run this again. The lead and every timer must show ok with nobody touching the machine."

# 8b. The machine's heartbeat to the Board (fleet-page S6.1.4), only when kit.conf gives a token source.
if [[ -n $BOARD_URL && ( -n $MACHINE_TOKEN_FILE || -n $MACHINE_TOKEN_CMD ) ]]; then
  last=0; [[ -f $STATE_DIR/heartbeat-ok ]] && last=$(date -u -d "$(head -n 1 "$STATE_DIR/heartbeat-ok")" +%s 2>/dev/null || date -u -j -f %FT%TZ "$(head -n 1 "$STATE_DIR/heartbeat-ok")" +%s 2>/dev/null || echo 0)
  if (($(date +%s) - last < 1800)); then ok "heartbeat: reached the Board within 30 minutes"
  else bad "heartbeat: the Board has not heard from this machine in 30 minutes ($(grep -vE '^[^ ]+ (ok|fail): job-(start|end) ' "$STATE_DIR/logs/heartbeat.log" 2>/dev/null | tail -n 1 | cut -d" " -f2- | cut -c1-120))"; fi
fi

# 8d. Nothing depends on a retired name (#596). kit.conf's RETIRED_NAME is an organisation or product
# this machine must no longer run from. A kit path, a systemd unit, a LaunchAgent or a crontab line
# that names its dot folder (.name), a repo of its own (name/repo), a clone (name-repo) or a folder
# called just that (/name) is a FAIL. The name must start there, so notname-tools doesn't count, and
# neither does a web address on its domain (app.name.com). Commented-out lines don't count. Empty means no check.
# Test seams: KIT_UNIT_DIRS (colon-separated unit folders), KIT_CRONTAB_FILE (stands in for `crontab -l`).
if [[ -n $RETIRED_NAME ]]; then
  old="(^|[^A-Za-z0-9_])[.]$RETIRED_NAME($|[^A-Za-z0-9_])"   # .name
  old+="|(^|[^A-Za-z0-9_.-])${RETIRED_NAME}[/-]"              # name/repo, name-repo
  old+="|/$RETIRED_NAME($|[[:space:]\"'<:;&|)])"              # a path that ends in name
  found=0
  names_old() { grep -vE '^[[:space:]]*[#;]' | grep -iE "$old" >/dev/null; } # reads stdin
  for v in REPO_DIR LEAD_DIR STATE_DIR CLAUDE_CONFIG_DIR CLAUDE_CONFIG_DIR_BACKUP; do
    names_old <<<"${!v:-}/" && { bad "retired: $v is ${!v}, which depends on $RETIRED_NAME"; found=1; }
  done
  IFS=: read -r -a udirs <<<"${KIT_UNIT_DIRS:-$HOME/.config/systemd/user:$HOME/Library/LaunchAgents}"
  for d in "${udirs[@]}"; do
    [[ -d $d ]] || continue
    # Linked units are symlinks, so those are read too; .wants and .requires only repeat them.
    while IFS= read -r f; do
      names_old 2>/dev/null <"$f" && { bad "retired: $f depends on $RETIRED_NAME"; found=1; }
    done < <(find "$d" \( -type f -o -type l \) ! -path '*.wants/*' ! -path '*.requires/*' 2>/dev/null)
  done
  if [[ -n ${KIT_CRONTAB_FILE:-} ]]; then cron=$(cat "$KIT_CRONTAB_FILE" 2>/dev/null); else cron=$(crontab -l 2>/dev/null); fi
  names_old <<<"$cron" && { bad "retired: a crontab line depends on $RETIRED_NAME"; found=1; }
  ((found)) || ok "retired: no kit path, unit or crontab line depends on $RETIRED_NAME"
fi

# 8c. Timers follow main (S11.4): the last line of bin/timers-sync.sh's log must not be a failure.
if [[ -f $STATE_DIR/logs/timers-sync.log ]] && [[ $(tail -n 1 "$STATE_DIR/logs/timers-sync.log") == *" fail: "* ]]; then
  bad "timers-sync: $(tail -n 1 "$STATE_DIR/logs/timers-sync.log" | cut -d' ' -f2- | cut -c1-140)"
fi

# 9. The worker path, end to end (#464 fixes 16 and 18). The lead loop counts on starting workers,
# and a path that has never been proven can fail for weeks unseen. This starts one real worker the
# way the lead does, with bin/workers.sh, on a one-line task, and passes only when its answer comes back.
# It runs on MODEL_ROUTINE (it proves the path, not the model) and counts against the daily cap (#472).
stamp=$J/worker-ok; last_ok=0
[[ -f $stamp ]] && read -r last_ok _ <"$stamp"; [[ $last_ok =~ ^[0-9]+$ ]] || last_ok=0
if ((solo)); then :
elif (($(date +%s) - last_ok < 86400)); then
  ok "worker: passed at $(cut -d' ' -f2 "$stamp"), under 24 hours ago; delete $stamp to check again now"
elif ! command -v "$CLAUDE_BIN" >/dev/null 2>&1; then bad "worker: can't start one, $CLAUDE_BIN is not installed"
else
  word=kit$$$(date +%s); wb=$STATE_DIR/workers/doctor-check.brief; mkdir -p "$STATE_DIR/workers"
  echo "Doctor check of the worker path. Use no tools. Reply with exactly the word $word-done and nothing else." >"$wb"
  if ! werr=$("$KIT_DIR/bin/workers.sh" start doctor-check "$wb" routine 2>&1 >/dev/null); then
    # At MAX_WORKERS the lead is using every slot: the path works, so this is no FAIL, and a FAIL
    # here would start a medic model run every 15 minutes in busy hours. The check runs next time.
    case $werr in
    *"refused: "*" workers running, the most is "*) note "worker: not checked, the lead has every worker slot in use ($werr)" ;;
    # The day's cap is reached: no model may start, this check included (#472). It runs tomorrow.
    *"refused: usage cap"*) note "worker: not checked today, $(sed -n 's/.*refused: //p' <<<"$werr" | head -n 1)" ;;
    *) bad "worker: can't start one: $werr" ;;
    esac
  else
    waited=0; limit=${KIT_WORKER_SECS:-180}
    while [[ $("$KIT_DIR/bin/workers.sh" show doctor-check | head -n 1) == running ]] && ((waited < limit)); do
      sleep 1; waited=$((waited + 1))
    done
    wlog=$STATE_DIR/workers/doctor-check.log
    if [[ $("$KIT_DIR/bin/workers.sh" show doctor-check | head -n 1) == running ]]; then
      read -r wpid _ <"$STATE_DIR/workers/doctor-check.pid"; kill "$wpid" 2>/dev/null
      bad "worker: no result within ${limit}s"
    elif ! grep -q "$word-done" "$wlog" 2>/dev/null; then
      bad "worker: a worker started but its result never came back: $(tail -n 1 "$wlog" 2>/dev/null | cut -c1-160)"
    else ok "worker: one worker started and reported back in ${waited}s"; printf '%s %s\n' "$(date +%s)" "$(now_iso)" >"$stamp"; fi
  fi
  rm -f "$wb"
fi

if ((quiet && fails == 0)); then echo "ok: every check passed, $gb GB free"; fi
((fails == 0))
