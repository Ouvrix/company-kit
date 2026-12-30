#!/bin/bash
# Tests bin/kit-update.sh: a company takes a new kit and keeps its own files. Made-up kits only.
# Run: bash test/kit-update.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
U=$kit_src/bin/kit-update.sh
N=$tmp/new C=$tmp/acme/kit
mkdir -p "$N/bin" "$N/test" "$C/bin" "$C/acme-mail/lib" "$C/test"
echo new >"$N/doctor.sh"; echo run >"$N/bin/run-job.sh"; chmod +x "$N/bin/run-job.sh"
echo ours >"$N/test/plan.test.sh"; echo fresh >"$N/bin/fresh.sh"; echo same >"$N/README.md"; echo example >"$N/goals.md"
echo old >"$C/doctor.sh"; echo run >"$C/bin/run-job.sh"; echo same >"$C/README.md"; echo retired >"$C/bin/retired.sh"
echo CLIENT_SLUG=acme >"$C/kit.conf"; echo KEY=1 >"$C/kit.conf.local"; echo goals >"$C/goals.md"
echo mail >"$C/acme-mail/lib/send"; echo t1 >"$C/test/acme-one.test.sh"; echo theirs >"$C/test/plan.test.sh"
snap() { (cd "$C" && find . -type f -exec cksum {} + | sort -k3); }
g() { git -c user.name=t -c user.email=t@t -c gc.auto=0 -C "$@"; }
g "$tmp" init -q acme; g "$tmp/acme" add -A; g "$tmp/acme" commit -qm a

was=$(snap)
out=$(bash "$U" "$N" "$C" 2>&1); rc=$?
check "no kit.keep and files of the company's own: exit 3" "$rc" "3"
has "no kit.keep: lists what would go" "$out" "acme-mail/lib/send"
hasnt "no kit.keep: goals.md is never on the list" "$out" "  goals.md"
check "no kit.keep: nothing changed" "$(snap)" "$was"

printf '# ours\nacme-mail/   # the mail tool\n./test/acme-*\r\ntest/plan.test.sh' >"$C/kit.keep"
g "$tmp/acme" add -A; g "$tmp/acme" commit -qm keep
was=$(snap)
out=$(bash "$U" --dry-run "$N" "$C"); rc=$?
check "dry run: exit 0 and nothing changed" "$rc $([[ $(snap) == "$was" ]] && echo same)" "0 same"
has "dry run: says so" "$out" "(dry run)"
out=$(bash "$U" "$N" "$C"); rc=$?
check "update: exit 0" "$rc" "0"
check "kept: a folder, a pattern and the last line with no newline" "$(cat "$C/acme-mail/lib/send" "$C/test/acme-one.test.sh" "$C/test/plan.test.sh" | tr '\n' ' ')" "mail t1 theirs "
has "a kept file that Ouvrix also ships is named" "$out" "keep test/plan.test.sh (yours differs from Ouvrix's)"
check "kept with no line for them: kit.conf, kit.conf.local, goals.md" "$(cat "$C/kit.conf" "$C/kit.conf.local" "$C/goals.md" | tr '\n' ' ')" "CLIENT_SLUG=acme KEY=1 goals "
check "taken: changed and new files" "$(cat "$C/doctor.sh" "$C/bin/fresh.sh" | tr '\n' ' ')" "new fresh "
check "taken: the run bit" "$([[ -x $C/bin/run-job.sh ]] && echo x)" "x"
check "a file Ouvrix retired and nobody keeps is deleted" "$([[ -e $C/bin/retired.sh ]] && echo there || echo gone) $(grep -c '^delete bin/retired.sh$' <<<"$out")" "gone 1"
has "the count" "$(tail -n 1 <<<"$out")" "kit-update: 1 added, 2 changed, 1 deleted, 7 kept"
out=$(bash "$U" "$N" "$C"); check "a second run changes nothing" "$(tail -n 1 <<<"$out")" "kit-update: 0 added, 0 changed, 0 deleted, 7 kept"

# In a git clone, a file git doesn't know is left alone on one side and never shipped from the other.
g "$tmp" init -q new; g "$N" add -A; g "$N" commit -qm n; echo x >"$N/stray"
g "$tmp/acme" add -A; g "$tmp/acme" commit -qm b; echo note >"$C/local-note"
out=$(bash "$U" "$N" "$C"); rc=$?
check "git: a stray file is neither shipped nor deleted" "$rc $([[ -e $C/stray ]] && echo shipped) $(cat "$C/local-note")" "0  note"

