#!/bin/bash
# Tests sync-service.sh and sync.sh in a scratch HOME against local bare repos, with a fake
# launchctl: no timer is loaded. Whatever launchd would start is run exactly as its plist names it,
# with only the plist's environment. GitHub is a bare repo behind a fake ssh and a fake HTTPS
# transport, which can answer launchd and the caller's shell differently.
# Run: bash test/sync-service.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export HOME=$tmp/home GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$tmp/fake"
git config --global user.name tester
git config --global user.email tester@example.invalid
git config --global init.defaultBranch main
# run-plist <plist>: start its program as launchd would.
cat >"$tmp/fake/run-plist" <<F
#!/bin/bash
nl=\$'\n' as='</string><string>' ks='</key><string>' sk='</string><key>'
a=\$(sed -n 's|.*<key>ProgramArguments</key><array><string>\(.*\)</string></array>.*|\1|p' "\$1")
e=\$(sed -n 's|.*<key>EnvironmentVariables</key><dict><key>\(.*\)</string></dict>.*|\1|p' "\$1")
e=\${e//"\$ks"/=}
all=()
while IFS= read -r l; do all+=("\$l"); done <<<"\${e//"\$sk"/\$nl}\$nl\${a//"\$as"/\$nl}"
exec env -i IN_LAUNCHD=1 GIT_CONFIG_NOSYSTEM=1 GIT_EXEC_PATH="$tmp/exec" "\${all[@]}"
F
cat >"$tmp/fake/launchctl" <<F
#!/bin/bash
echo "\$*" >>"$tmp/launchctl-calls"
label=\${2##*/}
case \$1 in
bootstrap)
  [[ ! -e "$tmp/no-session" ]] || { echo "Bootstrap failed: 125: Domain does not support specified action" >&2; exit 125; }
  label=\$(sed -n 's|.*<key>Label</key><string>\([^<]*\)<.*|\1|p' "\$3")
  # refuse-service holds how many times launchd refuses the service itself, the proof aside.
  n=\$(cat "$tmp/refuse-service" 2>/dev/null || echo 0)
  if [[ \$label != *proof* ]] && ((n > 0)); then echo \$((n - 1)) >"$tmp/refuse-service"; echo "Bootstrap failed: 5" >&2; exit 5; fi
  touch "$tmp/loaded.\$label"
  # Only the sign-in proof runs by itself; the test starts each sync pass.
  [[ \$label != *proof* || -e "$tmp/launchd-stuck" ]] || "$tmp/fake/run-plist" "\$3" >/dev/null 2>&1 &
  ;;
bootout) [[ -e "$tmp/wont-stop" && \$label != *proof* ]] || rm -f "$tmp/loaded.\$label" ;;
print) [[ -e "$tmp/loaded.\$label" ]] ;;
esac
F
mkdir -p "$tmp/exec"
ln -s "$(git --exec-path)"/* "$tmp/exec/"
rm -f "$tmp/exec/git-remote-https"
# HTTPS to GitHub: needs the password from the clone's own credential helper, and leave to push.
cat >"$tmp/exec/git-remote-https" <<F
#!/bin/bash
echo "\$2" >>"$tmp/https-calls"
while IFS= read -r line; do
  case \$line in
  capabilities) printf 'connect\n\n' ;;
  "connect git-"*)
    pw=\$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill 2>/dev/null | sed -n 's/^password=//p')
    [[ \$pw == good ]] || { echo "fatal: Authentication failed for '\$2'" >&2; exit 128; }
    [[ \$line == *upload-pack || -e "$tmp/https-push" ]] || { echo "remote: Permission to Acme/agents.git denied" >&2; exit 128; }
    echo
    exec git "\${line#connect git-}" "$tmp/github.git"
    ;;
  esac
done
F
# SSH to GitHub: works in the caller's shell, and in launchd only when the test says so.
cat >"$tmp/fake/ssh" <<F
#!/bin/bash
[[ -z \${IN_LAUNCHD:-} || -e "$tmp/ssh-in-launchd" ]] || { echo "git@github.com: Permission denied (publickey)." >&2; exit 255; }
cmd=\${*: -1}; cmd=\${cmd%% *}
exec git "\${cmd#git-}" "$tmp/github.git"
F
# shellcheck disable=SC2016 # the helper expands it
printf '#!/bin/bash\n[[ $1 != get ]] || printf "username=tester\\npassword=%%s\\n" "$(cat "%s/password")"\n' "$tmp" >"$tmp/fake/helper"
chmod +x "$tmp"/fake/* "$tmp/exec/git-remote-https"
git config --global core.sshCommand "$tmp/fake/ssh"
git config --global ssh.variant ssh
git config --global credential.helper "" # so that no helper of this machine's is ever asked
git config --global --add credential.helper "$tmp/fake/helper"
export LAUNCHCTL=$tmp/fake/launchctl SYNC_PROOF_SECONDS=8
# Run from a copy with no kit.conf: a company's own kit has one, and it would win over the scratch repo's.
mkdir "$tmp/kit"; cp -R "$kit_src/bin" "$kit_src/lib" "$tmp/kit/"
S=$tmp/kit/bin/sync-service.sh

git init -q --bare "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/writer" 2>/dev/null
w=$tmp/writer
mkdir -p "$w/03-work" "$w/04-memory/_inbox" "$w/00-company"
printf -- '- seed\n' >"$w/03-work/T-1.md"
echo facts >"$w/00-company/facts.md"
echo keep >"$w/04-memory/_inbox/keep.md"
git -C "$w" add -A && git -C "$w" commit -qm seed && git -C "$w" push -q origin HEAD:main
git clone -q "$tmp/origin.git" "$HOME/client-agents"
c=$HOME/client-agents
st=$HOME/.coworker/sync/client-agents
plist=$HOME/Library/LaunchAgents/com.ouvrix.sync.client-agents.plist

# publish <path> <text>: the other machine adds a line and pushes.
publish() {
  git -C "$w" pull -q --rebase
  mkdir -p "$(dirname "$w/$1")"
  echo "$2" >>"$w/$1"
  git -C "$w" add -A && git -C "$w" commit -qm "$1" && git -C "$w" push -q origin HEAD:main
}
# pass: one run as launchd would start it. Fresh files are aged past the 5-second hold first.
pass() {
  find "$c" -path "$c/.git" -prune -o -type f -exec touch -t 202001010000 {} +
  "$tmp/fake/run-plist" "$plist"
}
status() { cut -d' ' -f3 "$st/last"; }
on_origin() { git -C "$tmp/origin.git" show "main:$1" 2>/dev/null; }

out=$(bash "$S" check "$c" 2>&1)
rc=$?
check "check before install: exit 1" "$rc" "1"
has "  says not working" "$out" "NOT WORKING"

git -C "$c" remote set-url origin "$tmp/nowhere.git"
out=$(bash "$S" install "$c" 2>&1)
rc=$?
check "install with an unreadable origin: refused" "$rc" "1"
check "  and writes nothing" "$([[ -e $plist || -e $st/sync.sh ]] && echo written)" ""
git -C "$c" remote set-url origin "$tmp/origin.git"

out=$(bash "$S" install "$c" 2>&1)
rc=$?
check "install: exit 0" "$rc" "0"
check "  copies the script" "$(cmp -s "$st/sync.sh" "$kit_src/bin/sync.sh" && echo same)" "same"
has "  runs every minute" "$(cat "$plist")" "<key>StartInterval</key><integer>60</integer>"
has "  loads the agent" "$(cat "$tmp/launchctl-calls")" "bootstrap gui/$(id -u) $plist"
if command -v plutil >/dev/null; then check "  the plist is valid" "$(plutil -lint "$plist" >/dev/null && echo yes)" "yes"; fi

publish 03-work/T-2.md "a task from the other machine"
pass
check "a task pushed elsewhere arrives" "$(cat "$c/03-work/T-2.md")" "a task from the other machine"
check "  status ok" "$(status)" "ok"
out=$(bash "$S" check "$c" 2>&1)
rc=$?
check "check after a good run: exit 0" "$rc" "0"
check "  says working" "$(tail -1 <<<"$out")" "WORKING"
has "  and names the last good pass" "$out" "last good pass: "

touch -t 202001010000 "$st/last-good"
out=$(bash "$S" check "$c" 2>&1)
check "check when the last good pass is old: NOT WORKING" "$? $(tail -1 <<<"$out")" "1 NOT WORKING"
rm "$st/last-good"
out=$(bash "$S" check "$c" 2>&1)
check "check with no good pass yet: NOT WORKING" "$? $(tail -1 <<<"$out")" "1 NOT WORKING"
pass
git -C "$c" remote set-url origin "$tmp/nowhere.git"
pass
touch -t 202001010000 "$st/last-good"
out=$(bash "$S" check "$c" 2>&1)
check "passes run but none is good any more: NOT WORKING" "$? $(tail -1 <<<"$out")" "1 NOT WORKING"
has "  says why" "$out" "offline"
git -C "$c" remote set-url origin "$tmp/origin.git"
pass

echo "a note" >"$c/04-memory/_inbox/alex.md"
echo "local task" >"$c/03-work/T 3 [x].md"
pass
check "a local task is pushed" "$(on_origin '03-work/T 3 [x].md')" "local task"
check "a local memory note is pushed" "$(on_origin 04-memory/_inbox/alex.md)" "a note"

echo "half-made edit" >>"$c/00-company/facts.md"
git -C "$c" add 00-company/facts.md
echo "another task" >"$c/03-work/T-4.md"
publish 03-work/T-5.md five
pass
check "an uncommitted definition edit stays" "$(tail -1 "$c/00-company/facts.md")" "half-made edit"
check "  still uncommitted" "$(git -C "$c" diff HEAD --name-only)" "00-company/facts.md"
check "  and never pushed" "$(on_origin 00-company/facts.md)" "facts"
check "  while the task goes out" "$(on_origin 03-work/T-4.md)" "another task"
check "  and the incoming one arrives" "$(cat "$c/03-work/T-5.md")" "five"

publish 00-company/facts.md "changed elsewhere"
pass
check "an edit to a file that changed on origin: blocked" "$(status)" "blocked"
check "  the edit is kept" "$(tail -1 "$c/00-company/facts.md")" "half-made edit"
git -C "$c" reset -q && git -C "$c" checkout -q -- 00-company/facts.md
pass
check "  and it syncs once the edit is gone" "$(tail -1 "$c/00-company/facts.md")" "changed elsewhere"

publish 03-work/T-1.md "- from the writer"
echo "- from this box" >>"$c/03-work/T-1.md"
pass
check "both edit one task: status ok" "$(status)" "ok"
check "  origin's line stays at the path" "$(tail -1 "$c/03-work/T-1.md")" "- from the writer"
note=$(git -C "$tmp/origin.git" ls-tree -r --name-only main -- 03-work/_conflicts)
has "  this box's version is kept in a note" "$(on_origin "$note")" "- from this box"
hasnt "  with no conflict markers" "$(cat "$c/03-work/T-1.md")" "<<<<<<<"

git -C "$c" checkout -q -b side
publish 03-work/T-6.md six
pass
check "on another branch: skipped" "$(status)" "skipped"
check "  and nothing arrives there" "$([[ -e $c/03-work/T-6.md ]] && echo arrived)" ""
git -C "$c" checkout -q main

echo "unreviewed" >>"$c/00-company/facts.md"
git -C "$c" commit -qam "stray commit on main"
pass
check "a stray commit on main: held" "$(status)" "held"
check "  and not pushed" "$(on_origin 00-company/facts.md | grep -c unreviewed)" "0"
git -C "$c" reset -q --hard HEAD~1

echo "just written" >"$c/03-work/T-7.md"
"$tmp/fake/run-plist" "$plist"
check "a file written this second waits" "$(on_origin 03-work/T-7.md)" ""

out=$(bash "$S" undo "$c" 2>&1)
rc=$?
check "undo: exit 0" "$rc" "0"
check "  unloads" "$(ls "$tmp"/loaded.* 2>/dev/null)" ""
check "  removes the plist and the copy" "$([[ -e $plist || -e $st/sync.sh ]] && echo left)" ""
check "  keeps the log and the clone" "$([[ -f $st/sync.log && -f $c/03-work/T-1.md ]] && echo kept)" "kept"

echo "# The sign-in is proved from launchd, not from this shell"
git clone -q --bare "$tmp/origin.git" "$tmp/github.git"
git -C "$w" remote set-url origin "$tmp/github.git"
git clone -q "$tmp/github.git" "$HOME/gh-agents"
c=$HOME/gh-agents st=$HOME/.coworker/sync/gh-agents
plist=$HOME/Library/LaunchAgents/com.ouvrix.sync.gh-agents.plist
git -C "$c" remote set-url origin git@github.com:Acme/agents.git
on_github() { git -C "$tmp/github.git" show "main:$1" 2>/dev/null; }
installed() { ls "$plist" "$st/sync.sh" "$tmp"/loaded.* "$HOME"/Library/LaunchAgents/*proof* 2>/dev/null; }
config_sum() { cat "$c/.git/config" "$HOME/.gitconfig" | cksum; }
before=$(config_sum)

echo wrong >"$tmp/password"
check "this shell can read main over SSH" "$(git -C "$c" ls-remote origin main | wc -l | tr -d ' ')" "1"
out=$(bash "$S" install "$c" 2>&1)
check "launchd can't, by either sign-in: refused" "$?" "1"
has "  names the HTTPS failure" "$out" "Authentication failed"
has "  names the SSH failure" "$out" "Permission denied (publickey)"
check "  nothing is installed or left loaded" "$(installed)" ""

echo good >"$tmp/password"; touch "$tmp/https-push"
for url in git@github.com:Acme/agents.git ssh://git@github.com/Acme/agents.git ssh://git@ssh.github.com:443/Acme/agents.git; do
  git -C "$c" remote set-url origin "$url"
  before=$(config_sum)
  : >"$tmp/https-calls"
  out=$(bash "$S" install "$c" 2>&1)
  check "SSH refused in launchd, HTTPS works: installed ($url)" "$?" "0"
  check "  asks GitHub over HTTPS for the same repo" "$(sort -u "$tmp/https-calls")" "https://github.com/Acme/agents.git"
  has "  sets it in the LaunchAgent's environment" "$(cat "$plist")" "<key>GIT_CONFIG_COUNT</key>"
done
publish 03-work/T-20.md twenty
echo "local task" >"$c/03-work/T-21.md"
pass
check "  a pass fetches and pushes that way" "$(status) $(cat "$c/03-work/T-20.md") $(on_github 03-work/T-21.md)" "ok twenty local task"
has "  check names the sign-in" "$(bash "$S" check "$c" 2>&1)" "sign-in: HTTPS"
check "  the clone's and the user's git config are unchanged" "$(config_sum)" "$before"
if command -v plutil >/dev/null; then check "  the plist is valid" "$(plutil -lint "$plist" >/dev/null && echo yes)" "yes"; fi

echo wrong >"$tmp/password"
out=$(bash "$S" install "$c" 2>&1)
check "a failed install over a working one: refused" "$?" "1"
check "  the earlier one stays as it was" "$([[ -e $tmp/loaded.com.ouvrix.sync.gh-agents ]] && grep -c GIT_CONFIG_COUNT "$plist")" "1"
has "  and it says so" "$out" "earlier install"
bash "$S" undo "$c" >/dev/null

git -C "$c" remote set-url origin git@github.com:Acme/agents.git
touch "$tmp/ssh-in-launchd"
out=$(bash "$S" install "$c" 2>&1)
check "HTTPS refused, SSH works in launchd: installed" "$?" "0"
hasnt "  and it keeps SSH" "$(cat "$plist")" "GIT_CONFIG_COUNT"
publish 03-work/T-22.md twenty-two; pass
check "  a pass works" "$(status) $(cat "$c/03-work/T-22.md")" "ok twenty-two"
bash "$S" undo "$c" >/dev/null

echo good >"$tmp/password"; rm "$tmp/https-push"
out=$(bash "$S" install "$c" 2>&1)
check "HTTPS can only read, SSH can push: SSH" "$? $(grep -c GIT_CONFIG_COUNT "$plist")" "0 0"
bash "$S" undo "$c" >/dev/null
rm "$tmp/ssh-in-launchd"
out=$(bash "$S" install "$c" 2>&1)
check "HTTPS can only read, SSH refused: installed over HTTPS" "$? $(grep -c GIT_CONFIG_COUNT "$plist")" "0 1"
has "  and warns that nothing can be sent" "$out" "warning: this sign-in can't push"
check "  the proof leaves no branch on GitHub" "$(git -C "$tmp/github.git" for-each-ref --format='%(refname)')" "refs/heads/main"
bash "$S" undo "$c" >/dev/null
touch "$tmp/https-push"

# Someone who fetches over HTTPS and pushes over SSH, by their own git config.
git -C "$c" remote set-url origin https://github.com/Acme/agents.git
git config --global url.git@github.com:.pushInsteadOf https://github.com/
bash "$S" install "$c" >/dev/null 2>&1
echo out >"$c/03-work/T-23.md"; pass
check "a push rewritten to SSH goes over HTTPS too" "$(status) $(on_github 03-work/T-23.md)" "ok out"
bash "$S" undo "$c" >/dev/null
git config --global --unset url.git@github.com:.pushInsteadOf

touch "$tmp/no-session"
out=$(bash "$S" install "$c" 2>&1)
check "nobody logged in at the screen: refused, nothing installed" "$? $(installed)" "1 "
has "  says so" "$out" "logged in"
rm "$tmp/no-session"; touch "$tmp/launchd-stuck"
out=$(SYNC_PROOF_SECONDS=1 bash "$S" install "$c" 2>&1)
check "launchd never answers: refused, nothing installed" "$? $(installed)" "1 "
has "  says so" "$out" "no answer"
rm "$tmp/launchd-stuck"

# launchd starts the proof but refuses the service: an earlier install comes back as it was.
svc=$tmp/loaded.com.ouvrix.sync.gh-agents; st=$HOME/.coworker/sync/gh-agents
bash "$S" undo "$c" >/dev/null 2>&1; echo 1 >"$tmp/refuse-service"
out=$(bash "$S" install "$c" 2>&1)
check "service refused, first install: exit 1, nothing left" "$? $([[ -e $svc || -e $plist || -e $st/sync.sh ]] && echo left)" "1 "
has "  and it says so" "$out" "nothing was installed"
rm -f "$tmp/refuse-service"; bash "$S" install "$c" >/dev/null 2>&1
echo "# earlier version" >>"$st/sync.sh"; before=$(cat "$plist" "$st/sync.sh" | cksum); echo 1 >"$tmp/refuse-service"
out=$(bash "$S" install "$c" --send 03-work 2>&1)
check "service refused, reinstall: exit 1, the earlier one is loaded again" "$? $([[ -e $svc ]] && echo loaded)" "1 loaded"
check "  with its own plist and script" "$(cat "$plist" "$st/sync.sh" 2>/dev/null | cksum)" "$before"
has "  and it says so" "$out" "The earlier install is running again"
echo 2 >"$tmp/refuse-service"
out=$(bash "$S" install "$c" 2>&1)
check "refused twice: exit 1, not loaded" "$? $([[ -e $svc ]] && echo loaded)" "1 "
has "  and it says nothing syncs now" "$out" "nothing syncs now"
rm -f "$tmp/refuse-service"; bash "$S" install "$c" >/dev/null 2>&1
check "  the next install works" "$([[ -e $svc ]] && echo loaded)" "loaded"
touch "$tmp/no-session"
has "proof refused on a reinstall: says the earlier one stays" "$(bash "$S" install "$c" 2>&1)" "The earlier install is as it was"
rm -f "$tmp/no-session"; before=$(cat "$plist" "$st/sync.sh" | cksum); touch "$tmp/wont-stop"
out=$(bash "$S" install "$c" 2>&1)
check "the earlier service won't stop: exit 1, still loaded, files as they were" \
  "$? $([[ -e $svc ]] && echo loaded) $(cat "$plist" "$st/sync.sh" | cksum) $([[ -e $st/earlier ]] && echo left)" "1 loaded $before "
has "  and it says it may still stop" "$out" "may still stop, and then nothing syncs: run install again in a minute"
hasnt "  and doesn't promise that nothing changed" "$out" "nothing was changed"
rm -f "$tmp/wont-stop" "$svc" # it stops late, after install gave up
bash "$S" install "$c" >/dev/null 2>&1
check "  it stopped late: the next install works" "$? $([[ -e $svc ]] && echo loaded)" "0 loaded"
rm "$st/sync.sh"; bash "$S" install "$c" >/dev/null 2>&1
check "an earlier install with its script gone is repaired" "$? $([[ -e $svc && -e $st/sync.sh ]] && echo loaded)" "0 loaded"
bash "$S" undo "$c" >/dev/null

echo "# The folders sent up"
# shellcheck disable=SC2088 # a literal ~
for bad in . ./ / .. ../x 03-work/../.. 03-work/.. /tmp /03-work '~/x' ./03-work 03-work//x .git .git/hooks .github 'a*' '03-work ..' '03-work .' ':/' '-x' '00-company&'; do
  out=$(bash "$S" install "$c" --send "$bad" 2>&1)
  check "--send '$bad': refused, nothing installed" "$? $(installed)" "1 "
done
out=$(bash "$S" install "$c" --send "00-company 03-work 04-memory" 2>&1)
check "every folder in the repo: refused" "$? $(installed)" "1 "
out=$(bash "$S" install "$c" --send "03-WORK" 2>&1)
check "a folder whose capitals differ from the repo's: refused" "$? $(installed)" "1 "
out=$(bash "$S" install "$c" --send "" 2>&1)
check "an empty --send: refused" "$? $(installed)" "1 "

publish 03-plans/P-1.md seed
git -C "$c" pull -q "$tmp/github.git" main
out=$(bash "$S" install "$c" --send "03-plans/ 05.notes/in" 2>&1)
check "a company's own folders: installed" "$?" "0"
has "  warns about one that doesn't exist yet" "$out" "no 05.notes/in/"
has "  check names them" "$(bash "$S" check "$c" 2>&1)" "sends up: 03-plans 05.notes/in"
mkdir -p "$c/05.notes/in" "$c/05xnotes/in"
echo p2 >"$c/03-plans/P-2.md"; echo n >"$c/05.notes/in/n.md"; echo x >"$c/05xnotes/in/x.md"; echo t >"$c/03-work/T-30.md"
publish 03-plans/P-1.md theirs; echo mine >>"$c/03-plans/P-1.md"
pass
check "  they are sent" "$(status) $(on_github 03-plans/P-2.md) $(on_github 05.notes/in/n.md)" "ok p2 n"
check "  nothing else is, 03-work/ included" "$(on_github 03-work/T-30.md)$(on_github 05xnotes/in/x.md)" ""
check "  a conflict note goes in the first of them" "$(git -C "$tmp/github.git" ls-tree -r --name-only main | grep -c '^03-plans/_conflicts/')" "1"
has "  and check counts it" "$(bash "$S" check "$c" 2>&1)" "open conflict notes: 1"
bash "$S" install "$c" >/dev/null 2>&1
has "installing again keeps them" "$(bash "$S" check "$c" 2>&1)" "sends up: 03-plans 05.notes/in"
bash "$S" undo "$c" >/dev/null

mkdir -p "$c/kit"
printf 'CLIENT_SLUG=acme\nSYNC_FOLDERS=03-work\n' >"$c/kit/kit.conf"
bash "$S" install "$c" >/dev/null 2>&1
has "kit.conf in the company's repo names them" "$(bash "$S" check "$c" 2>&1)" "sends up: 03-work"
echo 'SYNC_FOLDERS=03-plans' >"$c/kit/kit.conf.local"
bash "$S" install "$c" >/dev/null 2>&1
has "  kit.conf.local wins" "$(bash "$S" check "$c" 2>&1)" "sends up: 03-plans"
bash "$S" install "$c" --send 04-memory/_inbox >/dev/null 2>&1
has "  and --send wins over both" "$(bash "$S" check "$c" 2>&1)" "sends up: 04-memory/_inbox"
bash "$S" undo "$c" >/dev/null
echo 'SYNC_FOLDERS=..' >"$c/kit/kit.conf.local"
out=$(bash "$S" install "$c" 2>&1)
check "a bad line in kit.conf.local: refused" "$? $(installed)" "1 "
rm -r "$c/kit"
bash "$S" install "$c" >/dev/null 2>&1
has "with nothing named: today's two" "$(bash "$S" check "$c" 2>&1)" "sends up: 03-work 04-memory/_inbox"
sed 's|<key>SYNC_FOLDERS</key><string>[^<]*|<key>SYNC_FOLDERS</key><string>.|' "$plist" >"$tmp/p" && cp "$tmp/p" "$plist"
echo unreviewed >>"$c/00-company/facts.md"; pass
check "a pass told to send the whole repo refuses" "$(status) $(on_github 00-company/facts.md | grep -c unreviewed)" "error 0"
KIT_CONF=$tmp/kit.conf
write_conf "$KIT_CONF" "SYNC_FOLDERS=03-plans"
check "the kit's other scripts accept SYNC_FOLDERS" "$(. "$kit_src/lib/common.sh"; conf_load 2>&1 && echo "$SYNC_FOLDERS")" "03-plans"
finish
