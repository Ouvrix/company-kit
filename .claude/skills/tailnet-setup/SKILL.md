---
name: tailnet-setup
description: Set up and run the company's own private network on Tailscale (its tailnet) as the lead agent, end to end - sign up with the lead's own work account, make one setup token, then make the OAuth clients, apply the access policy, invite Ouvrix's admins, move the lead's machine onto it, share it with Ouvrix and test it, all over Tailscale's API. Then add each employee computer from one pasted line. Use when the company has no tailnet yet, when a machine must join or leave, or when someone asks whether the network works.
---

# The company's own tailnet

<Company> owns its private network. You, <Lead name>, the lead agent, set it up and run it. Ouvrix
is an admin on it, so <Company> can remove Ouvrix at any time.

Ouvrix, 2026-12-20: a person gives an agent configuration access once, with one sign-in or one
approval, and the agent does the rest. Here the lead signs up with its own work account, so most
companies need **nobody**. A person is needed only when Microsoft or Google stops the sign-up
(step 1), and then for one approval. `tailnet.sh` beside this file does every step after step 2.
Run it from this folder.

## This company's values

Fill these from `00-company/` before step 0. If one is not written there, ask Ouvrix in Slack and
write the answer there first.

| Value | Where it comes from | Value here |
|---|---|---|
| Sign-in provider | `00-company/README.md`: the company's mail (Microsoft 365 or Google Workspace) | [FILL: Microsoft or Google] |
| The lead's identity | the lead's own work account at that provider | [FILL: lead@company domain] |
| 1Password vault | `00-company/operations.md`: the vault the lead uses | [FILL: vault name] |
| Slack channel with Ouvrix | `01-agents/lead/CONTEXT.md` | [FILL: channel; the lead's `slack-say.sh default`] |
| Ouvrix admin addresses | Ouvrix tells you in that channel | [FILL: Ouvrix admin emails] |

## Step 0. Before you start

1. `bash tailnet.sh status`. Write down the tailnet and address this machine is on today. Ouvrix
   reaches you through it, so you keep it until step 5 works.
2. Check you can drive a browser: a Claude in Chrome session in the Chrome profile signed in as
   the lead's identity (start Claude Code with `claude --chrome`). Steps 1 and 2 are the only
   browser steps. If you have no browser tool, ask Ouvrix in Slack for one; never ask a person at
   the company to click for you.
3. Make `~/.coworker/tailnet.conf` (it holds 1Password references, never a secret):

   ```bash
   TAILNET_NAME=""               # from step 1: the tailnet's name in the console
   VAULT="VAULT"                 # the 1Password vault; bootstrap saves the OAuth clients here
   SETUP_TOKEN_REF="op://VAULT/Tailscale - setup token/credential"
   POLICY_ID_REF="op://VAULT/Tailscale - policy client/username"
   POLICY_SECRET_REF="op://VAULT/Tailscale - policy client/credential"
   KEYS_ID_REF="op://VAULT/Tailscale - keys client/username"
   KEYS_SECRET_REF="op://VAULT/Tailscale - keys client/credential"
   OUVRIX_ADMINS=""              # Ouvrix admin addresses, space-separated
   OUVRIX_SHARE_TO=""            # the Ouvrix address that runs Ouvrix's machines
   LEAD_TAG="tag:always-on"
   LEAD_HOSTNAME=""              # optional: the name this machine shows on the tailnet
   LEAD_PUBKEY_FILE="$HOME/.ssh/id_ed25519.pub"   # the key you sign in to employee computers with
   ```

   If `op read` says you are not signed in, run the command through
   `~/.coworker/bin/gui-run.sh <script> <secs>`, where the login keychain is open.

## Step 1. Sign up (the browser, as yourself)

Open https://login.tailscale.com/start in your Chrome profile. Choose **Sign up with Microsoft**
(or Google), sign in as the lead's identity, and choose business use. The account that signs up is
the tailnet's Owner ([Tailscale: install](https://tailscale.com/kb/1017/install);
[Microsoft sign-in](https://tailscale.com/docs/integrations/identity/entra)). Skip "add your first
device"; this machine joins in step 4, by key. Put the tailnet's name, shown at the top of the
console, in `TAILNET_NAME`. A tailnet made with a company sign-in is named for the company's mail
domain, for example `example.com`.

**The one place a person may be needed.** If the sign-in stops on a screen you can't pass, send
one message with one thing to approve, never a list of steps:

- **"Need admin approval"** (the company's Microsoft tenant blocks users from consenting to apps:
  [Tailscale: Entra](https://tailscale.com/docs/integrations/identity/entra)). If the screen offers
  **Request approval**, press it: Microsoft sends the company's Microsoft admin the request, and the
  admin approves it from that email
  ([Microsoft: admin consent workflow](https://learn.microsoft.com/entra/identity/enterprise-apps/configure-admin-consent-workflow)).
  Tell the company's owners in Slack, in one sentence: "Microsoft sent <admin> one request to
  approve Tailscale for <lead identity>; approving it is all I need." If the screen offers no
  request button, ask an Ouvrix consultant in Slack to approve it with the company's admin.
- **A second-factor prompt you can't answer.** Ask an Ouvrix consultant in Slack to answer it at
  this machine or over Screen Sharing.

**Cost.** Tailscale's free Personal plan is for non-commercial use only. A tailnet on a company
domain starts with a 14-day trial; after it, the Standard plan is $8 per user per month, and
Tailscale bills each user who joins and uses the tailnet, invited ones included. Tagged machines
are not users ([Tailscale: pricing](https://tailscale.com/pricing), read 2026-12-19;
[invite users](https://tailscale.com/kb/1271/invite-any-user)). On the day you sign up, post the
trial's end date in Slack. Ouvrix decides the plan and who pays before the trial ends.

## Step 2. One setup token (the browser, once)

Console, **Settings**, **Keys**, **Generate access token**: description `setup`, expiry **1 day**,
the shortest Tailscale allows (1 to 90 days; Owners, Admins, IT and Network admins can make one:
[Tailscale: API access tokens](https://tailscale.com/kb/1101/api)).
Save it at once in the vault as item `Tailscale - setup token` (field `credential`), with the
1Password app or `op item create`. Never put it in chat, Slack, git, a note or a file.

This token is why the browser is needed once more: Tailscale's API makes auth keys and OAuth
clients, but not access tokens (`POST /api/v2/tailnet/{tailnet}/keys` takes `keyType` `auth`,
`client` or `federated`), and inviting users or sharing a machine is "only permitted for
user-owned keys" ([Tailscale API](https://tailscale.com/api), read 2026-12-20). Step 6 deletes it.

## Step 3. Bootstrap: everything else over the API

`bash tailnet.sh bootstrap`. With the setup token it:

1. Makes the **policy** OAuth client (`policy_file`, `devices:core:read`,
   `devices:posture_attributes`; `policy_file` needs the other two) and saves its ID and secret
   straight into the vault as `Tailscale - policy client`. Making a client over the API needs the
   `oauth_keys` scope or a user's token
   ([Tailscale: trust credentials](https://tailscale.com/kb/1623/trust-credentials);
   [OAuth clients](https://tailscale.com/kb/1215/oauth-clients)).
2. Applies `policy.hujson` with it (`tailnet.sh apply-policy`): Tailscale checks it first. The
   policy makes three tags, each one only Owners and Admins can apply
   ([Tailscale: tags](https://tailscale.com/kb/1068/tags)), and allows SSH (port 22) only:
   `tag:always-on` (this machine) to the employees' computers, and the company's and Ouvrix's
   admins to this machine. Employees' computers reach nothing. Change the policy by pull request.
3. Makes the **keys** client (`auth_keys`, tags `tag:always-on`, `tag:employee-mac`,
   `tag:employee-windows`; every key it makes must carry one of them) and saves it as
   `Tailscale - keys client`.
4. Invites each address in `OUVRIX_ADMINS` as **Admin**; Tailscale emails the invite. You can
   remove them from **Users** at any time
   ([Tailscale: invite any user](https://tailscale.com/kb/1271/invite-any-user)).

It is safe to run again: a client already in the vault, or an invite already open, is kept. Post
in Slack that the invites went.

## Step 4. Put this machine on the tailnet, without losing the way back

**The rule: joining never cuts off the people who look after this machine.** A machine is on one
tailnet at a time ([fast user switching](https://tailscale.com/kb/1225/fast-user-switching)), and
it can be shared only from the tailnet it is on
([Tailscale: sharing](https://tailscale.com/kb/1084/sharing)). So `join` can't share before the
switch. It guards the switch in three parts instead:

- **Before the switch** it refuses to run unless the setup token is in 1Password (the share
  needs it), `OUVRIX_SHARE_TO` is set, and the profile in use is recorded, so something can
  switch back to it. Before you run it, post in Slack that this machine moves now and that a
  share invite is coming.
- **Right after the switch** it shares this machine with `OUVRIX_SHARE_TO` over the API
  (`tailnet.sh share`); Tailscale emails the invite. The share lets Ouvrix's machines reach this
  one without joining the company tailnet; the policy limits them to SSH. If the share is refused,
  `join` switches back to the old tailnet at once.
- **A watchdog** then runs in the background. Unless `tailnet.sh check` says `WORKS`, which means
  Ouvrix reached this machine on its new address, within `TAILNET_GUARD_SECS` (default 30
  minutes), it switches back to the old tailnet by itself and leaves `rolled-back` in the state
  folder. Its log is `watchdog.log` there.

`bash tailnet.sh join` signs this machine in with the keys client's secret as the auth key,
pre-approved and tagged `tag:always-on`
([Tailscale: OAuth clients](https://tailscale.com/kb/1215/oauth-clients), "Registering new
nodes"). Tagged machines' keys do not expire
([Tailscale: auth keys](https://tailscale.com/kb/1085/auth-keys)). The old profile stays on the
machine. Not yet seen live: whether Tailscale lets a tagged machine be shared. If it doesn't, the
watchdog brings the machine back. Post the refusal in Slack; Ouvrix's admin, invited in step 3,
then adds an Ouvrix machine to the company tailnet, and you run `join` again.

## Step 5. Let Ouvrix reach it, and test

1. Within the guard's 30 minutes, post in Slack, tagging Ouvrix, with this machine's new address
   from `tailnet.sh status`:
   "I shared my machine on <Company>'s tailnet. Please accept the share, then run:
   `ssh <user>@<new address> 'mkdir -p ~/.coworker/tailnet-reach && echo "$SSH_CONNECTION" > ~/.coworker/tailnet-reach/ouvrix-ok'`
   and tell me when it ran."
2. When they say it ran: `bash tailnet.sh check`. On `WORKS` the watchdog stands down. If you
   find `rolled-back` in the state folder, you are on the old tailnet again: say so in Slack, fix
   what `check` named, and run `join` again.

**The test.** `tailnet.sh check` prints `WORKS` only when all five hold: Tailscale is running; this
machine is on `TAILNET_NAME`; it is tagged `tag:always-on`; it has a 100.x address; and Ouvrix
wrote the marker over SSH, from a tailnet address, to this machine's new address, after the join.
Anything else prints `NOT YET:` and the first thing missing. Report the result in Slack.

## Step 6. End the setup token

`bash tailnet.sh end-setup` once `check` says `WORKS`. It deletes the setup token at Tailscale and
in 1Password. From here the two OAuth clients do all the work, and no person's token is held.

## Step 7. Employee computers: one line from the person

For each person:

1. `bash tailnet.sh add-computer mac <hostname>` (or `windows`). It makes a one-off, pre-approved
   key that lasts 7 days, tagged for that system, and writes **one line** to a file only you can
   read. The line carries the key, your public key and the hostname inside it.
2. Send the line privately (direct message or the person's work email, never a channel) with one
   sentence: "Open Terminal (on Windows: PowerShell), paste this line, press Enter, and approve
   what your computer asks." Then delete the file. `00-company/add-your-computer.md` is the page
   to link for the person.
3. What the person approves: on a Mac, their Mac password, and **Allow** when macOS asks to add
   Tailscale's network settings; on Windows, **Yes** to Windows' administrator prompt. On a Mac,
   if the command line can't turn Remote Login on, the line opens the Sharing window and asks for
   that one switch. `add-computer-mac.sh` and `add-computer-windows.ps1` beside this file are what
   the line runs; they print `STOPPED:` and ask for a photo of the window if anything fails.
4. When the person's machine shows in `bash tailnet.sh devices`:
   `bash tailnet.sh finish <hostname> <their user> mac` (or `windows`). Over SSH it proves your key
   signs in and that a password is refused, checks on Windows that the SSH firewall rule allows the
   tailnet (100.64.0.0/10) only, and installs Claude Code with Anthropic's installer
   ([Claude Code setup](https://code.claude.com/docs/en/setup)). It prints `DONE` or `NOT YET:`
   and the first thing missing. Then set up the rest over the same SSH: the kit
   (`03-onboarding/kit/INSTALL.md`), the company folder and Medic.

To remove a computer: `bash tailnet.sh devices`, then the console's **Machines**, its menu,
**Remove**.

## Afterwards

- Record each machine (name, person, OS, 100.x address) where the company keeps its fleet list.
- Tell Ouvrix it can remove this machine from Ouvrix's own tailnet.
- Ask Ouvrix for the old profile to be logged out once `check` has said `WORKS` for a week.

This is the master copy, in Ouvrix's company template
(`03-onboarding/company-template/.claude/skills/tailnet-setup/`). A company's copy fills in the
values table; change the master and release it, rather than editing a copy.
