#!/bin/bash
# tailnet.sh: the lead agent's tool for the company's own Tailscale network (tailnet).
# Read SKILL.md beside this file first; it says when to run each command.
#
#   tailnet.sh status          what this machine is on now (read only)
#   tailnet.sh bootstrap       with the one setup token: make both OAuth clients, apply the policy,
#                              invite Ouvrix's admins (safe to run again)
#   tailnet.sh apply-policy    check, then apply policy.hujson with the policy OAuth client
#   tailnet.sh join            move this machine onto the company tailnet, tagged (keeps the old one),
#                              share it with Ouvrix at once, and arm the guard that switches back
#                              unless Ouvrix reaches it in time (TAILNET_GUARD_SECS, default 1800)
#   tailnet.sh share           share this machine with Ouvrix (setup token), for the reach test
#   tailnet.sh end-setup       delete the setup token at Tailscale; the OAuth clients do the rest
#   tailnet.sh rollback        switch this machine back to the tailnet it was on before join
#   tailnet.sh key <tag>       make a one-off, pre-approved 7-day key for one employee computer
#   tailnet.sh add-computer <mac|windows> <hostname>
#                              write the one line a person pastes to join their computer
#   tailnet.sh finish <hostname> <user> <mac|windows>
#                              over SSH: prove key-only SSH (and the Windows firewall), install
#                              Claude Code; prints DONE or NOT YET
#   tailnet.sh devices         list the company tailnet's machines, addresses and tags
#   tailnet.sh check           the test: prints WORKS, or NOT YET and what is missing
#
# Settings come from ~/.coworker/tailnet.conf (SKILL.md, step 0). Secrets are read from 1Password
# with `op read` at the moment they are used, passed to curl on stdin and to tailscale in a file
# only this user can read, and never printed. Exit 0 = done or WORKS; 1 = failed or NOT YET;
# 2 = usage or a missing setting.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
CONF=${TAILNET_CONF:-$HOME/.coworker/tailnet.conf}
# shellcheck source=/dev/null
[[ -f $CONF ]] && . "$CONF"
TS=${TAILNET_TS:-/Applications/Tailscale.app/Contents/MacOS/Tailscale}
[[ -x $TS ]] || TS=$(command -v tailscale || echo tailscale)
OP=${TAILNET_OP:-op}
CURL=${TAILNET_CURL:-curl}
API=${TAILNET_API:-https://api.tailscale.com}
STATE=${TAILNET_STATE:-$HOME/.coworker/tailnet-reach}
POLICY=${TAILNET_POLICY:-$here/policy.hujson}
LEAD_TAG=${LEAD_TAG:-tag:always-on}
LEAD_HOSTNAME=${LEAD_HOSTNAME:-}
SSH=${TAILNET_SSH:-ssh}
LEAD_PUBKEY_FILE=${LEAD_PUBKEY_FILE:-$HOME/.ssh/id_ed25519.pub}
EMPLOYEE_TAGS=${EMPLOYEE_TAGS:-tag:employee-mac tag:employee-windows}
PY=$(command -v python3 || echo /usr/bin/python3)
state_dir() { mkdir -p "$STATE" && chmod 700 "$STATE"; }

need() { local v; for v in "$@"; do [[ -n ${!v:-} ]] || { echo "tailnet: set $v in $CONF (SKILL.md, step 0)" >&2; exit 2; }; done; }

# status_fields: state<TAB>tailnet<TAB>ipv4<TAB>tags(comma) for this machine.
status_fields() {
  "$TS" status --json 2>/dev/null | "$PY" -c '
import json, sys
d = json.load(sys.stdin); s = d.get("Self") or {}
ip = next((a for a in s.get("TailscaleIPs") or [] if "." in a), "")
print("\t".join([d.get("BackendState", ""), (d.get("CurrentTailnet") or {}).get("Name", ""), ip, ",".join(s.get("Tags") or [])]))'
}

# token <id-ref> <secret-ref>: an API access token from an OAuth client, on stdout.
token() {
  local id secret out
  if ! id=$("$OP" read "$1") || ! secret=$("$OP" read "$2"); then echo "tailnet: 1Password read failed (signed in? SKILL.md, step 0)" >&2; return 1; fi
  out=$(printf 'data = "client_id=%s"\ndata = "client_secret=%s"\n' "$id" "$secret" |
    "$CURL" -sS -K - "$API/api/v2/oauth/token") || { echo "tailnet: token request failed" >&2; return 1; }
  "$PY" -c 'import json,sys; t=json.load(sys.stdin).get("access_token"); print(t) if t else sys.exit(1)' <<<"$out" ||
    { echo "tailnet: Tailscale gave no token; check the OAuth client's ID and secret in 1Password" >&2; return 1; }
}

# api <token> <method> <path> [body-file] [content-type]: prints the body; exit 1 unless HTTP 2xx.
api() {
  local tok=$1 method=$2 path=$3 body=${4:-} ctype=${5:-application/json} out code
  out=$(mktemp "$STATE/api.XXXXXX")
  local args=(-sS -K - -X "$method" -o "$out" -w '%{http_code}')
  [[ -n $body ]] && args+=(-H "Content-Type: $ctype" --data-binary "@$body")
  code=$(printf 'header = "Authorization: Bearer %s"\n' "$tok" | "$CURL" "${args[@]}" "$API$path")
  cat "$out"; rm -f "$out"
  [[ $code == 2* ]]
}

# setup_token: the user-owned API access token (SKILL.md, step 2), on stdout. Some calls need a
# person's token, not an OAuth client's: making OAuth clients is allowed to both, but user invites
# and device shares are "only permitted for user-owned keys" (Tailscale API reference).
setup_token() {
  need SETUP_TOKEN_REF
  "$OP" read "$SETUP_TOKEN_REF" 2>/dev/null || { echo "tailnet: no setup token in 1Password ($SETUP_TOKEN_REF); SKILL.md, step 2" >&2; return 1; }
}

# vault_has <title>: exit 0 when the vault already holds an item with this title.
vault_has() { "$OP" item get "$1" --vault "$VAULT" >/dev/null 2>&1; }

# make_client <token> <title> <description> <scopes-json> <tags-json>: an OAuth client made over the
# API (POST /tailnet/-/keys, keyType "client"), saved straight into 1Password as an API Credential
# (username = client ID, credential = secret). Skipped when the vault already has it.
make_client() {
  local tok=$1 title=$2 desc=$3 scopes=$4 tags=$5 body res tf
  if vault_has "$title"; then echo "ok   $title: already in 1Password"; return 0; fi
  body=$(mktemp "$STATE/body.XXXXXX")
  printf '{"keyType":"client","description":"%s","scopes":%s,"tags":%s}' "$desc" "$scopes" "$tags" >"$body"
  res=$(api "$tok" POST /api/v2/tailnet/-/keys "$body"); local rc=$?; rm -f "$body"
  ((rc == 0)) || { echo "tailnet: Tailscale refused to make the $desc client: $res" >&2; return 1; }
  tf=$(mktemp "$STATE/item.XXXXXX"); chmod 600 "$tf"
  "$PY" -c '
import json, sys
k = json.load(sys.stdin)
json.dump({"title": sys.argv[1], "category": "API_CREDENTIAL", "fields": [
  {"id": "username", "label": "username", "type": "STRING", "value": k["id"]},
  {"id": "credential", "label": "credential", "type": "CONCEALED", "value": k["key"]}]}, open(sys.argv[2], "w"))' "$title" "$tf" <<<"$res" ||
    { rm -f "$tf"; echo "tailnet: Tailscale's answer had no client ID or secret" >&2; return 1; }
  "$OP" item create --vault "$VAULT" --template "$tf" >/dev/null; rc=$?; rm -f "$tf"
  ((rc == 0)) || { echo "tailnet: made the $desc client but 1Password refused it; delete it in the console (Trust credentials) and run bootstrap again" >&2; return 1; }
  echo "made $title (saved in 1Password)"
}

# self_id <token>: this machine's device ID on the company tailnet.
self_id() {
  local name; name=$("$TS" status --json 2>/dev/null | "$PY" -c 'import json,sys; print((json.load(sys.stdin).get("Self") or {}).get("ID",""))')
  [[ -n $name ]] && { echo "$name"; return 0; }
  return 1
}

# device_line <token> <hostname>: "<ip>\t<os>\t<tags>" for a machine on the company tailnet.
device_line() {
  api "$1" GET /api/v2/tailnet/-/devices | "$PY" -c '
import json, sys
for d in json.load(sys.stdin).get("devices", []):
    if d.get("hostname", "").lower() == sys.argv[1].lower():
        ip = next((a for a in d.get("addresses", []) if "." in a), "")
        print("\t".join([ip, d.get("os", ""), ",".join(d.get("tags") or [])])); break' "$2"
}

cmd=${1:-}; shift || true
case $cmd in
bootstrap)
  state_dir
  need VAULT SETUP_TOKEN_REF OUVRIX_ADMINS
  ut=$(setup_token) || exit 1
  make_client "$ut" "Tailscale - policy client" policy \
    '["policy_file","devices:core:read","devices:posture_attributes"]' '[]' || exit 1
  bash "$0" apply-policy || exit 1
  read -r -a etags <<<"$EMPLOYEE_TAGS"
  tags=$("$PY" -c 'import json,sys; print(json.dumps(sys.argv[1:]))' "$LEAD_TAG" "${etags[@]}")
  make_client "$ut" "Tailscale - keys client" keys '["auth_keys"]' "$tags" || exit 1
  open_invites=$(api "$ut" GET /api/v2/tailnet/-/user-invites) || open_invites="[]"
  for a in $OUVRIX_ADMINS; do
    if [[ $open_invites == *"\"$a\""* ]]; then echo "ok   $a: invite already open"; continue; fi
    body=$(mktemp "$STATE/body.XXXXXX"); printf '[{"role":"admin","email":"%s"}]' "$a" >"$body"
    res=$(api "$ut" POST /api/v2/tailnet/-/user-invites "$body"); rc=$?; rm -f "$body"
    if ((rc == 0)); then echo "invited $a as Admin (Tailscale emails the invite)"; else echo "tailnet: invite for $a refused: $res" >&2; exit 1; fi
  done
  echo "bootstrap done: next, tailnet.sh join"
  ;;

