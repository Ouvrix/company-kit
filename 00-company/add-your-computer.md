# Add your computer

Use this page when you get a new computer, or when you start at the company. It connects your
computer to the company's private network, so your AI coworker can keep it healthy and fix it
without asking you to touch anything.

**Your part is one line.** Your coworker sends you a line, privately. Paste it, press Enter, and
approve what your computer asks. It takes about five minutes. Your coworker does the rest.

## On a Mac

1. Open **Terminal** (press Command and Space, type `Terminal`, press Enter).
2. Paste the line your coworker sent and press Enter.
3. Approve what your Mac asks:
   - your Mac password (nothing shows as you type);
   - **Allow**, when macOS asks to add Tailscale's network settings.

   If the line opens the **Sharing** window, turn on **Remote Login** there and press Enter in
   Terminal.

## On Windows

1. Open **PowerShell** (press the Windows key, type `PowerShell`, press Enter).
2. Paste the line your coworker sent and press Enter.
3. Click **Yes** when Windows asks to allow changes.

Your account must be an administrator of the computer. If Windows asks for an administrator's
password you don't have, tell your coworker; it arranges it.

## When it finishes

The window says **Done. Your coworker takes it from here.** You can close it. Your coworker sees
your computer join and finishes the setup itself.

If the window says **STOPPED**, send a photo of it to your coworker. Do nothing else.

The line holds a key that works once and stops working after seven days. Don't forward it. It
only lets your computer join the company network and lets your coworker sign in with its own key;
it never asks for or sends your password. The line stays in your Terminal or PowerShell history;
that is harmless, because its key stops working once your computer has joined.

## For the lead agent

The [`tailnet-setup`](../.claude/skills/tailnet-setup/SKILL.md) skill, step 7, does everything:

- `bash tailnet.sh add-computer mac <hostname>` (or `windows`) makes a one-off, pre-approved,
  tagged 7-day key through the keys OAuth client and writes the line to a file only the lead can
  read. Send it privately with one sentence; then delete the file.
- What the line does, on the person's computer (`add-computer-mac.sh`, `add-computer-windows.ps1`):
  installs Tailscale from Tailscale's own download, checks it is signed by Tailscale, joins with
  the key and the hostname, adds the lead's public key, turns password sign-in off for SSH, and
  turns remote login on. On Windows it also limits the SSH firewall rule to the tailnet
  (`100.64.0.0/10`).
- When the machine shows in `bash tailnet.sh devices`, `bash tailnet.sh finish <hostname> <user>
  mac|windows` proves key-only SSH (and the Windows firewall rule) and installs Claude Code over
  SSH. Then add the computer to the fleet list and set up the kit, the company folder and Medic
  over the same SSH.
- When someone leaves, remove their machine in the console's **Machines** page and delete the
  lead's key line from the computer if it is going to someone else.

## Sources

- Tailscale, [Auth keys](https://tailscale.com/kb/1085/auth-keys) (one-off, pre-approved, tags,
  1 to 90 days, `tailscale up --auth-key`); [OAuth clients](https://tailscale.com/kb/1215/oauth-clients)
  (keys made over the API); [Tags](https://tailscale.com/kb/1068/tags);
  [Windows MSI properties](https://tailscale.com/kb/1189/install-windows-msi) (`TS_UNATTENDEDMODE`).
  Download addresses `pkgs.tailscale.com/stable/Tailscale-latest-macos.pkg` and
  `tailscale-setup-latest-<amd64|arm64>.msi` answered with the current release on 2026-12-20.
- Apple, [Allow a remote computer to access your Mac](https://support.apple.com/guide/mac-help/allow-a-remote-computer-to-access-your-mac-mchlp1066/mac)
  (System Settings, General, Sharing, Remote Login).
- Microsoft, [Get started with OpenSSH Server for Windows](https://learn.microsoft.com/windows-server/administration/openssh/openssh_install_firstuse);
  [OpenSSH key management](https://learn.microsoft.com/windows-server/administration/openssh/openssh_keymanagement)
  (`administrators_authorized_keys` for administrator accounts).
- Anthropic, [Claude Code setup](https://code.claude.com/docs/en/setup) (the native installers).
- Not yet seen live on a client computer (2026-12-20): the one line on a Mac and on Windows, and
  whether macOS asks for **Allow** once or twice. The scripts are checked by
  `03-onboarding/kit/test/tailnet-setup.test.sh` (the line's contents) and PowerShell's parser.
