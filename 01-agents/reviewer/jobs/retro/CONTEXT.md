---
key: retro
name: "Retro: find the three causes that cost the most, and propose each fix as a pull request"
owner: retro
objective: "The three causes that cost the most each get a fix in a pull request"
used_by: "the Director of the AI"
enabled: true
trigger: "schedule: checked every hour; the check starts the model once a week, when a job has failed twice running, and when a scheduled job has written nothing for a week"
schedule: "30 * * * *"
check: "bin/retro-check.sh"
class: heavy
max_turns: 60
timeout: "40m"
report_to: one pull request, one work-list item that links it, and a line in for-director.md
proof: "causes named with a proposed fix in an open pull request this run"
fail_when: "a failed or held run is in the log and no pull request was opened, or a cause is named without the log line that shows it. A week with no failed or held run passes with proof 0 and says so"
---
**Stage contract.**

- **Schedule:** Checked every hour at :30; due weekly, after a job fails twice running, or when a scheduled job wrote nothing for a week (`schedule:` above).
- **Reads:** `bin/retro-check.sh` output and `<run-state>/jobs/results.log`.
- **Does:** finds the three causes that cost the most and proposes each fix.
- **Writes:** one pull request, one work-list item that links it, a line on `<run-state>/for-director.md`, one result line.

Paths: `bin/...` and `./doctor.sh` are in the kit folder, the run's working folder; a path that starts with `kit/` or a numbered folder is from the company repo's top folder.

Retro run: make the team's own instructions better each week. Read what the jobs did, name the
three causes that cost the most, and propose a fix for each as a change to a job file or a rule.

The fix is a proposal. It goes in a branch and a pull request, and it becomes a live instruction
when the lead or the Director merges it. Leave the merge to them: an instruction that rewrites
itself with nobody reading it can't be checked or undone with confidence.

## Steps

1. Start from the output of the `check:` script, which the job runner ran first with no model: why
   the retro is due (`weekly`, a job that failed twice running, or an `alarm:` line for a scheduled
   job that has written nothing to the results log for a week). An `alarm:` job is the first cause
   to look at: its timer is likely gone, so run `./doctor.sh` and say what it shows.
2. Read `<run-state>/jobs/results.log` for the last 7 days. For each job, count its model runs,
   passes, fails, held and skipped runs, watchdog stops, and the seconds its runs took.
3. For each failed run, read `out.txt` and `err.txt` in the run folder the log line names.
4. Read the work list for the same week: `bin/worklist list all all`, and `bin/worklist show` on
   each item that carries a `QA fail:` comment or was reopened.
5. Read the last retro's pull request, if there is one. Was it merged? Did its causes come back?
6. Name the three causes that cost the most. Cost is failed runs times their minutes, plus items
   left open because of the cause. Give each cause one sentence and the log lines that show it.
   With fewer than three causes in the log, name those and stop looking.
7. For each cause, write the smallest fix: a change to one job file, one check script or one rule.
   Write a step as an action with its reason (`kit/JOBS.md`, "How to write a step").
   Where a pile of "don't" rules caused the trouble, replace the pile with the one action to take.
8. Make a worktree for the change: `git -C <repo> worktree add <run-state>/work/retro-<date> -b
   retro/<date> origin/<branch>`, where `<repo>` is the clone that holds the kit. Edit only there.
9. Run the kit's tests in that worktree: `bash test/run-all.sh` from its kit folder. Fix what your
   change broke.
10. Commit and push the branch. Open a pull request with the repo host's own tool. Its body: the
    three causes with their log lines, each change and the cause it answers, and the number to
    read next week to know whether the fix worked.
11. Make one work-list item with `bin/worklist create`: "Retro <date>: fixes to approve", with the
    pull request's link and a **Done when** line, "the pull request is merged or closed with a
    reason". Give it to the lead with `bin/worklist set-owner`.
12. Add a dated line to `<run-state>/for-director.md`: the pull request, and the three causes in
    one line each.
13. Count the causes that have a fix in the pull request as `proof_after`.
14. Write the result line to `<run-state>/logs/retro.result`:
    `<UTC> retro proof_before=0 proof_after=<n> pass|fail <the pull request's link>`.

Limits: the two in `kit/JOBS.md`. Live job files and rules change only through the
merged pull request.
