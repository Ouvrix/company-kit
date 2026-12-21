---
key: pm-pass
name: "Project manager pass: every blocked item has an ask that went out, every item has an owner"
owner: project manager
objective: "No item is stuck: every blocked item has an ask that went out, and every item has an owner"
used_by: "the lead"
enabled: true
trigger: "schedule: weekdays 08, 10, 12, 14, 16, 18:00; script check first, model only when an item is stuck or a job's last run failed"
schedule: "0 8,10,12,14,16,18 * * 1-5"
check: "bin/pm-check.sh"
class: routine
max_turns: 40
timeout: "30m"
report_to: a dated comment on each item touched
proof: "stuck items: the `count:` line of bin/worklist stuck"
fail_when: "proof_after is not lower than proof_before, unless both are 0. A comment alone moves nothing: the count falls only when an ask went out with its proof, an owner was set, or the item went back to work"
---
**Stage contract.**

- **Schedule:** Weekdays 08:00 to 18:00, every two hours, in `TIMEZONE` (`schedule:` above).
- **Reads:** the `bin/pm-check.sh` output, `bin/worklist stuck`, the failed-job list.
- **Does:** makes sure every blocked item has an ask that went out and every item has an owner.
- **Writes:** owners, `Asked:` comments, new items for failed jobs, one result line.

Paths: `bin/...` and `./doctor.sh` are in the kit folder, the run's working folder; a path that starts with `kit/` or a numbered folder is from the company repo's top folder.

Project manager run: make every blocked item show who was asked, when and where, or put it back
in its owner's work. Then send stuck work back to its worker, give every item an owner and put
each failed job on an item.

`blocked` means the item waits on someone outside the team, so it needs proof that the ask went
out. `parked` means "not now": it needs no ask, only a comment that says who parked it and why.

Proof of an ask is mechanical, so the check counts it with no model. It is a comment line that
starts with `Asked:` or `Chased:` and carries a link or an id, such as
`Asked: Dana, 2026-01-12, https://example.com/thread/12` or `Asked: Dana, 2026-01-12, id: 4471`.

## Steps

1. Start from the output of the `check:` script, which the job runner ran first with no model: one
   line per stuck item (`<id> <reason> <title>`), `count: <n>`, one line per failed job, and
   `failed jobs: <n>`. Note the count as `proof_before`. Do every step, whichever number started the run.
2. Check your access: `bin/worklist open-count`. If the work list is refused, write a fail result
   line that says so and stop.
3. Take the first `no-ask` or `stale-ask` item. Read it with `bin/worklist show <id>`, every
   comment, oldest first. Find the ask: who must answer, what they must answer, and when it was sent.
4. If a comment shows the ask went out (a link, a message id) and no `Asked:` line exists, add the
   `Asked:` line with that link or id, using `bin/worklist comment`.
5. If nothing shows the ask went out and the ask is for someone on the team, post the ask as a
   comment, give them the item with `bin/worklist set-owner`, and add the `Asked:` line with the
   link or id `bin/worklist comment` printed.
6. If nothing shows the ask went out and the ask is for the Director or anyone outside the team,
   write the exact text to send in a comment, in the reader's language, and give the item to the
   lead with `bin/worklist set-owner`. The lead sends it by the company's own channel and adds the
   `Asked:` line. A comment on the item reaches nobody outside the team, so it is never the proof.
7. If nobody outside the team needs to be asked, run `bin/worklist set-state <id> open` and say in
   a comment that the item has no ask to wait on, so it returns to its owner's work.
8. For a `stale-ask` item with no answer since the ask, chase once as step 5 or 6 allows, and add
   `Chased: <who>, <date>, <link or id>`. A follow-up date is the latest day to chase, so chase now.
9. Comment on the item, dated, 120 words or fewer: what you did, what you checked and how, what is
   left, and the exact next step. Steps 4 to 8 can share this comment.
10. Go back to step 3 for the next item, until each has had one step or 15 minutes have passed.
11. List the parked items with `bin/worklist list parked` and check that a comment on each says who
    parked it and why. Where none does, ask the item's owner for that line in one comment, unless
    your request is already the newest comment.
12. Find the workers who explained instead of fixing: among the items of `bin/worklist list open`,
    keep each whose newest comment says why the work can't move and names no change the worker made.
13. Rule on each blocker step 12 kept. Decide the way through yourself: another route the worker
    can take, a new owner, or `blocked` with the ask sent as steps 5 and 6 say. Comment the ruling
    and the exact next action, so the next worker run does that action first.
14. Read the proof on each item of `bin/worklist finished`. If the proof is a plan or a draft with
    no live result (no link, command output or file that shows the **Done when** met), run
    `bin/worklist set-state <id> open` and comment which live result is missing.
15. Give every `no-owner` item an owner with `bin/worklist set-owner`, chosen from the item's
    content, with a one-line comment that says why.
16. For each `job <key> last run failed` line: run `bin/run-job.sh <key> --dry`, read what the
    check prints, and read the newest folder `<run-state>/jobs/runs/<key>-*/` for the run's output.
17. Put the cause on an item: comment the fail line and the cause on the job's open item, or make
    one with `bin/worklist create`, with a **Done when** line, owned by the lead. If the item
    already carries this fail line, add only what is new.
18. Run `bin/worklist stuck` again and note its count as `proof_after`.
19. Write the result line to `<run-state>/logs/pm-pass.result`:
    `<UTC> pm-pass proof_before=<n> proof_after=<n> pass|fail <items touched>`.

Limits: the two in `kit/JOBS.md`. A message to a person outside the company goes out
through the lead, so each ask has one sender and one record.
