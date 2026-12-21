---
key: inbox-replies
name: "Inbox replies: answer or draft a reply to each new customer mail"
owner: support
objective: "Every customer mail gets an answer or a draft reply within four days"
used_by: "the support team"
enabled: true
trigger: "on demand until the company turns support on: the lead runs bin/run-job.sh inbox-replies. To put it on a timer, set schedule: to five cron fields and run bin/install-timers.sh --apply"
schedule: ""
check: ""
tools: ""
class: routine
max_turns: 40
timeout: "30m"
report_to: "one work-list item per run, owned by the lead, naming each message by reference and language only"
proof: "customer messages waiting: new mail in the support inbox from the last 4 days with no reply, counted at the start and the end"
fail_when: "a message counted at the start got neither a reply nor a draft; or the mail connector was refused, in which case the reason starts `fail connector <name>:`"
---
**Stage contract.**

- **Schedule:** on demand (`schedule:` empty, so no timer). Add five cron fields when the company turns support on.
- **Reads:** the support inbox named in `00-company/operations.md`, `00-company/` for facts and voice.
- **Does:** answers each new customer mail the facts cover; drafts the rest for the person who answers customers.
- **Writes:** replies or drafts in the mailbox, one work-list item for the run, one result line.

Paths: `bin/...` are in the kit folder, the run's working folder; a path that starts with `kit/` or a numbered folder is from the company repo's top folder.

Inbox run: every customer who wrote gets an answer or a draft today. Before the first run, set this
file's `tools:` line to include the mail connector (for example `tools: "Bash Read Grep mcp__<mail server>"`),
because a run without it can't read the inbox.

## Steps

1. Read `01-agents/support/CONTEXT.md`, then `00-company/operations.md` for the support inbox and
   the person who answers customers.
2. List the inbox's mail from the last 4 days that has no reply and is not spam. Count it as
   `proof_before`.
3. For each message, oldest first: read it; find the answer in `00-company/` and `05-knowledge/`.
4. When the repo gives every fact the answer needs, reply in the customer's language, in the
   company's voice, from the address the mail came to.
5. Otherwise save a draft reply that marks each missing fact `[TO CONFIRM: ...]`, for the person who
   answers customers.
6. File spam and newsletters out of the inbox.
7. Make one work-list item, `Support run <date>`, owned by the lead: one line per message with its
   reference, its language and what you did (replied, drafted, filed). No customer name, address or
   words, because they stay in the mailbox.
8. Count again as `proof_after`, then write the result line:
   `<UTC time> inbox-replies proof_before=<n> proof_after=<n> pass|fail <why>`.
