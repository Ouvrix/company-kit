#!/bin/bash
# Tests the tailnet-setup skill's tailnet.sh with a fake tailscale, op and curl: the check says
# WORKS only when the machine is on the company tailnet, tagged, and Ouvrix reached it there; join
# keeps the old profile and never puts the secret on a command line; apply-policy validates first;
# bootstrap, share, end-setup, add-computer and finish do the rest with no person's steps.
# Run: bash test/tailnet-setup.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
# The skill: .claude/skills/ beside the kit in a company's repo, the template's in Ouvrix's repo.
skill=$kit_src/../.claude/skills/tailnet-setup
[[ -d $skill ]] || skill=$kit_src/../company-template/.claude/skills/tailnet-setup
TN=$skill/tailnet.sh
check "the skill and its script exist" "$([[ -f $skill/SKILL.md && -f $TN && -f $skill/policy.hujson ]] && echo yes)" "yes"

T=$tmp/t; mkdir -p "$T" "$tmp/fake"; export T
cat >"$tmp/fake/tailscale" <<'F'
#!/bin/bash
echo "$*" >>"$T/ts-calls"
case $1 in
status) cat "$T/status.json" ;;
switch) if [[ ${2:-} == --list ]]; then cat "$T/profiles"; else echo "switched $2" >>"$T/ts-calls"; fi ;;
login) for a in "$@"; do [[ $a == --auth-key=file:* ]] && cat "${a#--auth-key=file:}" >"$T/key-seen"; done
  cp "$T/status-after.json" "$T/status.json" ;;