# Content git has no copy of is never overwritten or deleted: the update names the file and changes nothing.
echo bin/secret.sh >"$tmp/acme/kit/.gitignore"; printf '\n.gitignore\n' >>"$C/kit.keep"
for f in edited staged hidden gone clean; do echo "old $f" >"$C/bin/$f.sh"; done
g "$tmp/acme" add -A; g "$tmp/acme" commit -qm c
for f in edited staged hidden clean loose secret link; do echo "kit $f" >"$N/bin/$f.sh"; done
g "$N" add bin; g "$N" commit -qm n2
for f in edited staged hidden gone loose secret; do echo "mine $f" >"$C/bin/$f.sh"; done
ln -s /nowhere/mine "$C/bin/link.sh"
g "$tmp/acme" add kit/bin/staged.sh; g "$tmp/acme" update-index --assume-unchanged kit/bin/hidden.sh
was=$(snap)
for a in --dry-run ""; do
  out=$(bash "$U" ${a:+"$a"} "$N" "$C" 2>&1); rc=$?
  check "at risk ${a:-real run}: exit 4 and nothing changed" "$rc $([[ $(snap) == "$was" ]] && echo same) $(readlink "$C/bin/link.sh")" "4 same /nowhere/mine"
done
has "at risk: an untracked file at a new kit file's path is named" "$out" "bin/loose.sh (not in git)"
has "at risk: an ignored file is named" "$out" "bin/secret.sh (ignored by git)"
has "at risk: a locally modified file is named" "$out" "bin/edited.sh (changed since your last commit)"
has "at risk: a staged change is named" "$out" "bin/staged.sh (changed since your last commit)"
has "at risk: a change git status doesn't show is named" "$out" "bin/hidden.sh (changed since your last commit)"
has "at risk: a modified file the update would delete is named" "$out" "bin/gone.sh (changed since your last commit)"
has "at risk: an untracked link is named" "$out" "bin/link.sh (not in git)"
hasnt "at risk: a committed file is not on the list" "$out" "bin/clean.sh"
for f in edited staged hidden gone loose secret link; do echo "bin/$f.sh" >>"$C/kit.keep"; done
out=$(bash "$U" "$N" "$C" 2>&1); rc=$?
check "at risk, then named in kit.keep: exit 0, all kept, the rest updated" "$rc $(cat "$C"/bin/{edited,staged,hidden,gone,loose,secret,clean}.sh | tr '\n' ' ')$(readlink "$C/bin/link.sh")" "0 mine edited mine staged mine hidden mine gone mine loose mine secret kit clean /nowhere/mine"
has "and an untracked kept file is named" "$out" "keep bin/loose.sh (yours differs from Ouvrix's)"
mkdir -p "$tmp/plain"; echo mine >"$tmp/plain/doctor.sh"
out=$(bash "$U" "$N" "$tmp/plain" 2>&1); rc=$?
check "a folder outside git: nothing is overwritten" "$rc $(cat "$tmp/plain/doctor.sh")" "4 mine"
has "a folder outside git: says why" "$out" "doctor.sh (not in git)"

for l in ../secret /etc/x a/../../b; do
  echo "$l" >"$C/kit.keep"; bash "$U" "$N" "$C" >/dev/null 2>&1
  check "kit.keep: $l is refused" "$?" "2"
done
bash "$U" "$tmp" "$C" >/dev/null 2>&1; check "a folder that is no kit is refused" "$?" "2"
bash "$U" "$N" "$N" >/dev/null 2>&1; check "the same folder twice is refused" "$?" "2"
# A kit.conf line the new kit doesn't know would stop every script, so the update refuses and names it.
C2=$tmp/beta/kit; mkdir -p "$C2"; : >"$C2/kit.keep"
printf 'CLIENT_SLUG=beta\nREPO_DIR=/x\nOWN_LINE=zq7value\n' >"$C2/kit.conf"; g "$tmp" init -q beta; g "$tmp/beta" add -A; g "$tmp/beta" commit -qm a
for a in --dry-run ""; do
  out=$(bash "$U" ${a:+"$a"} "$kit_src" "$C2" 2>&1); rc=$?
  check "unknown kit.conf line ${a:-(real run)}: exit 5, nothing changed" "$rc $(find "$C2" -type f | wc -l | tr -d ' ')" "5 2"
  has "unknown kit.conf line ${a:-(real run)}: named" "$out" "kit.conf: OWN_LINE"
  hasnt "unknown kit.conf line ${a:-(real run)}: its value is not printed" "$out" "zq7value"
