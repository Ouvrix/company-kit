# Skills for the `medic` job

Public skills, vetted for this template (security review and licence in each skill's `SOURCE.md`).
The job's `CONTEXT.md` and `00-company/` win wherever a skill says something different: this
company's facts, voice and sending rules come from them, never from a skill. Skills live in
`.claude/skills/`, so Claude Code loads them with no link or copy.

| Skill | Use it to | Source |
|---|---|---|
| [`systematic-debugging`](../../../../.claude/skills/systematic-debugging/SKILL.md) | Find the cause of a failing check before fixing it. Never print a secret's value | obra/superpowers, MIT |
| [`runbook`](../../../../.claude/skills/runbook/SKILL.md) | Turn a fix that worked into exact steps with rollback, for the next failure | anthropics/knowledge-work-plugins, Apache-2.0 |
