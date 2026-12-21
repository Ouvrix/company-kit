#!/bin/bash
# add-computer-mac.sh: what the one line a person pastes into Terminal runs. The lead agent fills in
# the three values with `tailnet.sh add-computer mac <hostname>`; never send this file as it is.
# It does only what needs the person's own password: install Tailscale, join the company tailnet
# with a one-off key, let the lead's SSH key in, turn password sign-in off, turn Remote Login on.
# The lead agent does everything after this over SSH (`tailnet.sh finish`).
set -euo pipefail
AUTH_KEY='__AUTH_KEY__'
LEAD_KEY='__LEAD_KEY__'
HOST='__HOST__'
say() { printf '\n== %s\n' "$*"; }
stop() { printf '\nSTOPPED: %s\nSend a photo of this window to your lead. Nothing else is needed from you.\n' "$*"; exit 1; }

say "This joins your Mac to your company's private network, so your coworker can look after it."
say "Type your Mac password when asked (nothing shows as you type)."
sudo -v || stop "your Mac password was not accepted"

TS=/Applications/Tailscale.app/Contents/MacOS/Tailscale
if [[ ! -x $TS ]]; then
  say "Installing Tailscale"
  d=$(mktemp -d); pkg=$d/tailscale.pkg
  curl -fsSL -o "$pkg" https://pkgs.tailscale.com/stable/Tailscale-latest-macos.pkg || stop "could not download Tailscale"
  sig=$(pkgutil --check-signature "$pkg" 2>&1) || stop "the download is not signed"
  [[ $sig == *"Tailscale Inc"* ]] || stop "the download is not signed by Tailscale"
  sudo installer -pkg "$pkg" -target / >/dev/null || stop "Tailscale did not install"
  rm -rf "$d"
fi
open -a Tailscale || true

say "If your Mac asks to allow Tailscale's network or system extension, click Allow."
kf=$(mktemp); chmod 600 "$kf"; printf '%s' "$AUTH_KEY" >"$kf"; unset AUTH_KEY
joined=""
for _ in $(seq 1 36); do
  if "$TS" up --auth-key="file:$kf" --hostname="$HOST" >/dev/null 2>&1; then joined=1; break; fi
  sleep 5
done
rm -f "$kf"
[[ -n $joined ]] || stop "Tailscale could not join in 3 minutes (was Allow clicked?)"

say "Letting your coworker's key in"
mkdir -p ~/.ssh && chmod 700 ~/.ssh
touch ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys
grep -qxF "$LEAD_KEY" ~/.ssh/authorized_keys || printf '%s\n' "$LEAD_KEY" >>~/.ssh/authorized_keys

say "Turning password sign-in off for remote login"
grep -q '^Include /etc/ssh/sshd_config.d/\*' /etc/ssh/sshd_config || stop "this Mac's SSH settings do not read sshd_config.d"
printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' |
  sudo tee /etc/ssh/sshd_config.d/050-no-passwords.conf >/dev/null
sudo /usr/sbin/sshd -t || stop "the SSH settings check failed"

say "Turning Remote Login on"
if ! sudo systemsetup -setremotelogin on >/dev/null 2>&1; then
  sudo launchctl enable system/com.openssh.sshd 2>/dev/null || true
  sudo launchctl bootstrap system /System/Library/LaunchDaemons/ssh.plist 2>/dev/null || true
fi
sudo launchctl kickstart -k system/com.openssh.sshd 2>/dev/null || true
if ! nc -z -G 3 127.0.0.1 22 2>/dev/null; then
  open "x-apple.systempreferences:com.apple.Sharing-Settings.extension" || true
  say "One switch: in the Sharing window that opened, turn on Remote Login, then press Enter here."
  read -r _
  nc -z -G 3 127.0.0.1 22 2>/dev/null || stop "Remote Login is still off"
fi

say "Done. Your coworker takes it from here. You can close this window."
