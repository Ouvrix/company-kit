#!/bin/bash
# Every way we know a sync.sh pass could lose what is on this machine: ignored, untracked, staged
# and hidden files, someone else's half-finished git work, people acting while it runs, and a crash
# at every step. Local bare repos only. The groups run side by side. Run: bash test/sync-keeps-local.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export HOME=$tmp/home GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$tmp/shim"
git config --global user.name tester
git config --global user.email tester@example.invalid
git config --global init.defaultBranch main
real_git=$(command -v git)

# A git that can stop the pass before its Nth call ($R/crash-at), or run a script right after
# one subcommand ($R/hook-on, $R/hook), as if a person acted at that moment.
cat >"$tmp/shim/git" <<F
#!/bin/bash
n=\$((\$(cat "\$R/calls" 2>/dev/null || echo 0) + 1)); echo \$n >"\$R/calls"
if [[ \$n == "\$(cat "\$R/crash-at" 2>/dev/null)" ]]; then kill -9 "\$(cat "\$R/st/lock/pid")"; exit 1; fi
sub=""; skip=""
for a in "\$@"; do
  if [[ -n \$skip ]]; then skip=""; continue; fi
  case \$a in -c | -C) skip=1 ;; -*) ;; *) sub=\$a; break ;; esac
done
"$real_git" "\$@"; rc=\$?
if [[ -f \$R/hook-on && \$sub == "\$(cat "\$R/hook-on")" ]]; then
  rm -f "\$R/hook-on"
  (cd "\$R/c" && PATH="${real_git%/*}:/usr/bin:/bin" bash "\$R/hook") >/dev/null 2>&1
fi
exit \$rc
F
printf '#!/bin/bash\nexit 1\n' >"$tmp/shim/pgrep" # no other git is running
chmod +x "$tmp/shim/git" "$tmp/shim/pgrep"
# root <folder>: what follows works in there.
root() { R=$tmp/$1 c=$tmp/$1/c w=$tmp/$1/w st=$tmp/$1/st; mkdir -p "$R"; }

# fresh: a new origin, a clone the other machine writes in (w), and this machine's clone (c).
fresh() {
  rm -rf "$R/origin.git" "$c" "$w" "$st" "$R/calls" "$R/crash-at" "$R/hook-on" "$R/hook"
  git init -q --bare "$R/origin.git"
  git clone -q "$R/origin.git" "$w" 2>/dev/null
  mkdir -p "$w/03-work" "$w/04-memory/_inbox" "$w/00-company"
  printf 'seed\n' >"$w/03-work/T-1.md"
  echo facts >"$w/00-company/facts.md"
  echo prices >"$w/00-company/prices.md"
  echo keep >"$w/04-memory/_inbox/keep.md"
  printf '*.local\n*.localdir/\n' >"$w/.gitignore"
  git -C "$w" add -A && git -C "$w" commit -qm seed && git -C "$w" push -q origin HEAD:main
  git clone -q "$R/origin.git" "$c"
}
# publish <path> <text>: the other machine adds a line and pushes, ignored files included.
publish() {
  git -C "$w" pull -q --rebase
  mkdir -p "$(dirname "$w/$1")"
  echo "$2" >>"$w/$1"
  git -C "$w" add -A && git -C "$w" add -f -- "$1" && git -C "$w" commit -qm "$1" && git -C "$w" push -q origin HEAD:main
}
pass() {
  find "$c/03-work" "$c/04-memory" -type f -exec touch -t 202001010000 {} +
  env -i R="$R" HOME="$HOME" PATH="$tmp/shim:${real_git%/*}:/usr/bin:/bin" /bin/bash "$kit_src/bin/sync.sh" "$c" "$st" >/dev/null 2>&1
}
status() { cut -d' ' -f3 "$st/last" 2>/dev/null; }
on_origin() { git -C "$R/origin.git" show "main:$1" 2>/dev/null; }
# origin_has <text>: some file on origin's main holds the text.
origin_has() { git -C "$R/origin.git" grep -qF -- "$1" main -- && echo yes; }
task() { echo "local task" >"$c/03-work/T-local.md"; }

