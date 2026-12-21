---
key: qa-gate
name: "QA gate: test finished work live before its requester is asked to accept it"
owner: QA
objective: "Finished work is tested live before its requester is asked to accept it"
used_by: "the Director of the AI"
enabled: true
trigger: "schedule: weekdays 09, 11, 13, 15, 17:00; script check first, model only when a finished item waits"
schedule: "0 9,11,13,15,17 * * 1-5"
check: "bin/worklist finished"
class: routine
max_turns: 40
timeout: "30m"
report_to: a comment on each item tested, starting "QA pass:" or "QA fail:"
proof: "finished items not yet tested: the `count:` line of bin/worklist finished"
fail_when: "an item the check listed got no QA pass or QA fail comment this run"
---
**Stage contract.**

- **Schedule:** Weekdays 09:00 to 17:00, on the odd hours, in `TIMEZONE` (`schedule:` above).
- **Reads:** `bin/worklist finished` and each finished item's proof.
- **Does:** tests finished work live before its requester is asked to accept it.
- **Writes:** a `QA pass:` or `QA fail:` comment on each item, its new state, one result line.

Paths: `bin/...` and `./doctor.sh` are in the kit folder, the run's working folder; a path that starts with `kit/` or a numbered folder is from the company repo's top folder.

QA run: test each piece of finished work live, end to end, before its requester is asked to accept it.

The gate: the worker that did the work marks it `finished` and posts its proof. A separate QA run
tests it and marks it `delivered`. The requester accepts by closing the item. The requester is the
person the item says asked for the work, or else `requester:` in `bin/worklist show`. Work is done
when someone other than its builder has tested it live.

## Steps

1. Start from the output of the `check:` script, which the job runner ran first with no model: one
   line per finished item (`<id> <title>`), then `count: <n>`. Note the count as `proof_before`.
2. Check your access: `bin/worklist open-count`. If the work list is refused, write a fail result
   line that says so and stop.
3. Order the items: one a client's customer is waiting on first, then the longest wait.
4. Take the first item. Read it with `bin/worklist show <id>`, every comment, oldest first.
5. Find its **Done when** line and the proof the worker posted: a link, a command and its output,
   or a file path.
6. If the item has no **Done when** line or no posted proof, go to step 9 and name what is missing.
7. Test the work live, end to end, yourself: open the link, run the command, read the file.
   Compare what you see with the **Done when** line, and leave the worker's summary aside.
8. On a pass: run `bin/worklist set-state <id> delivered`. Comment `QA pass:` with what you ran
   and what you saw, name the requester, and ask them to accept by closing the item. Give the item
   to the requester with `bin/worklist set-owner` when the requester has a name on the work list.
   If the requester is a person, add a dated line to `<run-state>/for-director.md`: the item, and
   how to check it in one minute.
9. On a fail: run `bin/worklist set-state <id> open` and comment `QA fail:` with the exact failing
   step, what the **Done when** line expects and what you saw. Leave the item with its owner. An
   item QA failed is the first thing its owner works next.
10. Go back to step 4 for the next item, until each is tested or 25 minutes have passed.
11. For each item you read and didn't test, comment, dated: why, and the exact next step.
12. Run `bin/worklist finished` again and note the count as `proof_after`.
13. Write the result line to `<run-state>/logs/qa-gate.result`:
    `<UTC> qa-gate proof_before=<n> proof_after=<n> pass|fail <items tested>`.

Limits: the two in `kit/JOBS.md`. A test reads: prove a result by looking at it, and
leave sending, deploying and changing a live system to the worker and the lead. Closing is the
requester's move.
