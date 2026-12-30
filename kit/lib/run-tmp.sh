#!/bin/bash
# lib/run-tmp.sh: one temporary folder per agent run, removed when the run ends (#877). Sourced, never run.
#
#   run_tmp_start <root> <label>  remove dead runs' folders under <root>, make <root>/<label>.<pid>.<random>
#                                 and point TMPDIR and CLAUDE_CODE_TMPDIR at it. Returns 1, changing
#                                 nothing, when it can't.
#   run_tmp_own <pid>             name another process that uses the folder: the run's claude
#   run_tmp_end                   remove this run's folder; call it from the EXIT trap
#   run_tmp_leave                 go back to both from before the run, for a process that outlives it
#
# A folder is in use while the PID in its name or any PID in its .pids file is running. That covers a
# runner that was killed while its claude still works. A reused PID only delays a removal. Only folders
# under <root> with a name this file makes are ever removed. A process that outlives the run it was
# started from needs its own folder (bin/workers.sh) or run_tmp_leave (bin/keeper.sh).
# Runs on macOS bash 3.2 and Ubuntu bash 5, with or without set -e and set -u.

run_tmp_live() { # <folder>
  local pid name=${1##*/}
  pid=${name%.*}; pid=${pid##*.}
  kill -0 "$pid" 2>/dev/null && return 0
  while read -r pid; do
    [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null && return 0
  done 2>/dev/null <"$1/.pids"
  return 1
}

# The 1Password CLI leaves a background process that keeps this TMPDIR and remakes the folder every few
# minutes after it is removed. It names its PID inside the folder, so it is stopped first.
run_tmp_stop_daemon() { # <folder>
  local f pid re='^([^ ]*/)?op daemon( |$)'
  for f in "$1"/com.agilebits.op.*/op-daemon.pid; do
    [[ -f $f ]] || continue
    pid=$(<"$f")
    # A PID can be reused: only a process that is still that daemon is stopped.
    [[ $pid =~ ^[0-9]+$ && $(ps -p "$pid" -o command= 2>/dev/null) =~ $re ]] && kill "$pid" 2>/dev/null
  done
  return 0
}

# A run can leave read-only folders (Go's module cache), which rm alone can't empty.
run_tmp_remove() { run_tmp_stop_daemon "$1"; rm -rf "$1" 2>/dev/null || { chmod -R u+rwx "$1" 2>/dev/null; rm -rf "$1" 2>/dev/null; } || true; }

run_tmp_sweep() { # <root>
  local d
  for d in "$1"/*; do
    [[ -d $d && ! -L $d && ${d##*/} =~ ^[A-Za-z0-9._-]+\.[0-9]+\.[A-Za-z0-9]{6}$ ]] || continue
    run_tmp_live "$d" || run_tmp_remove "$d"
  done
}

# macOS `mktemp -d` and `mktemp -t` ignore TMPDIR and use the user's own temp folder, so a run on a Mac
# gets this mktemp first on its PATH. It changes only calls that name no template; without a TMPDIR
# folder it is the system's mktemp.
run_tmp_shim() { # <root>
  mkdir -p "$1/bin" && cat >"$1/bin/mktemp.$$" <<'SHIM' && chmod 755 "$1/bin/mktemp.$$" && mv -f "$1/bin/mktemp.$$" "$1/bin/mktemp"
#!/bin/bash
# Written by run-tmp.sh (#877): macOS mktemp, but a call with no template lands in TMPDIR.
all=("$@"); flags=(); prefix=tmp
[[ -n $TMPDIR && -d $TMPDIR ]] || exec /usr/bin/mktemp "$@"
while (($#)); do
  if [[ $1 =~ ^(-[dqu]+|--directory|--quiet|--dry-run)$ ]]; then flags+=("$1"); shift
  elif [[ $1 =~ ^-[dqu]*t$ && $# -ge 2 ]]; then
    [[ $1 == -t ]] || flags+=("${1%t}")
    prefix=$2; shift 2
  else exec /usr/bin/mktemp "${all[@]}"; fi
done
exec /usr/bin/mktemp "${flags[@]}" "${TMPDIR%/}/$prefix.XXXXXXXXXX"
SHIM
}

run_tmp_start() { # <root> <label>
  local d
  (umask 077; mkdir -p "$1") 2>/dev/null || return 1
  run_tmp_sweep "$1"
  d=$(mktemp -d "$1/$2.$$.XXXXXX" 2>/dev/null) || return 1
  if [[ $(uname -s) == Darwin ]]; then
    run_tmp_shim "$1" || { run_tmp_remove "$d"; return 1; }
    export PATH="$1/bin:$PATH"
  fi
  # A run started inside another run keeps the first one's outer TMPDIR.
  [[ -n ${RUN_TMP:-} ]] || export RUN_TMP_OUTER="${TMPDIR:-}" RUN_TMP_OUTER_CLAUDE="${CLAUDE_CODE_TMPDIR:-}"
  # Claude ignores TMPDIR for its own session folders: without this each run leaves one in /private/tmp.
  export RUN_TMP=$d TMPDIR=$d CLAUDE_CODE_TMPDIR=$d
}

run_tmp_own() { [[ -z ${RUN_TMP:-} ]] || printf '%s\n' "$1" >>"$RUN_TMP/.pids"; }

run_tmp_end() {
  local d=${RUN_TMP:-} pid
  # Only the process that made the folder ends it.
  [[ -n $d && $d == *".$$."?????? ]] || return 0
  # A stopped runner can leave its claude working: the next run's sweep removes the folder then.
  while read -r pid; do
    [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null && return 0
  done 2>/dev/null <"$d/.pids" || true
  run_tmp_remove "$d"
}

run_tmp_leave() {
  [[ -n ${RUN_TMP:-} ]] || return 0
  if [[ -n ${RUN_TMP_OUTER:-} ]]; then export TMPDIR=$RUN_TMP_OUTER; else unset TMPDIR; fi
  if [[ -n ${RUN_TMP_OUTER_CLAUDE:-} ]]; then export CLAUDE_CODE_TMPDIR=$RUN_TMP_OUTER_CLAUDE; else unset CLAUDE_CODE_TMPDIR; fi
  unset RUN_TMP RUN_TMP_OUTER RUN_TMP_OUTER_CLAUDE
}