*) exit 1 ;;
esac
F
cat >"$tmp/fake/op" <<'F'
#!/bin/bash
echo "$*" >>"$T/op-calls"
case $1 in
item) case $2 in
  get) [[ -e "$T/have-$3" ]] ;;
  create) while (($#)); do [[ $1 == --template ]] && cat "$2" >>"$T/op-created"; shift; done; echo '{}' ;;
  delete) echo "deleted $3" >>"$T/op-deleted" ;;
  esac; exit ;;
esac
case $2 in *setup*) echo "tskey-api-kAPI1-USERSECRET" ;; *username) echo "client-id-1" ;; *credential) echo "tskey-client-SECRET" ;; *) exit 1 ;; esac
F
cat >"$tmp/fake/curl" <<'F'
#!/bin/bash
# Logs argv and stdin apart, answers by path; -o and -w as curl does.
echo "ARGS $*" >>"$T/curl-calls"; cat >>"$T/curl-stdin"
out=""; w=""; url=""
method=GET
while (($#)); do case $1 in -o) out=$2; shift ;; -w) w=$2; shift ;; -X) method=$2; shift ;; --data-binary) cat "${2#@}" >>"$T/curl-bodies"; echo >>"$T/curl-bodies"; shift ;; -H|-K) shift ;; http*) url=$1 ;; esac; shift; done
echo "$method $url" >>"$T/curl-urls"
case $url in
*/user-invites) [[ $method == GET ]] && body='[]' || body='[{"id":"1"}]' ;;
*/device-invites) body='[{"id":"2"}]' ;;
*/devices) body='{"devices":[{"hostname":"anna-mac","addresses":["100.101.9.9"],"os":"macOS","tags":["tag:employee-mac"]}]}' ;;
*/oauth/token) body='{"access_token":"tok-123"}' ;;
*/acl/validate) body=$(cat "$T/validate" 2>/dev/null || echo '{}') ;;
*/acl) body='' ;;
*/keys) body='{"id":"kCLIENT1","key":"tskey-auth-ONEOFF"}' ;;
*/keys/*) body='{}' ;;
*) body='{}' ;;
esac
if [[ -n $out ]]; then printf '%s' "$body" >"$out"; else printf '%s' "$body"; fi
[[ -n $w ]] && printf '200'
exit 0
F
chmod +x "$tmp/fake/"*
st() { # st <file> <tailnet> <ip> <tags-json>
  printf '{"BackendState":"Running","CurrentTailnet":{"Name":"%s"},"Self":{"ID":"nSELF1","TailscaleIPs":["%s","fd7a::1"],"Tags":%s}}' "$2" "$3" "$4" >"$1"
}
cat >"$tmp/tailnet.conf" <<C
TAILNET_NAME=acme.com
POLICY_ID_REF="op://V/Tailscale - policy client/username"
POLICY_SECRET_REF="op://V/Tailscale - policy client/credential"
KEYS_ID_REF="op://V/Tailscale - keys client/username"
KEYS_SECRET_REF="op://V/Tailscale - keys client/credential"
VAULT=V
SETUP_TOKEN_REF="op://V/Tailscale - setup token/credential"
OUVRIX_ADMINS="admin@ouvrix.example"
OUVRIX_SHARE_TO="admin@ouvrix.example"
C
export TAILNET_CONF=$tmp/tailnet.conf TAILNET_TS=$tmp/fake/tailscale TAILNET_OP=$tmp/fake/op \
  TAILNET_CURL=$tmp/fake/curl TAILNET_STATE=$tmp/state TAILNET_API=https://api.example
S=$tmp/state
printf 'ID    Tailnet      Account\nc94d  ouvrix.com   admin@ouvrix.com*\n' >"$T/profiles"

# --- Still on Ouvrix's tailnet: NOT YET.
st "$T/status.json" ouvrix.com 100.69.43.73 null
out=$(bash "$TN" check); rc=$?
check "check on the old tailnet: exit 1" "$rc" "1"
has "  names the company tailnet as missing" "$out" "NOT YET: on the company tailnet acme.com (now: ouvrix.com)"

# --- Join: keeps the old profile, key by file, tagged, secret never in argv.
st "$T/status-after.json" acme.com 100.101.1.2 '["tag:always-on"]'
export TAILNET_GUARD_SECS=3600
: >"$T/curl-urls"
out=$(bash "$TN" join); rc=$?
check "join: exit 0" "$rc" "0"
has "  shares the machine with Ouvrix right after the switch" "$(cat "$T/curl-urls")" "POST https://api.example/api/v2/device/nSELF1/device-invites"
has "  arms the guard" "$out" "guard armed: unless Ouvrix reaches 100.101.1.2 within 60 min"
check "  the watchdog runs" "$(kill -0 "$(cat "$S/watchdog.pid")" 2>/dev/null && echo yes)" "yes"
kill "$(cat "$S/watchdog.pid")" 2>/dev/null
has "  says where it joined" "$out" "joined: acme.com as 100.101.1.2 (tag:always-on)"
check "  remembers the old profile" "$(cat "$S/old-profile")" "c94d"
check "  the key file held the secret, pre-approved, not ephemeral" "$(cat "$T/key-seen")" "tskey-client-SECRET?ephemeral=false&preauthorized=true"
has "  login is tagged" "$(cat "$T/ts-calls")" "--advertise-tags=tag:always-on"
hasnt "  the secret is not on tailscale's command line" "$(cat "$T/ts-calls")" "SECRET"
check "  the key file is removed" "$(find "$S" -name 'key.*' | grep -c .)" "0"
out=$(bash "$TN" join); has "join again: nothing to do" "$out" "already on acme.com"

# --- On the tailnet, tagged, but Ouvrix has not reached it.
out=$(bash "$TN" check); rc=$?
check "check with no marker: exit 1" "$rc" "1"
has "  names the reach check" "$out" "NOT YET: Ouvrix reached this machine (no marker yet"
has "  the rest passes" "$out" "ok   tagged tag:always-on"

# --- A marker for the old address does not count.
echo "100.88.0.5 51000 100.69.43.73 22" >"$S/ouvrix-ok"
out=$(bash "$TN" check); has "marker for the old address: NOT YET" "$out" "marker names 100.69.43.73, not 100.101.1.2"
# --- A marker from outside the tailnet does not count.
echo "203.0.113.9 51000 100.101.1.2 22" >"$S/ouvrix-ok"
out=$(bash "$TN" check); has "marker from outside the tailnet: NOT YET" "$out" "not over the tailnet"
# --- A marker older than the join does not count.
echo "100.88.0.5 51000 100.101.1.2 22" >"$S/ouvrix-ok"; touch -t 202001010000 "$S/ouvrix-ok"
out=$(bash "$TN" check); has "marker older than the join: NOT YET" "$out" "older than the join"
# --- Untagged: NOT YET.
echo "100.88.0.5 51000 100.101.1.2 22" >"$S/ouvrix-ok"
st "$T/status.json" acme.com 100.101.1.2 null
out=$(bash "$TN" check); has "untagged: NOT YET" "$out" "NOT YET: tagged tag:always-on"
# --- Everything holds: WORKS.
st "$T/status.json" acme.com 100.101.1.2 '["tag:always-on"]'
out=$(bash "$TN" check); rc=$?
check "all five hold: WORKS, exit 0" "$(tail -1 <<<"$out") $rc" "WORKS 0"
has "  says who reached it" "$out" "Ouvrix reached this machine over the tailnet, from 100.88.0.5"

# --- The guard: no join without a way back or the share's token; a failed share switches back.
st "$T/status.json" ouvrix.com 100.69.43.73 null; : >"$T/ts-calls"
printf 'ID    Tailnet      Account\n' >"$T/profiles"
out=$(bash "$TN" join 2>&1); rc=$?
check "join with no current profile: refused" "$rc" "1"
has "  says why" "$out" "the profile in use is unknown"
hasnt "  never logged in" "$(cat "$T/ts-calls")" "login"
printf 'ID    Tailnet      Account\nc94d  ouvrix.com   admin@ouvrix.com*\n' >"$T/profiles"
mv "$tmp/fake/curl" "$tmp/fake/curl.ok"
cat >"$tmp/fake/curl" <<'F'
#!/bin/bash
# Refuses every call with HTTP 403.
while (($#)); do [[ $1 == -o ]] && { echo '{"message":"no"}' >"$2"; shift; }; [[ $1 == -w ]] && shift; shift; done
cat >/dev/null; printf 403
F
chmod +x "$tmp/fake/curl"
out=$(bash "$TN" join 2>&1); rc=$?
check "join whose share is refused: exit 1" "$rc" "1"
has "  switched back at once" "$(cat "$T/ts-calls")" "switched c94d"
has "  says so" "$out" "went back to c94d at once"
mv "$tmp/fake/curl.ok" "$tmp/fake/curl"
# --- The watchdog switches back when Ouvrix never reaches the machine.
st "$T/status.json" ouvrix.com 100.69.43.73 null; : >"$T/ts-calls"
TAILNET_GUARD_SECS=1 TAILNET_GUARD_POLL=1 bash "$TN" join >/dev/null 2>&1
for _ in 1 2 3 4 5 6 7 8; do [[ -e $S/rolled-back ]] && break; sleep 1; done
check "no reach in time: the watchdog switched back" "$([[ -e $S/rolled-back ]] && echo yes)" "yes"
has "  to the old profile" "$(cat "$T/ts-calls")" "switched c94d"
# --- The watchdog stands down once check says WORKS.
st "$T/status.json" ouvrix.com 100.69.43.73 null; : >"$T/ts-calls"; rm -f "$S/rolled-back"
TAILNET_GUARD_SECS=6 TAILNET_GUARD_POLL=1 bash "$TN" join >/dev/null 2>&1
sleep 1; echo "100.88.0.5 51000 100.101.1.2 22" >"$S/ouvrix-ok"
for _ in 1 2 3 4 5 6 7 8 9; do [[ -e $S/watchdog.pid ]] || break; sleep 1; done
check "reached in time: no switch back" "$([[ -e $S/rolled-back ]] && echo rolled || echo kept)" "kept"
hasnt "  the profile stays" "$(cat "$T/ts-calls")" "switched c94d"

# --- A rollback by hand stops a running watchdog.
st "$T/status.json" ouvrix.com 100.69.43.73 null; rm -f "$S/rolled-back"
TAILNET_GUARD_SECS=3600 bash "$TN" join >/dev/null 2>&1
wpid=$(cat "$S/watchdog.pid")
out=$(bash "$TN" rollback); has "rollback by hand: stops the watchdog" "$out" "stopped the join's watchdog"
sleep 1; check "  the watchdog is gone" "$(kill -0 "$wpid" 2>/dev/null && echo running || echo gone)" "gone"
# --- end-setup needs its settings.
grep -v '^VAULT=' "$tmp/tailnet.conf" >"$tmp/novault.conf"; : >"$T/curl-urls"
out=$(TAILNET_CONF=$tmp/novault.conf bash "$TN" end-setup 2>&1); rc=$?
check "end-setup without VAULT: exit 2" "$rc" "2"
hasnt "  nothing deleted at Tailscale" "$(cat "$T/curl-urls")" "DELETE"

# --- Rollback returns to the old profile.
bash "$TN" rollback >/dev/null
has "rollback switches to the old profile" "$(cat "$T/ts-calls")" "switched c94d"

# --- apply-policy: validates, then applies; secrets only on stdin.
: >"$T/curl-calls"; : >"$T/curl-stdin"
out=$(bash "$TN" apply-policy); rc=$?
check "apply-policy: exit 0" "$rc" "0"
check "  token, validate, apply, in that order" "$(grep -o 'https://api.example[^ ]*' "$T/curl-calls" | tr '\n' ' ')" \
  "https://api.example/api/v2/oauth/token https://api.example/api/v2/tailnet/-/acl/validate https://api.example/api/v2/tailnet/-/acl "
hasnt "  no secret or token in curl's arguments" "$(cat "$T/curl-calls")" "SECRET"
hasnt "  nor the token" "$(cat "$T/curl-calls")" "tok-123"
has "  the secret went on stdin" "$(cat "$T/curl-stdin")" "client_secret=tskey-client-SECRET"
hasnt "  nothing secret printed" "$out" "SECRET"
echo '{"message":"line 3: unknown tag"}' >"$T/validate"; : >"$T/curl-calls"
out=$(bash "$TN" apply-policy 2>&1); rc=$?
check "a policy error: exit 1, nothing applied" "$rc $(grep -c '/acl$' "$T/curl-calls")" "1 0"
rm -f "$T/validate"

# --- key: a one-off key in a file only this user reads, not printed.
out=$(bash "$TN" key tag:employee-mac); rc=$?
check "key: exit 0" "$rc" "0"
hasnt "  the key is not printed" "$out" "ONEOFF"
kf=$(find "$S" -name 'key-*.txt' | head -1)
check "  the key is in the file" "$(cat "$kf")" "tskey-auth-ONEOFF"
check "  only this user can read it" "$(find "$kf" -perm 600 | grep -c .)" "1"
has "  asked for one use, pre-approved, the tag" "$(cat "$T/curl-calls")" "--data-binary"
out=$(bash "$TN" key employee-mac 2>&1); check "key without tag: prefix: usage" "$?" "2"

# --- bootstrap: with the setup token, makes both clients into 1Password, applies the policy, invites.
: >"$T/curl-calls"; : >"$T/curl-stdin"; : >"$T/curl-urls"; : >"$T/curl-bodies"; : >"$T/op-created"
out=$(bash "$TN" bootstrap 2>&1); rc=$?
check "bootstrap: exit 0" "$rc" "0"
has "  policy client made" "$out" "made Tailscale - policy client"
has "  keys client made" "$out" "made Tailscale - keys client"
has "  invited Ouvrix as Admin" "$out" "invited admin@ouvrix.example as Admin"
has "  the keys client carries the three tags" "$(cat "$T/curl-bodies")" '"keyType":"client","description":"keys","scopes":["auth_keys"],"tags":["tag:always-on", "tag:employee-mac", "tag:employee-windows"]'
check "  the policy went on before the keys client" "$(grep -e '/acl$' -e '/keys$' "$T/curl-urls" | sed 's|.*/||' | tr '\n' ' ')" "keys acl keys "
has "  the client secret went to 1Password" "$(cat "$T/op-created")" '"value": "tskey-auth-ONEOFF"'
hasnt "  no secret printed" "$out" "ONEOFF"
hasnt "  no setup token in curl's arguments" "$(cat "$T/curl-calls")" "USERSECRET"
hasnt "  no secret on op's command line" "$(cat "$T/op-calls")" "ONEOFF"
touch "$T/have-Tailscale - policy client" "$T/have-Tailscale - keys client"
out=$(bash "$TN" bootstrap 2>&1); has "bootstrap again: clients kept" "$out" "ok   Tailscale - keys client: already in 1Password"