share)
  state_dir
  need OUVRIX_SHARE_TO
  ut=$(setup_token) || exit 1
  id=$(self_id) || { echo "tailnet: this machine has no device ID; run tailnet.sh join first" >&2; exit 1; }
  body=$(mktemp "$STATE/body.XXXXXX"); printf '[{"email":"%s","multiUse":false,"allowExitNode":false}]' "$OUVRIX_SHARE_TO" >"$body"
  res=$(api "$ut" POST "/api/v2/device/$id/device-invites" "$body"); rc=$?; rm -f "$body"
  ((rc == 0)) || { echo "tailnet: share refused: $res" >&2; exit 1; }
  echo "shared this machine with $OUVRIX_SHARE_TO (Tailscale emails the invite)"
  ;;

end-setup)
  state_dir
  need VAULT SETUP_TOKEN_REF
  ut=$(setup_token) || exit 1
  # An API access token reads tskey-api-<key id>-<secret>; delete it by its ID.
  kid=$(cut -d- -f3 <<<"$ut")
  api "$ut" DELETE "/api/v2/tailnet/-/keys/$kid" >/dev/null || { echo "tailnet: could not delete the setup token; it still expires on its own (1 day)" >&2; exit 1; }
  "$OP" item delete "${SETUP_TOKEN_ITEM:-Tailscale - setup token}" --vault "$VAULT" >/dev/null 2>&1 || true
  echo "setup token deleted at Tailscale and in 1Password; the OAuth clients do everything from here"
  ;;