files() {
echo "# Ignored and untracked files, with something to send"
fresh; echo mine >"$c/x.local"; task; publish x.local theirs; pass
check "an ignored file that also arrives is kept" "$(cat "$c/x.local")" "mine"
check "  status blocked" "$(status)" "blocked"
has "  and it is named" "$(cat "$st/last")" "x.local"
rm "$c/x.local"; pass
check "  once it is moved away, the pass goes through" "$(status) $(cat "$c/x.local")" "ok theirs"

fresh; echo mine >"$c/x.local"; publish x.local theirs; pass
check "the same with nothing to send" "$(cat "$c/x.local") $(status)" "mine blocked"

fresh; mkdir "$c/d.localdir"; echo mine >"$c/d.localdir/a"; task; publish d.localdir theirs; pass
check "an ignored folder where a file arrives is kept" "$(cat "$c/d.localdir/a" 2>&1) $(status)" "mine blocked"

fresh; echo mine >"$c/f.local"; task; publish f.local/a theirs; pass
check "an ignored file where a folder arrives is kept" "$(cat "$c/f.local" 2>&1) $(status)" "mine blocked"

fresh; echo mine >"$c/new.md"; task; publish new.md theirs; pass
check "an untracked file that also arrives is kept" "$(cat "$c/new.md") $(status)" "mine blocked"

fresh; echo mine >"$c/x.local"; task; publish 00-company/facts.md more; pass
check "an ignored file nobody else has doesn't hold it back" "$(cat "$c/x.local") $(status)" "mine ok"

}
staged() {
echo "# Uncommitted and staged work"
fresh; echo half >>"$c/00-company/prices.md"; git -C "$c" add 00-company/prices.md; echo more >>"$c/00-company/prices.md"
task; publish 00-company/facts.md new; pass
check "a staged edit stays staged through a pass that sends and receives" "$(git -C "$c" show :00-company/prices.md | tail -1)" "half"
check "  the unstaged part stays too" "$(tail -1 "$c/00-company/prices.md")" "more"
check "  no stash is left behind" "$(git -C "$c" stash list)" ""
check "  status ok" "$(status)" "ok"

fresh; echo first >"$c/03-work/T-2.md"; git -C "$c" add 03-work/T-2.md; echo second >"$c/03-work/T-2.md"; pass
check "a task staged, then rewritten: the new text is sent" "$(on_origin 03-work/T-2.md)" "second"
check "  and the staged text is kept" "$(cat "$st"/kept/* 2>/dev/null)" "first"

for flag in assume-unchanged skip-worktree; do
  fresh; git -C "$c" update-index --$flag 00-company/facts.md; echo mine >>"$c/00-company/facts.md"
  task; publish 00-company/facts.md theirs; pass
  check "an edit hidden with $flag is kept" "$(tail -1 "$c/00-company/facts.md") $(status)" "mine blocked"
done

if [[ $(git -C "$c" config core.ignorecase) == true ]]; then
  fresh; echo "mine" >"$c/03-work/t-9.md"; publish 03-work/T-9.md theirs; pass; pass
  check "two names that differ by case: this one is kept" "$(cat "$c/03-work/t-9.md") $(status)" "mine blocked"
fi

}
conflicts() {
echo "# Conflicts"
fresh; echo "mine 1" >>"$c/03-work/T-1.md"; git -C "$c" commit -qam one; echo "mine 2" >>"$c/03-work/T-1.md"
publish 03-work/T-1.md theirs; pass
check "two local edits against one of theirs: ok" "$(status)" "ok"
check "  every version is on origin" "$(origin_has 'mine 1')$(origin_has 'mine 2')$(origin_has theirs)" "yesyesyes"

fresh; echo mine >>"$c/03-work/T-1.md"; git -C "$w" mv 03-work/T-1.md 00-company/moved.md
git -C "$w" commit -qm move; git -C "$w" push -q origin HEAD:main; pass
check "their move out of the folder against my edit: mine is kept" "$(tail -1 "$c/03-work/T-1.md") $(status)" "mine ok"
check "  and nothing of mine is sent outside the folders" "$(on_origin 00-company/moved.md)" "seed"

fresh; f='03-work/a "quoted" name.md'; echo mine >"$c/$f"; publish "$f" theirs; pass
check "a name with quotes: both sides kept" "$(status) $(on_origin "$f") $(origin_has mine)" "ok theirs yes"

fresh; for i in $(seq 1 55); do echo "mine $i" >>"$c/03-work/T-1.md"; git -C "$c" commit -qam "$i"; done
publish 03-work/T-1.md theirs; pass
check "a long time offline: 55 clashing commits get through" "$(status) $(origin_has 'mine 55')" "ok yes"

}
others() {
echo "# Someone else's git work in progress"
fresh; echo stashed >>"$c/03-work/T-1.md"; git -C "$c" stash -q; echo other >>"$c/03-work/T-1.md"; git -C "$c" commit -qam other
git -C "$c" stash pop >/dev/null 2>&1; pass
check "a stash pop that conflicted: skipped" "$(status)" "skipped"
check "  the conflict is still there to solve" "$(git -C "$c" ls-files -u | wc -l | tr -d ' ')" "3"
check "  and no markers are sent" "$(origin_has '<<<<<<<')" ""

for op in rebase cherry-pick revert; do
  fresh
  if [[ $op == revert ]]; then
    for i in 1 2; do echo $i >>"$c/00-company/facts.md"; git -C "$c" commit -qam $i; done
    from=HEAD~1
  else
    git -C "$c" checkout -q -b side; echo side >>"$c/00-company/facts.md"; git -C "$c" commit -qam side
    git -C "$c" checkout -q main; echo main >>"$c/00-company/facts.md"; git -C "$c" commit -qam main
    from=side
  fi
  git -C "$c" "$op" $from >/dev/null 2>&1
  echo "solved by hand" >"$c/00-company/facts.md"; git -C "$c" add 00-company/facts.md
  before=$(git -C "$c" status); publish 03-work/T-3.md three; pass
  check "someone's $op, solved but not finished: skipped" "$(status)" "skipped"
  check "  and left as it was" "$(git -C "$c" status)" "$before"
done

}
people() {
echo "# People acting while it runs"
fresh; task; publish 00-company/facts.md new
echo fetch >"$R/hook-on"; echo 'echo mine >>00-company/prices.md; git commit -qam "by hand"' >"$R/hook"; pass
check "a commit made during the fetch isn't sent unreviewed" "$(on_origin 00-company/prices.md)" "prices"
check "  and stays on main" "$(git -C "$c" log --format=%s main | grep -c 'by hand')" "1"

for sub in fetch rebase; do
  fresh; task; publish 00-company/facts.md new
  echo $sub >"$R/hook-on"; echo 'git checkout -q -b side; echo mine >>00-company/prices.md; git commit -qam "by hand"' >"$R/hook"; pass
  check "a branch switched to during the $sub is left alone" "$(git -C "$c" symbolic-ref --short HEAD) $(git -C "$c" log -1 --format=%s)" "side by hand"
  check "  and isn't sent" "$(on_origin 00-company/prices.md)" "prices"
done

fresh; task; publish 00-company/facts.md new
echo rebase >"$R/hook-on"; echo 'echo mine >>00-company/prices.md; git commit -qam "by hand"' >"$R/hook"; pass
check "a commit made during the rebase stays on main" "$(git -C "$c" log --format=%s main | grep -c 'by hand')" "1"

fresh; task; publish x.local theirs
echo fetch >"$R/hook-on"; echo 'echo mine >x.local' >"$R/hook"; pass
check "an ignored file written during the fetch is kept" "$(cat "$c/x.local")" "mine"

fresh; task; publish x.local theirs
echo rebase >"$R/hook-on"; echo 'echo mine >x.local' >"$R/hook"; pass
check "an ignored file written during the rebase is kept" "$(cat "$c/x.local")" "mine"

fresh; task; publish 00-company/facts.md new
echo rebase >"$R/hook-on"; echo 'echo mine >>00-company/facts.md' >"$R/hook"; pass
check "an edit made during the rebase is kept" "$(grep -c mine "$c/00-company/facts.md")" "1"

}
crash() {
echo "# A crash at every step"
# setup_crash: something to send, a clash, an arrival, a staged edit and an ignored file at once.
setup_crash() {
  fresh; task; echo "mine on T-1" >>"$c/03-work/T-1.md"; echo secret >"$c/x.local"
  echo staged >>"$c/00-company/prices.md"; git -C "$c" add 00-company/prices.md
  publish 03-work/T-1.md "theirs on T-1"; publish 00-company/facts.md new
}
setup_crash; pass; total=$(cat "$R/calls")
check "without a crash: ok" "$(status)" "ok"
# Four at a time, each in its own folder.
for shard in 0 1 2 3; do
  (
    root "crash$shard"
    for ((n = shard + 1; n <= total; n += 4)); do
      setup_crash; echo "$n" >"$R/crash-at"; pass; rm -f "$R/crash-at"; pass; pass
      now="$(status) $(on_origin 03-work/T-local.md) $(origin_has 'mine on T-1')$(origin_has 'theirs on T-1') $(cat "$c/x.local")"
      now+=" $(git -C "$c" diff --cached | grep -c '^+staged') $(git -C "$c" stash list)$(git -C "$c" worktree list | wc -l | tr -d ' ') $(tail -1 "$c/00-company/facts.md")"
      if [[ $now == "ok local task yesyes secret 1 1 new" ]]; then echo good; else echo "[call $n: $now]"; fi
    done >"$tmp/shard$shard" 2>/dev/null
  ) &
done
wait
check "stopped before each of its $total git calls, the next passes finish with nothing lost" "$(cat "$tmp"/shard? | sort | uniq -c | sed 's/^ *//')" "$total good"

# Power lost while files were being written: some arrived, one is cut short, one is gone.
fresh; publish 03-work/T-5.md five; publish 03-work/T-1.md theirs; publish 04-memory/_inbox/keep.md theirs
task; echo five >"$c/03-work/T-5.md"; printf 'se' >"$c/03-work/T-1.md"; rm "$c/04-memory/_inbox/keep.md"
touch -t 202001010000 "$c/.git/index.lock"; pass
check "power lost halfway through an arrival: ok" "$(status)" "ok"
check "  origin's files are whole" "$(on_origin 03-work/T-1.md | tail -1) $(on_origin 04-memory/_inbox/keep.md | tail -1) $(on_origin 03-work/T-5.md)" "theirs theirs five"
check "  the local task went out" "$(on_origin 03-work/T-local.md)" "local task"

}
lock() {
echo "# The lock"
fresh; task; mkdir -p "$st/lock"; pass
check "a lock taken this second, with no pid yet, is respected" "$(on_origin 03-work/T-local.md)" ""
touch -t 202001010000 "$st/lock"; pass
check "  an old one is taken over" "$(on_origin 03-work/T-local.md)" "local task"
fresh; task; mkdir -p "$st/lock"; echo $$ >"$st/lock/pid"; touch -t 202001010000 "$st/lock"; pass
check "a lock whose pid now belongs to another program is taken over" "$(on_origin 03-work/T-local.md)" "local task"
}

groups="files staged conflicts others people crash lock"
for g in $groups; do (root "$g"; "$g") >"$tmp/$g.out" 2>&1 & done
wait
for g in $groups; do grep -v 'Killed: 9\|Killed  ' "$tmp/$g.out"; done
fails=$(cat "$tmp"/*.out | grep -c '^FAIL')
finish
