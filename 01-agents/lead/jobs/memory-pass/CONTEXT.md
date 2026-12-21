---
key: memory-pass
name: "Memory pass: people and preferences go to Honcho, exact company facts go to 04-memory/ by a nightly pull request"
owner: lead
objective: "What the company's people prefer and the exact company facts are written down where the coworkers read them"
used_by: "the lead"
enabled: true
trigger: "nightly once it passes its proof test (S5.2): script check first, model only when an inbox holds unfolded notes. Until then no schedule, so no timer, and the lead runs it by hand"
check: "bin/memory-check.sh"
class: routine
max_turns: 40
timeout: "30m"
report_to: the pull request, reviewed by the reviewer role or a person
proof: "unfolded inbox notes: the `notes:` line of bin/memory-check.sh"
fail_when: "proof_after is not 0, or a note went to neither Honcho nor a topic file, or no pull request was opened"
---
**Stage contract.**

- **Schedule:** none yet. The README of `04-memory/` says the nightly pass is installed only after its proof test: one night's pull request accepted by a reviewer. Then add `schedule: "0 2 * * *"` and run `kit/bin/install-timers.sh --apply`.
- **Reads:** the `bin/memory-check.sh` output, `04-memory/_inbox/*.md`, the topic files in `04-memory/`.
- **Does:** sorts each note: a person or a preference goes to Honcho; an exact company fact goes into a topic file with its source and dates.
- **Writes:** topic files in `04-memory/`, archived notes in `04-memory/_inbox/archive/`, one pull request, one result line.

Paths: `bin/...` is in the kit folder, the run's working folder; a path that starts with a numbered folder is from the company repo's top folder.

## Where a note goes

| The note is | It goes to | Why |
|---|---|---|
| About a person: who they are, how they like to work, what they prefer | Honcho, through the company's Honcho plugin | Honcho holds people and what each agent learns over time |
| An exact company fact: a price, a date, a name, a decision, a supplier | `04-memory/<topic>.md`, by pull request | The repo holds facts a reviewer can read and undo |
| A rule | A pull request to the role or job file, never memory | A merged pull request adds a rule |
| A secret, a password, a customer list | Neither. Write the owner a one-line pointer to the company's 1Password | Git history is permanent |

## Steps

1. Start from the `check:` output, which the runner ran first with no model: one line per inbox
   file, then `notes: <n>`. Note the count as `proof_before`. Do every step, whatever number started the run.
2. Work on a branch `memory-<UTC date>` in a git worktree under `~/.coworker/work/`.
3. Read each file in `04-memory/_inbox/`, only the lines that start with a date, oldest first.
4. Sort each note by the table above. When two notes disagree, keep the newer and mark the older
   `superseded <date>`. Never delete a fact.
5. Send each person note or preference to Honcho. If Honcho does not answer, leave the note in
   the inbox, say so in the pull request, and go on.
6. Write each exact fact into the topic file for its subject, as
   `- <fact> (source: <where>, <date>; review: <date>)`. The review date is 6 months on for a
   price or a person's role, 12 months for the rest. A note with no source goes back to the
   agent's inbox with `needs source` and is not folded.
7. Move each folded line from the agent's inbox file to `04-memory/_inbox/archive/<agent>.md`,
   with the date folded. The archive keeps it, because notes are never deleted.
8. Open one pull request titled `Memory: <n> notes folded, <UTC date>`, in the Refs/Why/What changed/What I tested
   shape. List what went to Honcho (counts only, no personal detail in the PR), each topic file
   changed, and each note left behind with its reason. Label it `ready`.
9. Run `bin/memory-check.sh` again and note its count as `proof_after`. It is 0 when every note
   was folded or is waiting with a `needs source` or Honcho-down reason in the pull request; if a
   note waits, the result line is `pass` only when the pull request says why.
10. Write the result line to `<run-state>/logs/memory-pass.result`:
    `<UTC> memory-pass proof_before=<n> proof_after=<n> pass|fail <topic files changed, pull request link>`.

Limits: the two in `kit/JOBS.md`. The run never merges its own pull request: a reviewer or a
person accepts it.
