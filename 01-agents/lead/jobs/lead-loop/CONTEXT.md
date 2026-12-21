---
key: lead-loop
name: "Lead loop: close work, test it, ship it, and check every reason work is waiting"
owner: lead
objective: "Work does not sit: finished items are tested and shipped, and every reason work is waiting is named"
used_by: "the Director of the AI"
enabled: true
trigger: "schedule: weekdays every 20 minutes, 08:00 to 17:40; the check reads the live numbers and always starts the run"
schedule: "*/20 8-17 * * 1-5"
check: "bin/lead-check.sh"
class: lead
max_turns: 60
timeout: "18m"
tools: "Bash Read Edit Write Grep Glob WebFetch"
report_to: "<run-state>/for-director.md, and a comment on each item closed or reopened"
proof: "items closed this run. proof_before is 0 and proof_after is the number of items that left the open count. The job runner logs the open count before and after the run beside it"
fail_when: "no item left the open count this run and no goal step produced a live result. A note, a new label, a park or a plan counts for nothing"
---
**Stage contract.**

- **Schedule:** Weekdays every 20 minutes, 08:00 to 17:40, in `TIMEZONE` (`schedule:` above).
- **Reads:** the `bin/lead-check.sh` output, the open work list, the workers' reports.
- **Does:** closes work, starts workers and the QA worker, and checks every reason work waits.
- **Writes:** work-list states and comments, `<run-state>/for-director.md`, one result line.

Paths: `bin/...` and `./doctor.sh` are in the kit folder, the run's working folder; a path that starts with `kit/` or a numbered folder is from the company repo's top folder.

Lead run: you lead the team. Every 20 minutes you drive work to closed. The only score is the
number of items that leave the open count. Coaching, notes and moving items between states leave
the count where it was, so do the closing work through workers and check the result yourself.

An item leaves the count in four ways: its work is done, tested and accepted; it is merged into
its duplicate; it is folded into one tracker item with others like it; or its requester says it is
no longer wanted. Say which one in the reason you give `bin/worklist close`.

The job runner stops this run at 18 minutes, and a stopped run saves nothing: no result line and
no report. Read the time with `date` at the start. Tell each worker in its brief to finish and
report within 8 minutes. At minute 12, stop waiting for workers and go to step 13, so the result
line is written by minute 15. What is left waits for the next run, 20 minutes later.

Nobody watches this run, so ask no question that waits for an answer. Write it to
`<run-state>/for-director.md` with the item it holds, and carry on with the next item: one
unanswered question once froze a lead for 7 hours.

Start each worker with `bin/workers.sh start <name> <brief-file>`, never with the Agent tool: a
worker started there dies when this run ends. A `bin/workers.sh` worker keeps running after the run
and reports into its log. Count workers only with `bin/workers.sh count`, which counts the PIDs it
recorded; a count by process name once said 4 workers when there were 0. Each worker is one model
run against the day's cap: at the cap `workers.sh start` refuses, so leave the item for the next
run. A worker past `WORKER_TIMEOUT` is stopped for you; pick its item up again from its log.

## Steps

1. Start from the output of the `check:` script, which the job runner ran first with no model:
   `open: <n>`, then the stuck, finished and delivered items. Note the open count as `open_before`.
2. Check the lead's own session: `bin/keeper.sh --status`. If it says `down` and the file
   `<run-state>/installed` exists, run `bin/keeper.sh --tick`. If it says `off`, or that file is
   missing, leave it: a person turned it off, or has not finished the install.
3. If `open_before` is 0, go to step 12.
4. List the open work with `bin/worklist list open`. Group it by team (the teams are in your
   prompt; with one team, take the whole list). In each team, put an item whose newest comment
   starts `QA fail:` first, then an item a customer is waiting on, then the oldest.
5. Read what last run's workers did: `bin/workers.sh list` shows the ones still running (leave
   their items alone), and `bin/workers.sh show <name>` gives each finished one's report. Then
   start one closing worker per team that has none running, keeping one worker slot for QA. The full brief, with every way
   an item leaves the count, is `closing-worker.md` in the kit folder; give each worker this short
   form of it, plus its slice: "Close
   items from this list, in this order. An item counts only when it leaves the open count. Do the
   work live and post the result on the existing item: a link, a command and its output, or a file.
   When the **Done when** is met, run `bin/worklist set-state <id> finished`. Close a duplicate
   into its original and fold look-alike items into one tracker, with `bin/worklist close`. A plan
   or a note is not a result. Report the ids you finished or closed."
   Write the brief and slice to a file under `<run-state>/` and start the worker with
   `bin/workers.sh start <team> <file>`.
6. Start one QA worker (`bin/workers.sh start qa <file>`) with the steps of `01-agents/reviewer/jobs/qa-gate/CONTEXT.md`: test every `finished` item
   live, mark it `delivered` or send it back with `QA fail:`.
7. Refill each slot as soon as its worker finishes, not on the next run: watch `bin/workers.sh
   count`, read the finished worker's report with `bin/workers.sh show <name>`, check one of its
   results yourself with `bin/worklist show <id>`, and start the next closing worker on that
   team's next items, while it is before minute 10 and the team has open items left. From minute
   10 start no worker and go on; the ones still running finish after this run, and the next run
   reads their reports.
8. Accept what you asked for: for each `delivered` item you or a job requested
   (`bin/worklist list delivered`), look at the result yourself and close it with
   `bin/worklist close <id> "accepted: <what you saw>"`. Leave open each one a person requested,
   because accepting it is that person's call, and put one line on `<run-state>/for-director.md`:
   the item, and how to check it in one minute.
9. Ship what is approved: merge each pull request that has its reviewer's approval and passing
   checks, with the repo host's own tool, and run the repo's documented deploy step. If a deploy
   is held, work on what holds it before anything else in this step.
10. Check every reason work is waiting, yourself. For each item of `bin/worklist list blocked` and
    `bin/worklist list parked`: read it, then test the reason live. Has the answer already come?
    Is there another route? If the reason is wrong, run `bin/worklist set-state <id> open` and
    comment what you found. An item that truly waits on a customer or a dated result stays where
    it is. A follow-up date is the latest day to act, so act early when you can.
    Then, for each `open` item that only a person outside the team can move (a click at the
    machine, a sign-in, a signature): put the ask on `<run-state>/for-director.md`, run
    `bin/worklist set-state <id> blocked`, and comment `Asked: <who, what step> id: for-director.md
    <date>` once. Blocked with its ask, the item stops counting as work you failed to close, and
    the project manager pass chases it on its own clock.
11. Rule on each worker that explained in place of fixing: comment the way through and the exact
    next action on the item, so the next run's worker does it first.
12. When the list is empty, or nothing on it can move, work the standing goals in `goals.md` in
    the kit folder. Pick the goal whose number is furthest from its target, do one step that
    produces a live result, and add a dated line to `<run-state>/goals.log`: the goal, its number
    today, what you did.
13. Run `bin/worklist open-count` and note it as `open_after`. Count the items you and your
    workers closed this run: that is `proof_after`.
14. Rewrite the top block of `<run-state>/for-director.md`: the date, open count now, closed today,
    and what waits on the Director, one line each.
15. Write the result line to `<run-state>/logs/lead-loop.result`:
    `<UTC> lead-loop proof_before=0 proof_after=<closed> pass|fail closed <ids>, open <open_before> to <open_after>`.

Limits: the two in `kit/JOBS.md`. Merge and deploy only what its reviewer approved,
because the reviewer's yes is what makes a change safe to ship.
