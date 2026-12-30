#!/bin/bash
# sync.sh <clone> <state folder>: one sync pass, run every minute by launchd (sync-service.sh).
# For a clone people and agents also work in, so it acts only on main and locks nothing.
#   Sends:    files under the folders in SYNC_FOLDERS (committed and pushed to main). Unset means
#             03-work and 04-memory/_inbox. The LaunchAgent sets it, and the GitHub sign-in to use.
#   Receives: everything on origin's main.
# It never pushes a commit that touches anything else, and never overwrites an uncommitted edit or an
# untracked or ignored file: it stops and names them. When both sides changed a file it keeps both:
# origin's stays at the path, this machine's goes whole into _conflicts/ in the first of those folders.
# Local commits are replayed in a private worktree, <state>/worktree, so the clone moves in one step.
# Writes <state>/last (every run), <state>/last-good (every good run) and <state>/sync.log (changes).
# sync.sh --folders "<list>" only checks such a list, and prints it tidied.
# Based on the sync service that passed the S1 proof test (simonthum/git-sync's design). See SYNC.md.
set -u
export LC_ALL=C
# folders_ok <list>: print the folders, one space between them. Each is a path inside the repo made of
# plain names, so never the repo itself, "..", or a dot folder such as .git or .github.
folders_ok() {
  local f out="" name='[A-Za-z0-9_][A-Za-z0-9._-]*'
  local -a list
  IFS=' ' read -r -a list <<<"$1"
  for f in ${list[@]+"${list[@]}"}; do
    f=${f%/}
    [[ $f =~ ^$name(/$name)*$ ]] || { echo "not a folder inside the repo: '$f'"; return 1; }
    out+="${out:+ }$f"
  done
  [[ -n $out ]] || { echo "no folder named"; return 1; }
  echo "$out"
}
if [[ ${1:-} == --folders ]]; then folders_ok "${2:-}"; exit; fi
repo=${1:?usage: sync.sh <clone> <state folder>}
state=${2:?usage: sync.sh <clone> <state folder>}
mkdir -p "$state" && state=$(cd "$state" && pwd -P) || exit 1
export GIT_TERMINAL_PROMPT=0 GIT_EDITOR=true
machine=$(hostname -s 2>/dev/null || echo machine)
notes=""
g() { git -c core.quotepath=false -c user.name=sync-service -c user.email="sync@$machine.invalid" -c commit.gpgsign=false "$@"; }
# names <git command that lists files>: the names one per line, never quoted.
names() { g "$1" -z "${@:2}" | tr '\0\n' '\n\001'; }
short() { head -3 | tr '\n' ' '; }
older_than() { [[ -n $(find "$1" -maxdepth 0 -mmin "+$2" 2>/dev/null) ]]; }

# done_ <status> [detail]: record the run and end it.
done_() {
  local what
  what="$1 ${2:-}$notes"
  if [[ $what != "ok " && $what != "$(cut -d' ' -f3- "$state/last" 2>/dev/null)" ]]; then
    echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) head=$(git rev-parse --short HEAD 2>/dev/null) $what" >>"$state/sync.log"
  fi
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) head=$(git rev-parse --short HEAD 2>/dev/null) $what" >"$state/last"
  [[ $1 != ok ]] || cp "$state/last" "$state/last-good"
  exit 0
}

# One run at a time. A lock whose run is gone is taken over; one with no pid yet gets a minute.
if ! mkdir "$state/lock" 2>/dev/null; then
  old=$(cat "$state/lock/pid" 2>/dev/null)
  if [[ -n $old ]]; then
    [[ $(ps -p "$old" -o command= 2>/dev/null) == *sync.sh* ]] && exit 0
  else
    older_than "$state/lock" 1 || exit 0
  fi
  rm -rf "$state/lock"
  mkdir "$state/lock" || exit 0
fi
echo $$ >"$state/lock/pid"
trap 'rm -rf "$state/lock"' EXIT

