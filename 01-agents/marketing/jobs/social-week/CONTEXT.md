---
key: social-week
name: "Social week: next week's posts, drafted for the person who publishes"
owner: marketing
objective: "Next week's posts are drafted before the person who publishes needs them"
used_by: "the person who publishes"
enabled: true
trigger: "on demand until the company turns marketing on: the lead runs bin/run-job.sh social-week. A good timer is Fridays at 11:00, schedule: \"0 11 * * 5\""
schedule: ""
check: ""
class: routine
max_turns: 40
timeout: "30m"
report_to: "one work-list item for the week, owned by the person who publishes"
proof: "posts still to draft for next week, out of the number 00-company/operations.md sets (5 when it sets none)"
fail_when: "proof_after is above 0; or a post states a fact the repo does not give without a flag in its cover note"
---
**Stage contract.**

- **Schedule:** on demand (`schedule:` empty, so no timer). Fridays 11:00 is a good timer once the company turns marketing on.
- **Reads:** `00-company/brand-and-voice.md`, `00-company/operations.md`, last week's drafts.
- **Does:** drafts next week's posts, with two angles where the choice is the publisher's.
- **Writes:** one draft file per post in `~/.coworker/drafts/social/<Monday>/`, one work-list item, one result line.

Paths: `bin/...` are in the kit folder, the run's working folder; a path that starts with `kit/` or a numbered folder is from the company repo's top folder.

Social run: the person who publishes starts the week choosing, not writing.

## Steps

1. Read `01-agents/marketing/CONTEXT.md`, `00-company/brand-and-voice.md` and
   `00-company/operations.md`: the networks, the number of posts a week, who publishes.
2. List next Monday's folder `~/.coworker/drafts/social/<Monday>/`. Posts still missing are
   `proof_before`.
3. Read last week's drafts, so no post repeats an angle.
4. For each missing post, write one file `post-<n>.md`: a cover note of three lines or fewer for
   the publisher (what it is, what is flagged), then the post, in the audience's language.
5. Check every stat, award, price, health claim and superlative against `00-company/`. Flag in the
   cover note each one the repo does not give.
6. Make one work-list item, `Posts for the week of <Monday>`, owned by the publisher, with the
   folder's path and a **Done when** line: "the publisher picked and scheduled the posts".
7. Count the missing posts again as `proof_after`, then write the result line:
   `<UTC time> social-week proof_before=<n> proof_after=<n> pass|fail <why>`.
