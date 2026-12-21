# Skills

One folder per skill, `<name>/SKILL.md`, with its own references beside it. This folder is the
skills' one home: Claude Code finds them here with no link or copy. A skill says how to do one kind
of work; the role and job files say when. Change a skill by pull request.

## Skills brought in from public repos

Each has a `SOURCE.md` (repository, commit, licence, security review, changes) and its `LICENSE`.
`01-agents/<role>/jobs/<job>/skills.md` says which job uses which. Brought in 2026-12-20 (S9.1).

| Skill | Source | Licence | Used by |
|---|---|---|---|
| `draft-outreach`, `handle-objection`, `lead-triage` | anthropics/knowledge-work-plugins `sales` | Apache-2.0 | sales |
| `draft-response`, `ticket-triage`, `customer-escalation` | anthropics/knowledge-work-plugins `customer-support` | Apache-2.0 | support |
| `draft-content`, `content-creation`, `brand-review` | anthropics/knowledge-work-plugins `marketing` | Apache-2.0 | marketing |
| `status-report`, `runbook` | anthropics/knowledge-work-plugins `operations` | Apache-2.0 | lead, medic |
| `internal-comms` | anthropics/skills | Apache-2.0 | lead |
| `verification-before-completion`, `requesting-code-review`, `systematic-debugging` | obra/superpowers | MIT | lead, reviewer, medic |
| `copywriting`, `copy-editing` | coreyhaines31/marketingskills | MIT | marketing |

A new public skill goes through the same steps: licence first, then a read of every file for
network calls, shell commands and secrets handling, then a `SOURCE.md`.
