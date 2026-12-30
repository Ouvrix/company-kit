#!/bin/bash
# sync-service.sh install|check|undo <clone> [--send "<folder> <folder>"]: run sync.sh on a company
# clone every minute, on macOS. install proves the GitHub sign-in from launchd itself, then copies
# sync.sh to ~/.coworker/sync/<clone's name>/ and loads one LaunchAgent. check reads only. undo unloads
# and removes both, and keeps the log and kept/. It uses a GitHub sign-in the clone already has, changes
# no git config, and stores no key or token.
# The folders sent up: --send, else SYNC_FOLDERS in kit.conf.local or kit.conf (this kit's, else the
# clone's kit/), else those of an earlier install, else 03-work and 04-memory/_inbox. See SYNC.md.
# For tests: LAUNCHCTL overrides the launchctl program, SYNC_PROOF_SECONDS the wait for one answer.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)

# proof <clone> <result file> <seconds>: launchd runs this, with the environment the service will have.
# It asks GitHub for main, then whether it may push, as a dry run that changes nothing there.
if [[ ${1:-} == proof ]]; then
  export GIT_TERMINAL_PROMPT=0
  cd "$2" || exit 1
  out=$3 limit=$4
  # ask <name> <git arguments>: one line, "<name> ok" or "<name> failed: <git's reason>".
  ask() {
    local what=$1 pid i
    shift
    git "$@" >/dev/null 2>"$out.err" &
    pid=$!
    for ((i = 0; i < limit * 5; i++)); do kill -0 "$pid" 2>/dev/null || break; sleep 0.2; done
    if kill "$pid" 2>/dev/null; then
      echo "$what failed: no answer in $limit seconds"
    elif wait "$pid"; then
      echo "$what ok"
    else
      echo "$what failed: $(grep . "$out.err" | head -2 | tr '\n' ' ')"
    fi
  }
  {
    ask read ls-remote --exit-code origin refs/heads/main
    ask push push --dry-run --no-verify origin HEAD:refs/heads/sync-service-proof
  } >"$out.new"
  mv "$out.new" "$out"
  exit 0
fi

