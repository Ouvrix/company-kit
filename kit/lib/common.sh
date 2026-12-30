#!/bin/bash
# lib/common.sh: shared by every kit script. Sourced, never run.
# It finds the kit folder, reads kit.conf as text and adds the folders a timer's PATH lacks.
# Runs on macOS bash 3.2 and Ubuntu bash 5: no associative arrays, no mapfile.

KIT_DIR=${KIT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)}
KIT_CONF=${KIT_CONF:-$KIT_DIR/kit.conf}
export KIT_CONF
# A timer starts with a short PATH. These are added after the caller's own, so the caller wins.
export PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

# conf_load: set one shell variable per kit.conf key. Returns 2 with one line on stderr when the
# file is missing, holds an unknown key, or a value could break out of a command or a unit file.
# That line names every unknown key of both files. It never repeats a value: a line that isn't
# NAME=value, such as a pasted token, is named by its line number, because the line is shown and logged.
# shellcheck disable=SC2034 # the scripts that source this file read these variables
conf_load() {
  local line key val n here why="" unknown=""
  CLIENT_SLUG="" LEAD_NAME="" DIRECTOR="" REPO_DIR="" BRANCH=main LEAD_DIR="" STATE_DIR=$HOME/.coworker
  TIMEZONE=America/Toronto CLAUDE_BIN=claude CLAUDE_CONFIG_DIR="" CLAUDE_CONFIG_DIR_BACKUP=""
  MODEL_ROUTINE=sonnet MODEL_HEAVY=opus MODEL_LEAD=opus LEAD_PERMISSION_MODE=acceptEdits
  ALLOWED_TOOLS="Bash Read Edit Write Grep Glob WebFetch" DENIED_TOOLS=""
  MAX_MODEL_RUNS_PER_DAY=60 MAX_WORKERS=4 WORKER_TIMEOUT=90m MONEY_JOB=""
  WORKLIST_ADAPTER=github GH=${GH:-} GITHUB_REPO="" LITETRACKER_PROJECT="" TRELLO_BOARD="" BOARD_URL="" TEAMS="" ASK_DAYS=3
  LITETRACKER_TOKEN_FILE="" LITETRACKER_TOKEN_CMD="" CLOSE_STOPS_AT=accepted
  MACHINE_KEY="" MACHINE_TOKEN_FILE="" MACHINE_TOKEN_CMD="" HONCHO_WORKSPACE="" HONCHO_KEY_FILE=""
  RETIRED_NAME="" SYNC_FOLDERS=""
  MACHINE_ROLE=employee LEAD_SESSION="" LEAD_EXTRA_ARGS="" LEAD_START_PROMPT_FILE="" LEAD_REMOTE_NAME="" LEAD_PROMPT="" LEAD_ENV_FILE="" LEAD_PATH=""
  [[ -r $KIT_CONF ]] || { echo "kit: no $KIT_CONF. Copy kit.conf.example to kit.conf and fill it in." >&2; return 2; }
  local conf
  # kit.conf.local is this machine's own file, untracked, read after kit.conf so it wins: MACHINE_KEY,
  # MACHINE_ROLE and the Claude paths (S11.3). The file may be absent.
  for conf in "$KIT_CONF" "$KIT_CONF.local"; do
  # A medic-only computer (bin/medic.sh) is not the box: it takes no role or heartbeat token from
  # the committed kit.conf, only from its own kit.conf.local.
  [[ $conf == "$KIT_CONF.local" && -f $STATE_DIR/medic-only ]] &&
    MACHINE_ROLE=employee MACHINE_TOKEN_FILE="" MACHINE_TOKEN_CMD=""
  [[ -r $conf ]] || continue
  n=0 here=""
  while IFS= read -r line || [[ -n $line ]]; do
    n=$((n + 1))
    case $line in '' | '#'*) continue ;; esac
    key=${line%%=*}; val=${line#*=}
    case $key in
    CLIENT_SLUG | LEAD_NAME | DIRECTOR | REPO_DIR | BRANCH | LEAD_DIR | STATE_DIR | TIMEZONE | CLAUDE_BIN | \
      CLAUDE_CONFIG_DIR | CLAUDE_CONFIG_DIR_BACKUP | MODEL_ROUTINE | MODEL_HEAVY | MODEL_LEAD | LEAD_PERMISSION_MODE | ALLOWED_TOOLS | DENIED_TOOLS | \
      MAX_MODEL_RUNS_PER_DAY | MAX_WORKERS | WORKER_TIMEOUT | MONEY_JOB | WORKLIST_ADAPTER | GH | GITHUB_REPO | LITETRACKER_PROJECT | \
      TRELLO_BOARD | BOARD_URL | TEAMS | ASK_DAYS | LITETRACKER_TOKEN_FILE | LITETRACKER_TOKEN_CMD | CLOSE_STOPS_AT | \
      MACHINE_KEY | MACHINE_TOKEN_FILE | MACHINE_TOKEN_CMD | HONCHO_WORKSPACE | HONCHO_KEY_FILE | RETIRED_NAME | SYNC_FOLDERS | \
      MACHINE_ROLE | LEAD_SESSION | LEAD_EXTRA_ARGS | LEAD_START_PROMPT_FILE | LEAD_REMOTE_NAME | \
      LEAD_PROMPT | LEAD_ENV_FILE | LEAD_PATH)
      case $val in *[\'\"\`\$\\]*) why=${why:-"$key in $conf holds a quote, backtick, dollar sign or backslash"}; continue ;; esac
      # shellcheck disable=SC2088 # a literal ~/ from the file, expanded by hand
      case $val in "~/"*) val=$HOME/${val#\~/} ;; "~") val=$HOME ;; esac
      printf -v "$key" '%s' "$val" ;;
    *)
      # A token can end in = or ==, so the text before = is a name only in capitals with a value after it.
      if [[ $line != *=* || -z ${val//=/} || $key == *[![:upper:][:digit:]_]* || -z $key ]]; then key="line $n"; fi
      here=$here${here:+, }$key ;;
    esac
  done <"$conf"
  [[ -z $here ]] || unknown="$unknown${unknown:+; }$conf: $here"
  done
  [[ -z $unknown ]] || { echo "kit: unknown line in $unknown" >&2; return 2; }
  [[ -z $why ]] || { echo "kit: $why" >&2; return 2; }
  [[ $CLIENT_SLUG =~ ^[a-z][a-z0-9-]*$ ]] || { echo "kit: CLIENT_SLUG must be lower-case letters, digits and hyphens" >&2; return 2; }
  [[ $WORKLIST_ADAPTER =~ ^[a-z][a-z0-9-]*$ ]] || { echo "kit: WORKLIST_ADAPTER must name a file in adapters/" >&2; return 2; }
  [[ $MAX_MODEL_RUNS_PER_DAY =~ ^[0-9]+$ && $MAX_WORKERS =~ ^[0-9]+$ && $ASK_DAYS =~ ^[0-9]+$ ]] ||
    { echo "kit: MAX_MODEL_RUNS_PER_DAY, MAX_WORKERS and ASK_DAYS must be whole numbers" >&2; return 2; }
  [[ $WORKER_TIMEOUT =~ ^[1-9][0-9]*m?$ ]] || { echo "kit: WORKER_TIMEOUT must be whole minutes, such as 90m" >&2; return 2; }
  [[ $CLOSE_STOPS_AT == accepted || $CLOSE_STOPS_AT == delivered ]] || { echo "kit: CLOSE_STOPS_AT must be accepted or delivered" >&2; return 2; }
  [[ $MACHINE_ROLE == employee || $MACHINE_ROLE == always-on ]] || { echo "kit: MACHINE_ROLE must be employee or always-on" >&2; return 2; }
  [[ -z $LEAD_SESSION || $LEAD_SESSION =~ ^[A-Za-z0-9_-]+$ ]] || { echo "kit: LEAD_SESSION must be letters, digits, - and _" >&2; return 2; }
  [[ $RETIRED_NAME =~ ^[A-Za-z0-9_-]*$ ]] || { echo "kit: RETIRED_NAME must be letters, digits, - and _" >&2; return 2; }
  [[ -n $REPO_DIR ]] || { echo "kit: REPO_DIR is empty in $KIT_CONF" >&2; return 2; }
  [[ -n $LEAD_DIR ]] || LEAD_DIR=$REPO_DIR
  [[ -n $GH ]] && export GH # the github adapter and the doctor run this program in place of plain gh
  export GITHUB_REPO LITETRACKER_PROJECT LITETRACKER_TOKEN_FILE LITETRACKER_TOKEN_CMD TRELLO_BOARD BOARD_URL TIMEZONE
}

# seat_dir <primary|backup>: the Claude sign-in folder of that seat ("" is Claude's default).
seat_dir() { if [[ $1 == backup ]]; then printf '%s\n' "$CLAUDE_CONFIG_DIR_BACKUP"; else printf '%s\n' "$CLAUDE_CONFIG_DIR"; fi; }
# job_seat <key>: primary or backup. `bin/seats.sh move` writes <state>/jobs/seat-<key>; with no
# file, or a backup that kit.conf no longer names, the job runs on the primary seat (#600).
job_seat() {
  local s; s=$(head -n 1 "$STATE_DIR/jobs/seat-$1" 2>/dev/null)
  if [[ $s == backup && -n $CLAUDE_CONFIG_DIR_BACKUP ]]; then echo backup; else echo primary; fi
}

now_iso() { date -u +%FT%TZ; }

# model_runs_today: model runs started today (UTC), from <state>/jobs/results.log. A job run logs
# `exit=` when it ends; a worker logs `model-run` when it starts (bin/workers.sh), the doctor's
# worker check included, so every run counts against MAX_MODEL_RUNS_PER_DAY (#472).
model_runs_today() {
  local n
  n=$(grep -cE "^$(date -u +%F)T[^ ]* [^ ]* (exit=|model-run )" "$STATE_DIR/jobs/results.log" 2>/dev/null)
  echo "${n:-0}"
}

# iso_from_epoch <seconds>: the UTC time as 2026-01-31T08:00:00Z. GNU date takes -d @n, BSD date -r n.
iso_from_epoch() { date -u -d "@$1" +%FT%TZ 2>/dev/null || date -u -r "$1" +%FT%TZ; }

# Jobs. A job's one home is <top>/01-agents/<role>/jobs/<key>/CONTEXT.md, where <top> is the top
# folder of the company's repo. The key is the folder's name and is unique across roles.
# kit_top: the repo's top folder: KIT_TOP when set (the tests set it), else the kit folder's git top,
# else the kit folder's parent.
kit_top() {
  local t
  if [[ -n ${KIT_TOP:-} ]]; then t=$KIT_TOP
  else t=$(git -C "$KIT_DIR" rev-parse --show-toplevel 2>/dev/null) || t=$KIT_DIR/..; fi
  (cd "$t" 2>/dev/null && pwd -P)
}

# job_file <top> <kit> <key>: print the job's file. Returns 1 when there is none, and 2 with one line
# on stderr when two roles hold a job folder of that name.
job_file() {
  local f found=""
  for f in "$1"/01-agents/*/jobs/"$3"/CONTEXT.md; do
    [[ -f $f ]] || continue
    [[ -n $found ]] && { echo "kit: two job folders named $3: ${found#"$1"/} and ${f#"$1"/}" >&2; return 2; }
    found=$f
  done
  # MIGRATION, remove once every client repo holds its jobs in 01-agents/ (#508): the old home,
  # <kit>/jobs/<key>.md, is read only when 01-agents/ has no folder for the job.
  [[ -z $found && -f $2/jobs/$3.md && $3 != README ]] && found=$2/jobs/$3.md
  [[ -n $found ]] && printf '%s\n' "$found"
}

# job_files <top> <kit>: print every job's file, one per line, one per key.
job_files() {
  local f k seen=" "
  for f in "$1"/01-agents/*/jobs/*/CONTEXT.md; do
    [[ -f $f ]] || continue
    k=${f%/CONTEXT.md}; k=${k##*/}
    case $seen in *" $k "*) echo "kit: two job folders named $k; the first is used" >&2; continue ;; esac
    seen="$seen$k "; printf '%s\n' "$f"
  done
  # MIGRATION, remove with the same lines in job_file (#508).
  for f in "$2"/jobs/*.md; do
    [[ -f $f ]] || continue
    k=$(basename "$f" .md); [[ $k == README ]] && continue
    case $seen in *" $k "*) continue ;; esac
    seen="$seen$k "; printf '%s\n' "$f"
  done
}

# fm <key> <job file>: one front-matter value, with its surrounding double quotes removed.
fm() {
  awk -v k="$1" 'NR==1 && /^---/ { f = 1; next } f && /^---/ { exit }
    f && index($0, k ":") == 1 { sub("^" k ":[ ]*", ""); gsub(/^"|"$/, ""); print; exit }' "$2"
}

# job_machine_ok <job file>: 0 when the job may run on this machine. A job whose `machine:` names
# another machine, or any machine when this one has no key (MACHINE_KEY, else the host name), is not this machine's (S11.3).
# A job with no `machine:` is unassigned and runs wherever it is installed.
job_machine_ok() {
  local m me; m=$(fm machine "$1")
  # An empty MACHINE_KEY means the lower-case host name, as heartbeat.sh reads it.
  me=${MACHINE_KEY:-$(hostname -s 2>/dev/null | tr '[:upper:]' '[:lower:]')}
  [[ -z $m || $m == "$me" ]]
}

# job_paused <job file>: 0 when the file says `enabled: false` (#924). No `enabled:` line means on. Any
# value but true or false is not a pause: job-lint.sh refuses the job, so it doesn't run either.
job_paused() { [[ $(fm enabled "$1" | tr -d '[:space:]') == false ]]; }

# free_gb <folder>: whole gigabytes free on the folder's disk. KIT_FREE_GB overrides it in tests.
free_gb() {
  if [[ -n ${KIT_FREE_GB:-} ]]; then echo "$KIT_FREE_GB"; return; fi
  df -Pk "$1" 2>/dev/null | awk 'NR == 2 { print int($4 / 1048576) }'
}

# kit_platform: macos or linux. KIT_PLATFORM overrides it, so both code paths can be tested anywhere.
kit_platform() {
  if [[ -n ${KIT_PLATFORM:-} ]]; then echo "$KIT_PLATFORM"; return; fi
  case $(uname -s) in Darwin) echo macos ;; *) echo linux ;; esac
}

# take_lock <folder>: 0 when this process now holds the lock. A lock whose PID is gone is replaced.
take_lock() {
  local pid
  if ! mkdir "$1" 2>/dev/null; then
    pid=$(cat "$1/pid" 2>/dev/null)
    [[ -n $pid ]] && kill -0 "$pid" 2>/dev/null && return 1
    rm -rf "$1"
    mkdir "$1" 2>/dev/null || return 1
  fi
  printf '%s\n' $$ >"$1/pid"
}

# cron_values <cron field> <lowest> <highest>: the values one per line, or * for "every".
cron_values() {
  local spec=$1 lo=$2 hi=$3 part step a b i
  [[ $spec == "*" ]] && { echo "*"; return 0; }
  while IFS= read -r part; do
    step=1
    case $part in */*) step=${part#*/}; part=${part%/*} ;; esac
    case $part in
    "*") a=$lo b=$hi ;;
    *-*) a=${part%-*} b=${part#*-} ;;
    *) a=$part b=$part; [[ $step != 1 ]] && b=$hi ;;
    esac
    [[ $a =~ ^[0-9]+$ && $b =~ ^[0-9]+$ && $step =~ ^[1-9][0-9]*$ ]] || return 1
    ((a >= lo && b <= hi && a <= b)) || return 1
    for ((i = a; i <= b; i += step)); do echo "$i"; done
  done < <(printf '%s\n' "$spec" | tr ',' '\n')
}

