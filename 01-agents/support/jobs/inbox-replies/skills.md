# Skills for the `inbox-replies` job

Public skills, vetted for this template (security review and licence in each skill's `SOURCE.md`).
The job's `CONTEXT.md` and `00-company/` win wherever a skill says something different: this
company's facts, voice and sending rules come from them, never from a skill. Skills live in
`.claude/skills/`, so Claude Code loads them with no link or copy.

| Skill | Use it to | Source |
|---|---|---|
| [`draft-response`](../../../../.claude/skills/draft-response/SKILL.md) | Draft the reply, in the customer's language, tuned to the situation (question, delay, bad news, decline) | anthropics/knowledge-work-plugins, Apache-2.0 |
| [`ticket-triage`](../../../../.claude/skills/ticket-triage/SKILL.md) | Decide priority and who answers when a mail is not a plain question | anthropics/knowledge-work-plugins, Apache-2.0 |
| [`customer-escalation`](../../../../.claude/skills/customer-escalation/SKILL.md) | Package a mail that needs the owners: what happened, the impact, what is asked | anthropics/knowledge-work-plugins, Apache-2.0 |