# --- share and end-setup use the setup token; end-setup deletes it by its ID.
printf '{"BackendState":"Running","CurrentTailnet":{"Name":"acme.com"},"Self":{"ID":"nSELF1","TailscaleIPs":["100.101.1.2"],"Tags":["tag:always-on"]}}' >"$T/status.json"
: >"$T/curl-urls"
out=$(bash "$TN" share); has "share: invites Ouvrix to this machine" "$out" "shared this machine with admin@ouvrix.example"
has "  on this machine's ID" "$(cat "$T/curl-urls")" "POST https://api.example/api/v2/device/nSELF1/device-invites"
out=$(bash "$TN" end-setup); rc=$?
check "end-setup: exit 0" "$rc" "0"
has "  deletes the token by its ID" "$(cat "$T/curl-urls")" "DELETE https://api.example/api/v2/tailnet/-/keys/kAPI1"

# --- add-computer: one line in a private file, key inside, key file gone.
echo "ssh-ed25519 AAAAlead lead@box" >"$tmp/lead.pub"; export LEAD_PUBKEY_FILE=$tmp/lead.pub
rm -f "$S"/key-*.txt # the key test's file, above
out=$(bash "$TN" add-computer mac anna-mac); rc=$?
check "add-computer: exit 0" "$rc" "0"
hasnt "  the key is not printed" "$out" "ONEOFF"
lf=$S/line-anna-mac.txt
check "  the line file is private" "$(find "$lf" -perm 600 | grep -c .)" "1"
dec=$(sed -e 's/^bash <(echo //' -e 's/ | base64 --decode)$//' "$lf" | base64 --decode)
has "  the line carries the key" "$dec" "AUTH_KEY='tskey-auth-ONEOFF'"
has "  and the lead's key" "$dec" "LEAD_KEY='ssh-ed25519 AAAAlead lead@box'"
has "  and the hostname" "$dec" "HOST='anna-mac'"
check "  the raw key file is gone" "$(find "$S" -name 'key-*.txt' | grep -c .)" "0"
bash -n <(printf '%s' "$dec"); check "  the Mac script parses" "$?" "0"
out=$(bash "$TN" add-computer linux anna 2>&1); check "add-computer on another OS: usage" "$?" "2"
out=$(bash "$TN" add-computer windows anna-pc); has "add-computer windows: a PowerShell line" "$(cat "$S/line-anna-pc.txt")" "iex ([Text.Encoding]::UTF8.GetString"

