# Install the kit

This page is for the AI coworker that installs the kit on the client's always-on machine: macOS,
or Ubuntu on Linux or WSL2. Do the steps in order. Each step has a check; go on only when the
check passes. Every command runs from the kit folder inside the client's own repo.

The kit writes in two places only: the kit folder, and the run-state folder (`STATE_DIR` in
`kit.conf`, `~/.coworker` unless changed). Timers go where the machine keeps them, and only at step 9.

## Before you start

- The kit folder is committed in the client's own repo, and that repo is cloned on this machine.
  The client owns its copy, so the kit runs with no outside service.
- The machine has `claude`, `git`, `tmux`, `jq` and the work list's own program (`gh` for GitHub).
- `claude` is signed in to the client's Claude account, and `gh` to the client's GitHub account
  (`gh auth login`). Sign-ins are done by a person, once.

## Steps

1. **Write the settings.** Run `./install.sh`. It writes `kit.conf` from the example and stops.
   Fill in every line: the client slug, the lead's name, the Director, the repo's path, the time
   zone, the work list's adapter and its ids. Set `CLAUDE_BIN` to what `command -v claude` prints.
   Check: `./install.sh` run again prints `ok` for every program and a plan of timers.

2. **Fill in the goals.** Edit `goals.md` with the Director: how the company makes more money, the
   number to watch, and the staff not yet active in Claude.
   Check: `grep -c "fill in" goals.md` prints `0`.

3. **Commit and push** `kit.conf` and `goals.md` on a branch, open a pull request and have it
   merged. Jobs read their instructions and `goals.md` from the main branch, and `kit.conf` from
   this clone.
   Check: `git log origin/main -1 -- goals.md` shows your commit. `kit.conf` holds no password.

4. **Prepare the work list.** Run `bin/worklist setup`.
   Check: it prints `setup: ok`, and `bin/worklist open-count` prints `open: <n>` with the number
   you see in the tool itself.

5. **Try every work-list command on a test item.** Run `bin/worklist create "Kit test item" "Made
   by the install; safe to close."`, then `show`, `comment`, `set-owner`, `set-state` with each
   state, and `close` on the id it printed.
   Check: each command prints the line `bin/worklist help` gives for it, and the tool shows the change.

6. **Dry-run every job.** Run `bin/run-job.sh <key> --dry` for `medic`, `pm-pass`, `qa-gate`,
   `lead-loop`, `seat-pass` and `retro`. With a second Claude seat, set `CLAUDE_CONFIG_DIR_BACKUP` in `kit.conf` first.
   Check: each prints its model, tools and prompt, or its log line in
   `<run-state>/jobs/results.log` says `check ok, no model run`. A line that starts `fail:` names
   what to fix.

7. **Run every job once by hand.** Run `bin/run-job.sh <key>` for each of the five, one at a time.
   Read the run's `out.txt` and `err.txt` in the newest folder of `<run-state>/jobs/runs/`.
   The medic and the lead loop start no session and install no timer at this step: they repair
   those only once `<run-state>/installed` exists, which step 9 writes.
   Check: the job's last line in `results.log` ends in `pass`, or says `check ok`. If Claude asks
   to trust the folder `<run-state>/wt/<key>`, open `claude` in that folder once and accept, then
   run the job again.

8. **Start the lead by hand.** `bin/keeper.sh --print-cmd` shows the session, folder and command
   a start would use, and starts nothing: when a lead already runs, compare it with `ps` first.
   Run `bin/keeper.sh --tick`, then `tmux attach -t <slug>-lead`.
   If Claude asks to trust `LEAD_DIR` ("Is this a project you created or one you trust?"), accept
   it once; it lasts. The keeper leaves that question for a person.
   Check: the lead's Claude session is open in window 0 and answers. Detach with Control+B, then D.
   `bin/keeper.sh --status` prints `running`. Then stop the lead (`/exit`), run `bin/keeper.sh
   --tick` again, and attach: the lead is back at its ready prompt with no question on screen.

9. **Install the timers.** Read the plan with `bin/install-timers.sh --print`, then run
   `bin/install-timers.sh --apply`.
   - If it prints `medic-only computer`, someone started the Medic here alone first: delete the
     file it names and run it again.
   - Linux: run `loginctl enable-linger $USER` once, so timers run with nobody logged in. Check a
     timer's schedule with `systemd-analyze calendar "<the OnCalendar value>"`.
   - WSL2: keep `systemd=true` under `[boot]` in `/etc/wsl.conf`, and keep the distro running. In
     an administrator PowerShell, as the Windows user who owns the distro, run
     `powershell -ExecutionPolicy Bypass -File <path to the kit>\bin\wsl-keepalive.ps1 -Distro <name>`.
     It starts the distro at boot and brings it back within 5 minutes if it stops. If the machine
     already has a keepalive task, add `-TaskName <its name>` to replace it. Check: run
     `wsl --terminate <name>` (this stops everything running in the distro), wait 6 minutes without
     opening it, then `wsl -l -v` shows it `Running`.
   - macOS: turn on automatic login for this user, because the agents load at login. Set the
     machine's clock to the `TIMEZONE` of `kit.conf`.
   Check: `./doctor.sh` prints `ok` for every timer and for the keeper.
   After a kit update, the keeper restarts itself within a minute when `keeper.sh`, `lib/common.sh`
   or `kit.conf` changes. Run `bin/install-timers.sh --apply` again when a job's `schedule:` changes.