launchctl=${LAUNCHCTL:-launchctl}
usage() { echo "usage: sync-service.sh install|check|undo <clone> [--send \"<folder> <folder>\"]" >&2; exit 2; }
fail() { echo "sync-service: $*" >&2; exit 1; }
if (($# == 4)) && [[ $1 == install && $3 == --send ]]; then send=$4; elif (($# != 2)); then usage; fi
cmd=$1
repo=$(cd "$2" 2>/dev/null && pwd -P) || fail "no folder at $2"
name=$(basename "$repo")
[[ $name =~ ^[A-Za-z0-9._-]+$ && $repo != *[\<\>\&]* ]] || fail "the clone's path holds characters a LaunchAgent can't"
label=com.ouvrix.sync.$name
proof=com.ouvrix.sync-proof.$name
state=$HOME/.coworker/sync/$name
plist=$HOME/Library/LaunchAgents/$label.plist
domain=gui/$(id -u)
path=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin

loaded() { "$launchctl" print "$domain/$1" >/dev/null 2>&1; }
# unload <label>: and wait until it is gone, since launchd first ends a run in progress.
unload() {
  local i
  "$launchctl" bootout "$domain/$1" >/dev/null 2>&1
  for ((i = 0; i < 50; i++)); do loaded "$1" || return 0; sleep 0.2; done
  return 1
}
# write_plist <file> <label> <extra keys> <program argument>...: $env holds the environment.
write_plist() {
  local file=$1 id=$2 extra=$3 args
  shift 3
  args=$(printf '<string>%s</string>' "$@")
  cat >"$file" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$id</string>
<key>ProgramArguments</key><array>$args</array>
<key>EnvironmentVariables</key><dict>$env</dict>
<key>RunAtLoad</key><true/>
<key>StandardOutPath</key><string>$state/launchd.out</string>
<key>StandardErrorPath</key><string>$state/launchd.out</string>
$extra
</dict></plist>
P
}
var() { printf '<key>%s</key><string>%s</string>' "$1" "$2"; }
# from_plist <key>: what the installed service was given.
from_plist() { sed -n "s|.*<key>$1</key><string>\([^<]*\)<.*|\1|p" "$plist" 2>/dev/null; }

# https_for <address>: the HTTPS address of a GitHub SSH one. Fails for any other.
https_for() {
  local re='^(ssh://)?([A-Za-z0-9._-]+@)?(ssh\.)?github\.com(:[0-9]+/|[:/])/?([A-Za-z0-9._/-]+)$'
  [[ $1 != http* && $1 =~ $re ]] && echo "https://github.com/${BASH_REMATCH[5]}"
}
# https_env: git settings, for the environment only, that send this clone's GitHub SSH traffic over
# HTTPS. Each names one whole address, so no other repo is affected. Fails when there is no such traffic.
https_env() {
  local url pushurl to n=0 out=""
  # rule <setting> <address as configured>: https addresses that carry a sign-in are never copied.
  rule() {
    [[ $2 =~ ^https://github\.com/[A-Za-z0-9._/-]+$ ]] || https_for "$2" >/dev/null || return 0
    out+=$(var "GIT_CONFIG_KEY_$n" "url.$to.$1")$(var "GIT_CONFIG_VALUE_$n" "$2")
    n=$((n + 1))
  }
  url=$(git -C "$repo" config --get remote.origin.url)
  pushurl=$(git -C "$repo" config --get remote.origin.pushurl)
  if to=$(https_for "$(git -C "$repo" remote get-url origin)"); then rule insteadOf "$url"; fi
  if to=$(https_for "$(git -C "$repo" remote get-url --push origin)"); then
    if [[ -z $pushurl ]]; then rule pushInsteadOf "$url"; elif [[ $pushurl != "$url" ]]; then rule insteadOf "$pushurl"; fi
  fi
  ((n)) && echo "$(var GIT_CONFIG_COUNT "$n")$out"
}

# prove: have launchd itself try the sign-in in $env. Sets $read and $push to "ok" or the reason.
prove() {
  local i seconds=${SYNC_PROOF_SECONDS:-30} result=$state/proof
  unload "$proof"
  rm -f "$result" "$result".*
  cp "$here/sync-service.sh" "$result.sh" || fail "can't write in $state"
  write_plist "$result.plist" "$proof" "" /bin/bash "$result.sh" proof "$repo" "$result" "$seconds"
  "$launchctl" bootstrap "$domain" "$result.plist" ||
    fail "launchd wouldn't start the sign-in proof. Is this account logged in at the Mac's screen? Nothing was installed.${earlier:-}"
  for ((i = 0; i < (seconds * 2 + 5) * 5; i++)); do [[ ! -f $result ]] || break; sleep 0.2; done
  read=$(sed -n 's/^read \(failed: \)*//p' "$result" 2>/dev/null)
  push=$(sed -n 's/^push \(failed: \)*//p' "$result" 2>/dev/null)
  read=${read:-no answer from launchd}
  end_proof
}
end_proof() { unload "$proof"; rm -f "$state/proof" "$state"/proof.*; }

case $cmd in
install)
  [[ -d $repo/.git ]] || fail "$repo is not a git clone"
  git -C "$repo" remote get-url origin >/dev/null 2>&1 || fail "$repo has no origin"

  # The folders sent up.
  if [[ -z ${send+set} ]]; then
    kit=$here/..
    [[ -f $kit/kit.conf || -f $kit/kit.conf.local ]] || kit=$repo/kit
    for f in "$kit/kit.conf.local" "$kit/kit.conf"; do
      [[ -n ${send:-} ]] || send=$(sed -n 's/^SYNC_FOLDERS=//p' "$f" 2>/dev/null | tail -1)
    done
    send=${send:-$(from_plist SYNC_FOLDERS)}
    send=${send:-03-work 04-memory/_inbox}
  fi
  send=$(bash "$here/sync.sh" --folders "$send") || fail "$send; nothing was installed"
  others=$(git -C "$repo" ls-files)
  missing=""
  for f in $send; do
    others=$(grep -v "^${f//./\\.}/" <<<"$others")
    [[ -d $repo/$f ]] || missing+="warning: $repo has no $f/ folder yet, so nothing is sent from it"$'\n'
    [[ -n $(git -C "$repo" ls-files -- "$f") || -z $(git -C "$repo" ls-files -- ":(icase)$f") ]] ||
      fail "the repo spells $f with other capitals; nothing was installed"
  done
  [[ -n $others ]] || fail "those folders hold everything in the repo, and the rest must go through review; nothing was installed"

  # The sign-in: HTTPS first where origin is GitHub over SSH, and the one that can also push wins.
  earlier=""
  [[ ! -f $plist || ! -f $state/sync.sh ]] || earlier=" The earlier install is as it was."
  mkdir -p "$state" "$HOME/Library/LaunchAgents" || fail "can't make $state"
  trap end_proof EXIT
  base=$(var PATH "$path")$(var HOME "$HOME")$(var SYNC_FOLDERS "$send")
  chosen="" why=""
  if https=$(https_env); then
    env=$base$https
    prove
    if [[ $read == ok ]]; then chosen=$env can_push=$push; else why="HTTPS, with the clone's credential helper: $read"$'\n'; fi
  fi
  if [[ -z $chosen || $can_push != ok ]]; then
    env=$base
    prove
    if [[ $read == ok && (-z $chosen || $push == ok) ]]; then chosen=$env can_push=$push; fi
    [[ $read == ok ]] || why+="the clone's own address, $(git -C "$repo" remote get-url origin | sed 's|//[^/@]*@|//|'): $read"
  fi
  [[ -n $chosen ]] || fail "started by launchd, this Mac can't read origin's main. Nothing was installed.$earlier
$why"
  env=$chosen

  old=$state/earlier
  rm -rf "$old"
  if [[ -n $earlier ]]; then
    if ! { mkdir "$old" && cp -p "$plist" "$old/plist" && cp -p "$state/sync.sh" "$old/sync.sh"; }; then
      fail "can't keep a copy of the earlier install. Nothing was installed.$earlier"
    fi
  fi
  # put_back <why>: the new service didn't start, so the earlier one is loaded again.
  put_back() {
    rm -f "$plist" "$state/sync.sh"
    [[ -n $earlier ]] || fail "$1; nothing was installed"
    if ! { cp -p "$old/sync.sh" "$state/sync.sh" && cp -p "$old/plist" "$plist" && "$launchctl" bootstrap "$domain" "$plist"; }; then
      fail "$1, and the earlier install didn't start either: nothing syncs now. It may start at the next login; install again to be sure"
    fi
    rm -rf "$old"
    fail "$1. The earlier install is running again"
  }
  if ! unload "$label"; then
    rm -rf "$old"
    fail "the earlier $label didn't stop in time, so the new version isn't installed. The earlier one may still stop, and then nothing syncs: run install again in a minute"
  fi
  rm -f "$state/last" "$state/last-good" # check must show what this install does
  cp "$here/sync.sh" "$state/sync.sh" || put_back "can't copy sync.sh"
  write_plist "$plist" "$label" "<key>StartInterval</key><integer>60</integer>" /bin/bash "$state/sync.sh" "$repo" "$state"
  "$launchctl" bootstrap "$domain" "$plist" || put_back "launchctl could not load $label"
  rm -rf "$old"
  printf '%s' "$missing"
  [[ $can_push == ok ]] || echo "warning: this sign-in can't push, so files arrive but nothing is sent: $can_push"
  echo "installed $label: syncs $repo every 60 seconds and sends up: $send"
  echo "Whatever is saved in those folders goes to main unreviewed in about a minute."
  echo "Check it with: sync-service.sh check $2"
  ;;
check)
  bad=0
  # age_of <file>: seconds since it was written.
  age_of() { echo $(($(date +%s) - $(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"))); }
  if loaded "$label"; then echo "loaded: yes ($label)"; else echo "loaded: no"; bad=1; fi
  if [[ -f $plist ]]; then
    echo "sends up: $(from_plist SYNC_FOLDERS)"
    if grep -q GIT_CONFIG_COUNT "$plist"; then echo "sign-in: HTTPS, with the clone's credential helper"; else echo "sign-in: the clone's own"; fi
  fi
  if [[ -f $state/last ]]; then
    echo "last run: $(cat "$state/last"), $(age_of "$state/last")s ago"
    [[ $(cut -d' ' -f3 "$state/last") == ok ]] || bad=1
  else
    echo "last run: none"
    bad=1
  fi
  # A pass that hangs or never starts leaves the last status as it was, so its age decides.
  if [[ -f $state/last-good ]]; then
    age=$(age_of "$state/last-good")
    echo "last good pass: $(cut -d' ' -f1 "$state/last-good"), ${age}s ago"
    ((age > -60 && age < 180)) || { echo "that is too old: a pass runs every 60 seconds"; bad=1; }
  else
    echo "last good pass: none"
    bad=1
  fi
  if [[ -f $state/sync.log ]]; then echo "recent changes and problems:"; tail -5 "$state/sync.log"; fi
  first=$(from_plist SYNC_FOLDERS)
  first=${first:-03-work}
  notes=$(find "$repo/${first%% *}/_conflicts" -name '*--*.md' 2>/dev/null | wc -l | tr -d ' ')
  echo "open conflict notes: $notes"
  if ((bad)); then echo "NOT WORKING"; exit 1; fi
  echo "WORKING"
  ;;
undo)
  unload "$label" || fail "$label is still loaded; nothing was removed"
  end_proof
  rm -f "$plist" "$state/sync.sh"
  rm -rf "$state/earlier"
  [[ ! -e $state/worktree ]] || git -C "$repo" worktree remove -f -f "$state/worktree"
  echo "removed $label. The clone and its history are untouched; the log stays in $state"
  ;;
*) usage ;;
esac