# cron_runs_today <five-field schedule>: 0 when the schedule has a start on today's date in
# TIMEZONE. Day, month and weekday must all match, as the launchd and systemd timers read them.
# KIT_TODAY ("<day> <month> <weekday 0-6>") overrides the date in tests.
cron_runs_today() {
  local dom mon dow extra d m w
  read -r _ _ dom mon dow extra <<<"$1"
  [[ -n $dow && -z $extra ]] || return 1
  read -r d m w <<<"${KIT_TODAY:-$(TZ=${TIMEZONE:-UTC} date +'%d %m %w')}"
  d=$((10#$d)) m=$((10#$m))
  in_field "$dom" 1 31 "$d" && in_field "$mon" 1 12 "$m" &&
    { in_field "$dow" 0 7 "$w" || { ((w == 0)) && in_field "$dow" 0 7 7; }; }
}
in_field() { # <cron field> <lowest> <highest> <value>
  local v; v=$(cron_values "$1" "$2" "$3") || return 1
  [[ $v == "*" ]] || grep -qx "$4" <<<"$v"
}

# lead_screen <tmux> <session>: the last 25 lines of what window 0 shows. A fresh session draws at the
# top of its 50 rows, so the empty rows below are dropped first; $(...) does that (#565).
lead_screen() { local s; s=$("$1" capture-pane -p -t "=$2:0" 2>/dev/null); tail -n 25 <<<"$s"; }
# imports_prompt: 0 when the screen on stdin ends in Claude Code's live "Allow external CLAUDE.md file
# imports?" prompt: both options, and its key hint as the last line. The question is not looked for:
# a long list of imports pushes it out of view. The same words in the lead's own output have the input
# box below them, so they don't count (#565).
imports_prompt() {
  local s; s=$(cat)
  grep -qE '^[[:space:]]*(❯|>)?[[:space:]]*([0-9]+\.[[:space:]]*)?No, disable external imports' <<<"$s" &&
    grep -qE '^[[:space:]]*(❯|>)?[[:space:]]*([0-9]+\.[[:space:]]*)?Yes, allow external imports' <<<"$s" &&
    tail -n 1 <<<"$s" | grep -qiE '^[[:space:]]*enter to confirm'
}