10. **Test a restart.** Restart the machine. Touch nothing for two minutes.
    Check: `./doctor.sh` prints `ok` for the lead and every timer. A machine that fails this test
    stops working the first night it restarts.

11. **Show the Director.** Open `README.md` with them: their list (`<run-state>/for-director.md`),
    the off switches, and `./doctor.sh`.
    Check: the Director turns one job off and on again themselves.

12. **Watch the first day.** Read `<run-state>/jobs/results.log` at the end of the first working day.
    Check: every job has run, and each fail has an item on the work list.

Run every job once by hand and fix what breaks before trusting a timer.

## When something fails

| You see | Do this |
|---|---|
| `fail: no repo at ...` | set `REPO_DIR` in `kit.conf` to the clone's path |
| `fail: ... is not on main` | merge the kit folder to the main branch, or set `BRANCH` |
| `held: ... GB free, under 5` | free disk space; the medic job lists what it can remove |
| `held: usage cap` | the day's cap is reached (job runs and workers count alike); raise `MAX_MODEL_RUNS_PER_DAY` with the Director |
| `worker-<name> stopped: past WORKER_TIMEOUT` | a worker ran past its time limit and was stopped; read its log in `<state>/workers/`, and raise `WORKER_TIMEOUT` with the Director only if the work needs it |
| `skipped: off...` | a person turned the job off; the line shows who and why |
| `fail: check can't run, no model run: ...` | the job's check could not read what it counts; the line names the sign-in or connector to repair |
| `worklist: github: can't list` | run `gh auth status`; a person signs in again if it has expired |
| the lead waits on a permission prompt | the keeper declines it at its next check and writes the tool on `<state>/for-director.md`; add the tool to `ALLOWED_TOOLS` in `kit.conf` if the lead needs it. It leaves the folder-trust prompt alone and notes it once: a person accepts that one in `tmux attach -t <slug>-lead` |
| `lead: waiting on the external-imports prompt` | a `CLAUDE.md` imports a file outside `LEAD_DIR`. The keeper writes one ALERT on `<state>/for-director.md` and never answers, because it is a security consent. A person runs `tmux attach -t <slug>-lead`, reads the files it lists, and chooses |

## Take a new version of the kit

Your own files stay. `kit.conf`, `kit.conf.local` and `goals.md` are always yours. If you added files to
the kit folder, or changed one of Ouvrix's on purpose, list each in `kit.keep` in your kit folder: one
path a line, a file, a folder or a pattern such as `test/acme-*`. Then, in your repo:

```bash
git clone https://github.com/Ouvrix/company-kit.git ~/GitHub/company-kit-source   # or git -C ~/GitHub/company-kit-source pull
git fetch origin
git checkout -b kit-update origin/main
bash ~/GitHub/company-kit-source/kit/bin/kit-update.sh --dry-run ~/GitHub/company-kit-source/kit kit
bash ~/GitHub/company-kit-source/kit/bin/kit-update.sh ~/GitHub/company-kit-source/kit kit
bash kit/test/run-all.sh
```

Read the dry run first: it names every file it adds, changes, deletes or keeps. If files are yours and
there is no `kit.keep`, it changes nothing and lists them.
It also changes nothing when a file it would replace or delete is not in your last commit (untracked,
ignored, or edited since): it names each one, so you can keep it in `kit.keep`, or commit it or move it
away, and run the update again. When your `kit.conf` or `kit.conf.local` holds
lines the new kit doesn't know, it changes nothing and names them all at once, because every script would
stop on them. A line that isn't `NAME=value` is named by its number, never shown. Land the branch through a pull request.
Once the timers are on, merging installs it: within about 15 minutes the medic brings the box's clone up
to `main`, and the keeper restarts itself on the new code. The lead's session keeps running. So before you
merge, have on the box every line `kit.conf.local` needs.
A kept file gets no more fixes from Ouvrix, so keep one of Ouvrix's files only while you need your version.

## Remove

Run `bin/install-timers.sh --remove`, close the lead's tmux window, and delete the run-state folder.