done
printf 'CLIENT_SLUG=beta\nREPO_DIR=/x\nLEAD_PATH=/y\n' >"$C2/kit.conf"; g "$tmp/beta" commit -qam b
echo OWN_LINE=1 >"$C2/kit.conf.local"
bash "$U" --dry-run "$kit_src" "$C2" >/dev/null 2>&1; check "unknown line in kit.conf.local: exit 5" "$?" "5"
# Two in kit.conf, one of them after a value the reader refuses, and three in kit.conf.local that are no
# NAME=value: made-up tokens, one ending in = as base64 does. One run names all five and shows no value.
printf 'CLIENT_SLUG=beta\nOWN_LINE=zq7value\nLEAD_NAME=a"b\n\nREPO_DIR=/x\nOWN_TWO=zq8value\n' >"$C2/kit.conf"; g "$tmp/beta" commit -qam c
printf '# mine\nzq9madeup"token\nMACHINE_KEY=box\nzq9madeuptoken==\nZQ9MADEUP=\n' >"$C2/kit.conf.local"
out=$(bash "$U" --dry-run "$kit_src" "$C2" 2>&1); check "several unknown lines: exit 5" "$?" "5"
has "several unknown lines: all named, in both files" "$out" "unknown line in $C2/kit.conf: OWN_LINE, OWN_TWO; $C2/kit.conf.local: line 2, line 4, line 5"
hasnt "several unknown lines: no value or token is printed" "$(tr '[:upper:]' '[:lower:]' <<<"$out")" "zq"
# Each kind of token as the only bad line, so nothing before it stops the reader first.
printf 'CLIENT_SLUG=beta\nREPO_DIR=/x\n' >"$C2/kit.conf"; mv "$C2/kit.conf.local" "$tmp/five"
for l in zq9madeuptoken 'zq9madeup"token' zq9madeuptoken== ZQ9MADEUP= zq9made=uptoken; do
  echo "$l" >"$C2/kit.conf.local"
  out=$(KIT_CONF=$C2/kit.conf bash "$kit_src/doctor.sh" --fails 2>&1; bash "$U" --dry-run "$kit_src" "$C2" 2>&1)
  check "a made-up token alone ($l): both name line 1, neither shows it" "$(grep -c 'kit.conf.local: line 1$' <<<"$out") $(grep -ci zq <<<"$out")" "2 0"
done
mv "$tmp/five" "$C2/kit.conf.local"; g "$tmp/beta" checkout -q kit/kit.conf
# Every other script says it through the same reader: the doctor, the keeper and the medic, on screen and in what they write.
mkdir -p "$tmp/home"
for s in "doctor.sh --fails" "doctor.sh --fails --record" "bin/keeper.sh --print-cmd" "bin/medic.sh start" "bin/run-job.sh medic" "bin/heartbeat.sh"; do
  # shellcheck disable=SC2086 # a script and its arguments
  out=$(cd "$kit_src" && HOME=$tmp/home KIT_CONF=$C2/kit.conf bash $s 2>&1); rc=$?
  has "$s: stops and names the lines" "$rc $out" "kit.conf.local: line 2, line 4, line 5"
  hasnt "$s: no value or token is printed" "$(tr '[:upper:]' '[:lower:]' <<<"$out")" "zq"
done
check "and none of them wrote one to a file" "$(grep -rliE 'zq[789]' "$tmp/home" | grep -c .)" "0"
printf 'CLIENT_SLUG=beta\nREPO_DIR=/x\nLEAD_PATH=/y\n' >"$C2/kit.conf"; g "$tmp/beta" commit -qam d
rm "$C2/kit.conf.local"
bash "$U" --dry-run "$kit_src" "$C2" >/dev/null 2>&1; check "every line known: goes on" "$?" "0"

finish