add-computer)
  state_dir
  os=${1:-}; host=${2:-}
  [[ $os == mac || $os == windows ]] && [[ $host =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]] ||
    { echo "usage: tailnet.sh add-computer <mac|windows> <hostname: lowercase letters, digits, dashes>" >&2; exit 2; }
  [[ -s $LEAD_PUBKEY_FILE ]] || { echo "tailnet: no public key at $LEAD_PUBKEY_FILE (set LEAD_PUBKEY_FILE)" >&2; exit 2; }
  touch "$STATE/add-computer.start"; sleep 1
  bash "$0" key "tag:employee-$os" >/dev/null || exit 1
  kf=$(find "$STATE" -maxdepth 1 -name 'key-*.txt' -newer "$STATE/add-computer.start" | head -1)
  src=$here/add-computer-$os.$([[ $os == mac ]] && echo sh || echo ps1)
  lf=$STATE/line-$host.txt
  (umask 077; "$PY" - "$src" "$kf" "$LEAD_PUBKEY_FILE" "$host" "$os" >"$lf" <<'PYEOF'
import base64, sys
src, kf, pk, host, os_ = sys.argv[1:]
s = open(src).read().replace("__AUTH_KEY__", open(kf).read().strip()) \
    .replace("__LEAD_KEY__", open(pk).read().strip()).replace("__HOST__", host)
b = base64.b64encode(s.encode()).decode()
if os_ == "mac":
    print("bash <(echo %s | base64 --decode)" % b)
else:
    print("$s='%s'; iex ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($s)))" % b)
PYEOF
  ) || { rm -f "$kf"; echo "tailnet: could not build the line" >&2; exit 1; }
  rm -f "$kf"
  echo "the one line for $host is in $lf (only this user can read it; it holds a one-off 7-day key)."
  echo "Send it privately with: \"Open $([[ $os == mac ]] && echo Terminal || echo PowerShell), paste this line, press Enter, and approve what your computer asks.\" Then delete the file."
  ;;