sent=$(folders_ok "${SYNC_FOLDERS-03-work 04-memory/_inbox}") || done_ error "SYNC_FOLDERS: $sent"
IFS=' ' read -r -a folders <<<"$sent"
writable=${sent//./\\.}
writable="^(${writable// /|})/"
conflicts=${folders[0]}/_conflicts
cd "$repo" 2>/dev/null || done_ error "no clone at $repo"
repo=$(pwd -P)
gitdir=$(git rev-parse --absolute-git-dir 2>/dev/null) || done_ error "not a git clone: $repo"
# The private worktree replay uses. One left by a pass that was cut short holds only copies.
wt=$state/worktree
drop_worktree() {
  git worktree remove -f -f "$wt" >/dev/null 2>&1
  rm -rf "$wt"
}
[[ ! -e $wt ]] || drop_worktree
if older_than "$gitdir/index.lock" 10 && ! pgrep -x git >/dev/null; then
  rm -f "$gitdir/index.lock"
  notes+=" removed-stale-index-lock"
fi
# Git work somebody hasn't finished is left alone, a stash pop that conflicted included.
for f in rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD sequencer; do
  [[ ! -e $gitdir/$f ]] || done_ skipped "a merge, rebase, cherry-pick or revert is in progress ($f)"
done
unmerged=$(names diff --name-only --diff-filter=U | short)
[[ -z $unmerged ]] || done_ skipped "a conflict is waiting to be solved: $unmerged"
on_main() { [[ $(git symbolic-ref -q HEAD) == refs/heads/main ]]; }
on_main || done_ skipped "the clone is on $(git symbolic-ref -q --short HEAD || echo a detached commit), not main"

# 1. Commit the writable folders, leaving files written in the last 5 seconds for the next run.
paths=()
for p in "${folders[@]}"; do
  [[ -e $p || -n $(git ls-files -- "$p") ]] && paths+=("$p")
done
if ((${#paths[@]})); then
  # A version that is staged and since rewritten on disk exists nowhere else: keep a copy.
  while IFS= read -r -d '' f; do
    g --literal-pathspecs diff --quiet -- "$f" && continue
    mkdir -p "$state/kept"
    k="$state/kept/$(date -u +%Y%m%dT%H%M%S)-$RANDOM-${f//\//_}"
    git show ":$f" >"$k" || done_ error "can't keep the staged version of $f"
    notes+=" kept-staged=$k"
  done < <(g diff --cached -z --name-only --no-renames --diff-filter=d -- "${paths[@]}")
  g add -A -- "${paths[@]}" || done_ error "git add failed"
  : >"$state/commit-paths"
  n=0
  while IFS= read -r -d '' f; do
    if [[ -f $f ]] && (($(date +%s) - $(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f") < 5)); then
      git --literal-pathspecs reset -q -- "$f"
    else
      printf '%s\0' "$f" >>"$state/commit-paths"
      n=$((n + 1))
    fi
  done < <(g diff --cached -z --name-only --no-renames -- "${paths[@]}")
  if ((n)); then
    # Only these paths: anything else someone has staged stays staged.
    g --literal-pathspecs commit -q -m "sync($machine): $n file(s)" \
      --pathspec-from-file="$state/commit-paths" --pathspec-file-nul || done_ error "commit failed"
  fi
fi

# in_the_way <commit>: local content that taking in <commit>'s changes would replace. Uncommitted
# edits, edits git was told not to look at, and untracked or ignored files: at the path itself, in a
# folder where a file arrives, or as a file where a folder arrives. A Mac's disk ignores case.
in_the_way() {
  awk -v fold="$ignorecase" '
    function key(p) { sub("/$", "", p); return fold == "true" ? tolower(p) : p }
    NR == FNR { p = key($0); arrives[p] = 1; while (sub("/[^/]*$", "", p)) above[p] = 1; next }
    { p = key($0); hit = (p in arrives) || (p in above)
      while (!hit && sub("/[^/]*$", "", p)) hit = p in arrives
      if (hit) print }' <(names diff --name-only --no-renames "HEAD...$1") <(
    names diff --name-only --no-renames HEAD
    names diff --cached --name-only --no-renames HEAD
    names ls-files --others
    names ls-files -v | sed -n 's/^[a-zS] //p' | while IFS= read -r f; do
      [[ -f $f && $(git hash-object -- "$f") != "$(git rev-parse -q --verify ":$f")" ]] && printf '%s\n' "$f"
    done
  ) | sort -u | short
}
# case_twins <commit>: names in it that a Mac's disk would store as one file.
case_twins() {
  [[ $ignorecase == true ]] || return 0
  names ls-tree -r --name-only "$1" | tr '[:upper:]' '[:lower:]' | sort | uniq -d | short
}
ignorecase=$(git config --bool core.ignorecase)

# keep_both <file>: during a rebase, side 2 of the index is origin's and side 3 is this machine's.
keep_both() {
  local f=$1 n
  mkdir -p "$conflicts"
  n="$conflicts/${f//\//_}--$machine--$(date -u +%Y%m%dT%H%M%S)-$RANDOM.md"
  {
    printf -- '---\nconflict_for: %s\nmachine: %s\nstatus: open\n---\n\n' "$f" "$machine" &&
      printf '%s\n\n```markdown\n' "This is $machine's version, which lost the race. Copy any lines the file lacks, then delete this note." &&
      if git cat-file -e ":3:$f" 2>/dev/null; then git show ":3:$f"; fi &&
      printf '```\n'
  } >"$n" || return 1
  if git cat-file -e ":2:$f" 2>/dev/null; then
    git --literal-pathspecs checkout -q --ours -- "$f"
  elif git cat-file -e ":3:$f" 2>/dev/null; then
    git --literal-pathspecs checkout -q --theirs -- "$f"
  fi
  git --literal-pathspecs add -A -- "$f" "$n" || return 1
  notes+=" conflict-note=$n"
}

# replay: put this machine's commits on top of origin's main in the private worktree, and name the
# result in $new. The clone isn't touched. Its hooks, renames and rerere stay out of it.
r() {
  g -c core.hooksPath=/dev/null -c rebase.updateRefs=false -c rerere.enabled=false \
    -c merge.renames=false -c merge.directoryRenames=false "$@"
}
replay() {
  local wtgit unmerged f rc=0
  drop_worktree
  r worktree add -q -f -f --detach "$wt" "$tip" >/dev/null 2>"$state/err" && cd "$wt" || return 1
  wtgit=$(git rev-parse --absolute-git-dir)
  if ! r rebase -q --merge "$origin" >/dev/null 2>"$state/err"; then
    # Each turn settles one commit's clashes; anything that isn't a clash in our folders ends it.
    while [[ -d $wtgit/rebase-merge ]]; do
      unmerged=$(names diff --name-only --diff-filter=U)
      if [[ -z $unmerged ]] || grep -Evq "$writable" <<<"$unmerged"; then rc=1; break; fi
      while IFS= read -r f; do keep_both "$f" || rc=1; done <<<"$unmerged"
      ((rc == 0)) || break
      r rebase --continue >/dev/null 2>&1
    done
  fi
  new=$(git rev-parse HEAD)
  # Unless the rebase ran to its end on top of origin's main, there is no result.
  git merge-base --is-ancestor "$origin" "$new" || rc=1
  cd "$repo" || rc=1
  return $rc
}

# 2. Fetch, take in origin's main, push. Retry if another machine pushed in between.
for attempt in 1 2 3; do
  git fetch -q origin main 2>"$state/err" || done_ offline "fetch failed: $(head -1 "$state/err")"
  on_main || done_ skipped "the clone left main during the pass"
  tip=$(git rev-parse HEAD) || done_ error "can't read main"
  origin=$(git rev-parse origin/main) || done_ error "can't read origin's main"
  # Push nothing but the writable folders: any other commit on main goes through review.
  stray=$({
    names log --format= --name-only --no-renames "$origin..$tip"
    g rev-list --merges "$origin..$tip"
  } | grep -v '^$' | grep -Ev "$writable" | sort -u | short)
  [[ -z $stray ]] || done_ held "main has unpushed commits outside the writable folders: $stray"
  behind=$(git rev-list --count "$tip..$origin")
  ahead=$(git rev-list --count "$origin..$tip")
  if ((behind)); then
    clash=$(in_the_way "$origin")
    [[ -z $clash ]] || done_ blocked "local content that also changed on origin: $clash"
    new=$origin
    if ((ahead)) && ! replay; then
      drop_worktree
      done_ conflict "couldn't combine the two sides; the clone is as it was: $(head -1 "$state/err")"
    fi
    twins=$(case_twins "$new")
    [[ -z $twins ]] || done_ blocked "names that differ only by case, which this disk can't hold: $twins"
    # Somebody working in the clone meanwhile comes first.
    on_main && [[ $(git rev-parse HEAD) == "$tip" ]] || done_ skipped "the clone changed during the pass"
    # Git itself refuses both of these if they would replace an edit, or an untracked or ignored file.
    if ((ahead)); then
      g checkout -q --no-overwrite-ignore -B main "$new" >/dev/null 2>"$state/err"
    else
      g merge -q --ff-only --no-overwrite-ignore "$new" >/dev/null 2>"$state/err"
    fi || done_ blocked "git won't replace local content: $(tr '\n\t' '  ' <"$state/err" | head -c 300)"
    drop_worktree
    tip=$new
    notes+=" pulled=$behind"
  fi
  ((ahead)) || done_ ok
  # The commit that was checked, not whatever is checked out by now.
  git push -q origin "$tip:refs/heads/main" 2>"$state/err" && done_ ok "pushed=$ahead"
  sleep "$attempt"
done
done_ push-failed "$(grep -m1 . "$state/err")"
