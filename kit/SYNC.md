# The sync service (macOS)

It keeps the company folder on the always-on Mac in step with the company's repo on GitHub, once a
minute, with no model and nobody running git. It is not installed by `install.sh`: whoever runs the
machine installs it with the command below.

## What syncs

The clone is the one you name, such as `~/GitHub/<your-repo>`. Its `origin` is your repo on GitHub.

| Direction | What |
|---|---|
| Comes down | Everything on `main` |
| Goes up | Files under the folders sent up only, committed as `sync-service` straight to `main`. They are `03-work/` and `04-memory/_inbox/` unless you name your own |

**Whatever is saved in the folders sent up goes to `main` in about a minute, and nobody reviews it.**
Keep passwords, keys and drafts out of them: git history keeps what was sent, even after you delete it.

A task is one file in `03-work/`. Once it is on `main` in your repo, it is on the machine within
about a minute.

## Your own folders

Name them when you install, separated by spaces:

```bash
bash kit/bin/sync-service.sh install ~/GitHub/<your-repo> --send "03-plans 04-memory/_inbox"
```

Or set `SYNC_FOLDERS=03-plans 04-memory/_inbox` in `kit/kit.conf.local` (this machine) or
`kit/kit.conf` (every machine) and install again. `--send` wins, then `kit.conf.local`, then `kit.conf`,
then what the last install used. The first folder also holds the conflict notes, in `_conflicts/`.

Install refuses the whole repo, a path outside it, `..`, a folder that starts with a dot (`.git`,
`.github`, `.claude`), and a name with a space.

## GitHub access

It uses a sign-in the clone already has, and stores no key and no token. That account needs read
access to the repo to receive, and write access that may push to `main` to send.

launchd starts the service, and a sign-in that works in your terminal can fail there: an SSH key held
by 1Password is one case. So when `origin` is a GitHub SSH address (`git@github.com:…`), install first
tries HTTPS with the clone's credential helper (`gh auth login`, then `gh auth setup-git`), and keeps
SSH if that doesn't work. The choice is written only in the LaunchAgent's environment. Your git
config and the clone's stay as they are.

## Install, check, undo

`kit` below is this folder. Put the clone on `main` first.

```bash
bash kit/bin/sync-service.sh install ~/GitHub/<your-repo>
bash kit/bin/sync-service.sh check ~/GitHub/<your-repo>   # ends in WORKING or NOT WORKING
bash kit/bin/sync-service.sh undo ~/GitHub/<your-repo>
```

- **Install** first has launchd itself read `main`, and tests a push without sending anything. If launchd
  can't read, it names the sign-in that failed and installs nothing; an earlier install stays as it
  was. If it can read but not push, it installs with a warning. The account must be logged in at the
  Mac's screen. It then copies
  `sync.sh` to `~/.coworker/sync/<your-repo>/`, writes
  `~/Library/LaunchAgents/com.ouvrix.sync.<your-repo>.plist` and loads it. If launchd refuses the new
  service, the earlier install is put back and started again. If launchd refuses that one too, nothing
  syncs: log in at the Mac's screen, run install again, then run check. If the earlier service doesn't
  stop within about 10 seconds, the new version isn't installed. The earlier one was asked to stop and may
  still do so, and then nothing syncs: run install again in a minute, then run check. Run install again
  after updating the kit.
- **Check** reads only: whether the LaunchAgent is loaded, the folders sent up, the sign-in, the last
  run, the last good pass, recent lines of `sync.log`, and how many conflict notes are open. It says
  NOT WORKING when the last run failed or the last good pass is over three minutes old. The same from launchd itself:
  `launchctl print gui/$(id -u)/com.ouvrix.sync.<your-repo>`.
- **Undo** unloads the LaunchAgent and removes the plist and the copy. The clone, its history and the
  log stay. To take back a file it sent, revert that commit (`git revert <commit>`).

## When it holds back

| Status | Meaning | What to do |
|---|---|---|
| `skipped` | The clone isn't on `main`, or a merge, rebase, cherry-pick, revert or stash conflict isn't finished. Nothing is touched until it is | Finish it, then `git switch main` |
| `blocked` | Something only this machine has is where a change from GitHub would go: an uncommitted edit, or an untracked or ignored file. Yours is kept, and `check` names it. Also two names that differ only by case | Commit it on a branch, move it away, or rename it |
| `held` | `main` has a local commit outside the folders sent up. It is never pushed | Move it to a branch and open a pull request |
| `conflict` | The two sides couldn't be combined. The clone is as it was | Ask Ouvrix, with what `check` prints |
| `offline` | GitHub didn't answer, or refused the sign-in | `gh auth status`, then install again: it tests the sign-in |
| `push-failed` | GitHub refused the push, such as a protected `main` | Allow this account to push to `main`. Until then files still arrive, nothing goes up, and `check` says NOT WORKING |

When two machines change the same file, GitHub's version stays at the path and this machine's goes
whole into a note in `_conflicts/` in the first folder sent up (`03-work/_conflicts/`). The lead copies over what is missing and deletes the note.

## Limits

- macOS only.
- A file written in the last 5 seconds waits for the next minute.
- An ignored file, such as a local settings file, is never sent and never replaced.
- If you staged a file in the folders sent up and then changed it, the changed version is sent. The staged one is
  kept in `~/.coworker/sync/<your-repo>/kept/`.
- It doesn't lock the other folders, so your agents can keep working in the same clone.