finish)
  state_dir
  host=${1:-}; user=${2:-}; os=${3:-}
  [[ -n $host && -n $user && ( $os == mac || $os == windows ) ]] || { echo "usage: tailnet.sh finish <hostname> <user> <mac|windows>" >&2; exit 2; }
  need POLICY_ID_REF POLICY_SECRET_REF
  tok=$(token "$POLICY_ID_REF" "$POLICY_SECRET_REF") || exit 1
  IFS=$'\t' read -r ip dos dtags < <(device_line "$tok" "$host")
  bad=""
  ok() { echo "ok   $1"; }
  no() { echo "FAIL $1"; [[ -n $bad ]] || bad=$1; }
  if [[ $ip == 100.* ]]; then ok "$host is on the tailnet ($ip, $dos)"; else no "$host is on the tailnet (not listed yet: did the person run the line?)"; fi
  if [[ ,$dtags, == *",tag:employee-$os,"* ]]; then ok "tagged tag:employee-$os"; else no "tagged tag:employee-$os (now: ${dtags:-none})"; fi
  o=(-o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
  if [[ -z $bad ]] && "$SSH" "${o[@]}" "$user@$ip" 'echo reach-ok' 2>/dev/null | grep -q reach-ok; then ok "the lead's key signs in"; else no "the lead's key signs in"; fi
  # Key-only: a password attempt must be refused before any password is asked.
  pw=$("$SSH" -o BatchMode=yes -o ConnectTimeout=15 -o PubkeyAuthentication=no \
    -o PreferredAuthentications=password,keyboard-interactive "$user@$ip" true 2>&1)
  if [[ $pw == *"Permission denied (publickey)"* ]]; then ok "password sign-in is off"; else no "password sign-in is off (sshd answered: ${pw:0:120})"; fi
  if [[ -z $bad ]]; then
    if [[ $os == windows ]]; then
      fw=$("$SSH" "${o[@]}" "$user@$ip" "powershell -NoProfile -Command \"(Get-NetFirewallRule -Name OpenSSH-Server-In-TCP | Get-NetFirewallAddressFilter).RemoteAddress\"" 2>/dev/null)
      if [[ $fw == *100.64.0.0/10* || $fw == *100.64.0.0/255.192.0.0* ]]; then ok "SSH firewall rule allows the tailnet only"; else no "SSH firewall rule allows the tailnet only (now: ${fw:-unknown})"; fi
      inst='powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://claude.ai/install.ps1 | iex"'
    else
      inst='curl -fsSL https://claude.ai/install.sh | bash'
    fi
    if "$SSH" "${o[@]}" "$user@$ip" "$inst" >"$STATE/finish-$host.log" 2>&1; then ok "Claude Code installed (log: $STATE/finish-$host.log)"; else no "Claude Code installed (see $STATE/finish-$host.log)"; fi
  fi
  if [[ -z $bad ]]; then echo "DONE: $host ($ip) is the lead's to look after"; else echo "NOT YET: $bad"; exit 1; fi
  ;;

status)
  IFS=$'\t' read -r state tailnet ip tags < <(status_fields)
  echo "state:   ${state:-unknown}"
  echo "tailnet: ${tailnet:-none}"
  echo "address: ${ip:-none}"
  echo "tags:    ${tags:-none}"
  echo "profiles:"; "$TS" switch --list 2>&1 | sed 's/^/  /'
  ;;

