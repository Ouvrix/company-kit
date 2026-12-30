---
key: medic
name: "Medic: keep this machine, the lead and the timers healthy"
owner: medic
objective: "This machine, the lead and the timers stay healthy, and a failing check is fixed or reported"
used_by: "the lead"
enabled: true
trigger: "schedule: every 5 minutes; heartbeat, then script check first, model only when a check fails"
schedule: "*/5 * * * *"
check: "bin/heartbeat.sh; bin/timers-sync.sh; bin/disk-trim.sh; ./doctor.sh --fails --record"
class: routine
max_turns: 30
timeout: "20m"
report_to: one comment on the work-list item "Machine health"; a line in for-director.md when a person must act
proof: "checks failing on this machine: the FAIL lines ./doctor.sh --fails prints"
fail_when: "proof_after is above 0 and not lower than proof_before, unless every remaining FAIL is on for-director.md with what the person must do"
---
**Stage contract.**

- **Schedule:** Every 5 minutes (`schedule:` above).
- **Reads:** `bin/heartbeat.sh` (posts this machine's heartbeat to the Board, prints nothing), `bin/timers-sync.sh` (fetches; when a job file under `01-agents/` changed on `main`, fast-forwards the clone and re-runs `bin/install-timers.sh --apply`, no model), `bin/disk-trim.sh` (under 15 GB free with Colima running, trims the Colima disk, at most once an hour, prints nothing), then `./doctor.sh --fails --record`, the keeper's and timers' state.
- **Does:** keeps this machine, the lead session and the timers healthy.
- **Writes:** `<run-state>/doctor-last` (by `--record`), one comment on the item "Machine health", a line on `<run-state>/for-director.md` when a person must act, one result line.

Paths: `bin/...` and `./doctor.sh` are in the kit folder, the run's working folder; a path that starts with `kit/` or a numbered folder is from the company repo's top folder.

Medic run: keep the machine that runs the lead and every job healthy, so the team's work never
stops on a full disk, a dead session or a missing timer.

## Steps

1. Start from the output of the `check:` script, which the job runner ran first with no model: one
   `FAIL` line per failed check. Count the lines as `proof_before`.
2. Order the failed checks: the lead's session first, then timers, then the work list, then the rest.
3. Check whether a person has installed the timers on this machine: `ls <run-state>/installed`.
   The installer writes that file at the timers step of INSTALL.md. If it is missing, the install
   is not finished: report each `lead:`, `keeper:` and `timer:` line on `for-director.md` and on
   the health item (steps 13 to 15), start nothing and install nothing, and go to step 5. Turning
   the lead and the timers on for the first time is a person's decision.
4. With `<run-state>/installed` present: for `lead: no live window 0`, run `bin/keeper.sh --status`.
   If it says `off`, leave the lead off, because a person turned it off on purpose. Otherwise run
   `bin/keeper.sh --tick` once. For `keeper: service is not installed` or `timer: <key> is not
   installed`, run `bin/install-timers.sh --apply`, which also removes timers whose job file is gone.
5. For `lead: waiting on a permission prompt`: read the prompt with
   `tmux capture-pane -p -t <slug>-lead:0 | tail -n 25` and write its text on `for-director.md`.
   Leave the answer to a person, because the prompt asks for a permission nobody has given yet.
   For `lead: waiting on the external-imports prompt`, the keeper has already written the alert:
   press no key in that session and don't restart it, because the prompt is a security consent.
6. For `worker: claude -p pid <pid>`: check it with `ps -o etime=,args= -p <pid>`. If it is a job
   run past its timeout, stop it with `kill <pid>`, that PID only.
7. For `disk:`: list the folders in `<run-state>/work/` with `git -C <folder> status --short` and
   `git -C <folder> branch --show-current`. Remove each clean worktree whose branch is merged, with
   `git worktree remove <folder>`. Then delete run folders in `<run-state>/jobs/runs/` older than
   14 days.
8. For a lock left behind in `<run-state>/jobs/locks/`: read its `pid` file, and remove the lock
   only when `kill -0 <pid>` shows the process is gone.
9. For `work list:`: run `bin/worklist open-count` and read the error. If the sign-in has expired,
   write the tool's own sign-in command on `for-director.md`, because a sign-in needs a person.
10. Failed jobs are not in your check: the project manager pass puts each failed job on an item,
    and the retro looks for the cause. `./doctor.sh` without `--fails` still lists them.
11. For `boot: lingering is off`: run the command the line names.
12. Run `./doctor.sh --fails --record` again (it refreshes the result Ouvrix's kit watch reads) and count the `FAIL` lines as `proof_after`.
13. Find the health item with `bin/worklist list all all`: its title is "Machine health". If there
    is none, make it with `bin/worklist create "Machine health" -`.
14. Comment on it with `bin/worklist comment`: what failed, what you did, the re-check result and
    the exact next step, in 120 words or fewer.
15. Read `MACHINE_ROLE` in `kit.conf.local`, else in `kit.conf`; with `<run-state>/medic-only` present
    it is `employee`. On an `employee` machine, heal quietly: do steps 1 to 14 and add a
    line to `for-director.md` only for a `FAIL` that needs a person. On an `always-on` box, fail loud:
    add a line to `for-director.md` for every `FAIL` still left after step 12, fixed or not. If the medic
    itself stops, `bin/medic-watch.sh` (run by the keeper) writes an `ALERT` there; see #565.
    For each `FAIL` that needs a person, add one dated line to `<run-state>/for-director.md`: what
    is wrong, and the one thing to do.
16. Write the result line to `<run-state>/logs/medic.result`:
    `<UTC> medic proof_before=<n> proof_after=<n> pass|fail <what you fixed>`.

Limits: the two in `kit/JOBS.md`. Stop a process by its PID, after checking what it is.
