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
   Check: the job's last line in `results.log` ends in `pass`, or says `check ok`. If Claude asks
   to trust the folder `<run-state>/wt/<key>`, open `claude` in that folder once and accept, then
   run the job again.

8. **Start the lead by hand.** Run `bin/keeper.sh --tick`, then `tmux attach -t <slug>-lead`.
   If Claude asks to trust `LEAD_DIR` ("Is this a project you created or one you trust?"), accept
   it once; it lasts. The keeper leaves that question for a person.
   Check: the lead's Claude session is open in window 0 and answers. Detach with Control+B, then D.
   `bin/keeper.sh --status` prints `running`. Then stop the lead (`/exit`), run `bin/keeper.sh
   --tick` again, and attach: the lead is back at its ready prompt with no question on screen.

9. **Install the timers.** Read the plan with `bin/install-timers.sh --print`, then run
   `bin/install-timers.sh --apply`.
   - Linux: run `loginctl enable-linger $USER` once, so timers run with nobody logged in. Check a
     timer's schedule with `systemd-analyze calendar "<the OnCalendar value>"`.
   - WSL2: set the distro to start when Windows boots, for example with a Windows Task Scheduler
     task that starts it at startup, and keep `systemd=true` under `[boot]` in `/etc/wsl.conf`.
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
| `worklist: github: can't list` | run `gh auth status`; a person signs in again if it has expired |
| the lead waits on a permission prompt | the keeper declines it at its next check and writes the tool on `<state>/for-director.md`; add the tool to `ALLOWED_TOOLS` in `kit.conf` if the lead needs it |

## Remove

Run `bin/install-timers.sh --remove`, close the lead's tmux window, and delete the run-state folder.