apply-policy)
  state_dir
  need POLICY_ID_REF POLICY_SECRET_REF
  tok=$(token "$POLICY_ID_REF" "$POLICY_SECRET_REF") || exit 1
  res=$(api "$tok" POST /api/v2/tailnet/-/acl/validate "$POLICY" application/hujson) || { echo "tailnet: validate refused: $res" >&2; exit 1; }
  if [[ -n $res && $res != "{}" && $res == *message* ]]; then echo "tailnet: the policy has an error, nothing applied: $res" >&2; exit 1; fi
  api "$tok" POST /api/v2/tailnet/-/acl "$POLICY" application/hujson >/dev/null || { echo "tailnet: apply refused" >&2; exit 1; }
  echo "policy applied: $(basename "$POLICY")"
  ;;

join)
  # The guard: joining must never cut the lead off. A machine can be shared only from the tailnet
  # it is on, so before the switch this checks the share can be made (setup token, Ouvrix's
  # address) and that the old profile is recorded; right after it, it shares the machine with
  # Ouvrix and arms a watchdog that switches back on its own unless Ouvrix reaches the machine on
  # its new address within TAILNET_GUARD_SECS (default 30 minutes). A failed share switches back
  # at once.
  state_dir
  need TAILNET_NAME KEYS_SECRET_REF OUVRIX_SHARE_TO SETUP_TOKEN_REF
  IFS=$'\t' read -r state tailnet ip tags < <(status_fields)
  if [[ $tailnet == "$TAILNET_NAME" ]]; then echo "already on $TAILNET_NAME as $ip ($tags); nothing to do"; exit 0; fi
  setup_token >/dev/null || { echo "tailnet: no join without the setup token: the share right after it needs it" >&2; exit 1; }
  # Remember the profile in use, so rollback can return to it.
  old=$("$TS" switch --list 2>/dev/null | awk '/\*$/ {print $1; exit}')
  [[ -n $old ]] || { echo "tailnet: no join: the profile in use is unknown, so nothing could switch back to it" >&2; exit 1; }
  echo "$old" >"$STATE/old-profile"
  rm -f "$STATE/ouvrix-ok" "$STATE/rolled-back"
  secret=$("$OP" read "$KEYS_SECRET_REF") || { echo "tailnet: 1Password read failed" >&2; exit 1; }
  kf=$(mktemp "$STATE/key.XXXXXX"); chmod 600 "$kf"
  printf '%s?ephemeral=false&preauthorized=true' "$secret" >"$kf"; unset secret
  date +%s >"$STATE/joined-at"
  args=(login --auth-key="file:$kf" --advertise-tags="$LEAD_TAG" --nickname=company)
  [[ -n $LEAD_HOSTNAME ]] && args+=(--hostname="$LEAD_HOSTNAME")
  "$TS" "${args[@]}"; rc=$?
  rm -f "$kf"
  ((rc == 0)) || { echo "tailnet: join failed (exit $rc); this machine stays where it was. Run: tailnet.sh status" >&2; exit 1; }
  IFS=$'\t' read -r state tailnet ip tags < <(status_fields)
  echo "joined: $tailnet as $ip ($tags). Old profile $old kept."
  if ! bash "$0" share; then
    bash "$0" rollback; echo "tailnet: the share failed, so this machine went back to $old at once" >&2; exit 1
  fi
  secs=${TAILNET_GUARD_SECS:-1800}
  nohup bash "$0" watchdog "$secs" >"$STATE/watchdog.log" 2>&1 </dev/null &
  echo $! >"$STATE/watchdog.pid"; disown 2>/dev/null || true
  echo "guard armed: unless Ouvrix reaches $ip within $((secs / 60)) min (tailnet.sh check says WORKS), this machine switches back to $old by itself."
  ;;

watchdog)
  # Run by join, in the background. Ends quietly once check says WORKS; else switches back.
  secs=${1:-1800}; poll=${TAILNET_GUARD_POLL:-30}; end=$(($(date +%s) + secs))
  while (($(date +%s) < end)); do
    bash "$0" check >/dev/null 2>&1 && { echo "$(date -u +%FT%TZ) WORKS: guard off"; rm -f "$STATE/watchdog.pid"; exit 0; }
    sleep "$poll"
  done
  bash "$0" check >/dev/null 2>&1 && { rm -f "$STATE/watchdog.pid"; exit 0; }
  TAILNET_FROM_WATCHDOG=1 bash "$0" rollback && date -u +%FT%TZ >"$STATE/rolled-back"
  echo "$(date -u +%FT%TZ) Ouvrix did not reach this machine in time: switched back"
  rm -f "$STATE/watchdog.pid"
  ;;