# --- finish: DONE only when the key signs in and passwords are refused.
cat >"$tmp/fake/ssh" <<'F'
#!/bin/bash
echo "$*" >>"$T/ssh-calls"
if [[ $* == *PubkeyAuthentication=no* ]]; then echo "anna@100.101.9.9: $(cat "$T/pw-answer")" >&2; exit 255; fi
[[ $* == *reach-ok* ]] && echo reach-ok
exit 0
F
chmod +x "$tmp/fake/ssh"; export TAILNET_SSH=$tmp/fake/ssh
echo "Permission denied (publickey,password,keyboard-interactive)." >"$T/pw-answer"
out=$(bash "$TN" finish anna-mac anna mac); rc=$?
has "finish with passwords on: NOT YET" "$rc $(tail -1 <<<"$out")" "1 NOT YET: password sign-in is off"
echo "Permission denied (publickey)." >"$T/pw-answer"
out=$(bash "$TN" finish anna-mac anna mac); rc=$?
check "finish key-only: DONE" "$rc $(tail -1 <<<"$out")" "0 DONE: anna-mac (100.101.9.9) is the lead's to look after"
has "  installed Claude Code over SSH" "$(cat "$T/ssh-calls")" "claude.ai/install.sh"
out=$(bash "$TN" finish nobody anna mac); has "finish for an unknown machine: NOT YET" "$out" "NOT YET: nobody is on the tailnet"

# --- A missing setting stops with exit 2.
out=$(TAILNET_CONF=$tmp/none bash "$TN" check 2>&1); rc=$?
check "no conf: exit 2" "$rc" "2"
has "  says which setting" "$out" "set TAILNET_NAME"
finish
