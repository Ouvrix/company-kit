---
key: lead-follow-up
name: "Lead follow-up: the next message for every lead that is due"
owner: sales
objective: "No lead goes without its next message on the day it is due"
used_by: "the salesperson"
enabled: true
trigger: "on demand until the company turns sales on: the lead runs bin/run-job.sh lead-follow-up. To put it on a timer, set schedule: to five cron fields and run bin/install-timers.sh --apply"
schedule: ""
check: ""
class: routine
max_turns: 40
timeout: "30m"
report_to: "a dated comment on each lead's work-list item, with the next follow-up date"
proof: "leads due: Sales items whose last comment's follow-up date is today or earlier"
fail_when: "a lead counted as due at the start has no new dated comment at the end"
---
**Stage contract.**

- **Schedule:** on demand (`schedule:` empty, so no timer). Add five cron fields when the company turns sales on.
- **Reads:** the work-list items owned by `Sales`, `00-company/brand-and-voice.md`, `00-company/operations.md`.
- **Does:** writes the next follow-up for every lead that is due, and sends it or hands its exact text to the lead's owner.
- **Writes:** the message, a dated comment on each lead's item, one result line.

Paths: `bin/...` are in the kit folder, the run's working folder; a path that starts with `kit/` or a numbered folder is from the company repo's top folder.

Follow-up run: no lead goes cold for lack of a follow-up.

## Steps

1. Read `01-agents/sales/CONTEXT.md` and `00-company/operations.md`: who owns which leads, and
   whether the agent writes to prospects itself.
2. List the open items owned by Sales with `bin/worklist list open Sales`. Read each with
   `bin/worklist show <id>`. A lead is due when its last comment's `Next follow-up:` date is today
   or earlier, or it has none. Count the due leads as `proof_before`.
3. For each due lead, write the next message: one ask, one reason to answer, in the lead's
   language and the company's voice, with no price, discount or date the repo does not give.
4. Send it when `00-company/operations.md` lets the agent write to prospects. Otherwise post its
   exact text on the item and give the item to the lead's owner with `bin/worklist set-owner`.
5. Comment on the item with `bin/worklist comment`: what went out or who has the text, and
   `Next follow-up: <date>` (three working days later unless the lead named a date).
6. Close an item as won or lost with `bin/worklist close` when the lead answered yes or no.
7. Count the due leads again as `proof_after`, then write the result line:
   `<UTC time> lead-follow-up proof_before=<n> proof_after=<n> pass|fail <why>`.