rollback)
  [[ -s $STATE/old-profile ]] || { echo "tailnet: no old profile recorded; see tailnet.sh status" >&2; exit 1; }
  # A rollback by hand also stops the join's watchdog, so it can't act on a later join.
  if [[ -z ${TAILNET_FROM_WATCHDOG:-} && -s $STATE/watchdog.pid ]]; then
    kill "$(cat "$STATE/watchdog.pid")" 2>/dev/null && echo "stopped the join's watchdog"
    rm -f "$STATE/watchdog.pid"
  fi
  "$TS" switch "$(cat "$STATE/old-profile")" && echo "switched back to profile $(cat "$STATE/old-profile")"
  ;;

key)
  state_dir
  tag=${1:-}; [[ $tag == tag:* ]] || { echo "usage: tailnet.sh key tag:<name>" >&2; exit 2; }
  need KEYS_ID_REF KEYS_SECRET_REF
  tok=$(token "$KEYS_ID_REF" "$KEYS_SECRET_REF") || exit 1
  body=$(mktemp "$STATE/body.XXXXXX")
  printf '{"capabilities":{"devices":{"create":{"reusable":false,"ephemeral":false,"preauthorized":true,"tags":["%s"]}}},"expirySeconds":604800,"description":"add-your-computer"}' "$tag" >"$body"
  res=$(api "$tok" POST /api/v2/tailnet/-/keys "$body"); rc=$?; rm -f "$body"
  ((rc == 0)) || { echo "tailnet: key refused: $res" >&2; exit 1; }
  kf=$STATE/key-$(date +%Y%m%d-%H%M%S).txt; (umask 077; "$PY" -c 'import json,sys; print(json.load(sys.stdin)["key"])' <<<"$res" >"$kf")
  echo "one-off key for $tag, 7 days, pre-approved, in $kf (only this user can read it). Send it as add-your-computer.md says, then delete the file."
  ;;

devices)
  state_dir
  need POLICY_ID_REF POLICY_SECRET_REF
  tok=$(token "$POLICY_ID_REF" "$POLICY_SECRET_REF") || exit 1
  api "$tok" GET /api/v2/tailnet/-/devices | "$PY" -c '
import json, sys
for d in json.load(sys.stdin).get("devices", []):
    ip = next((a for a in d.get("addresses", []) if "." in a), "")
    print("\t".join([d.get("hostname", ""), ip, d.get("os", ""), ",".join(d.get("tags") or []), d.get("lastSeen", "")]))'
  ;;

check)
  need TAILNET_NAME
  bad=""
  ok() { echo "ok   $1"; }
  no() { echo "FAIL $1"; [[ -n $bad ]] || bad=$1; }
  IFS=$'\t' read -r state tailnet ip tags < <(status_fields)
  if [[ $state == Running ]]; then ok "Tailscale is running"; else no "Tailscale is running (state: ${state:-no answer})"; fi
  if [[ $tailnet == "$TAILNET_NAME" ]]; then ok "on the company tailnet $TAILNET_NAME"; else no "on the company tailnet $TAILNET_NAME (now: ${tailnet:-none})"; fi
  if [[ ,$tags, == *",$LEAD_TAG,"* ]]; then ok "tagged $LEAD_TAG"; else no "tagged $LEAD_TAG (now: ${tags:-none})"; fi
  if [[ $ip == 100.* ]]; then ok "has a tailnet address ($ip)"; else no "has a tailnet address"; fi
  # Ouvrix proves it reached this machine by writing $SSH_CONNECTION into the marker over SSH:
  # "<client ip> <client port> <server ip> <server port>". It must name this machine's company
  # address and be newer than the join.
  m=$STATE/ouvrix-ok
  if [[ ! -s $m ]]; then
    no "Ouvrix reached this machine (no marker yet: post the reach check in Slack, SKILL.md step 5)"
  else
    read -r cip _ sip _ <"$m"
    if [[ $sip != "$ip" ]]; then no "Ouvrix reached this machine (marker names $sip, not $ip: an old check)"
    elif [[ $cip != 100.* ]]; then no "Ouvrix reached this machine (marker came from $cip, not over the tailnet)"
    elif [[ -e $STATE/joined-at && $STATE/joined-at -nt $m ]]; then no "Ouvrix reached this machine (marker is older than the join)"
    else ok "Ouvrix reached this machine over the tailnet, from $cip"; fi
  fi
  if [[ -z $bad ]]; then echo "WORKS"; else echo "NOT YET: $bad"; exit 1; fi
  ;;

*) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
