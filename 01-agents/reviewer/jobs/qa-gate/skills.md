# Skills for the `qa-gate` job

Public skills, vetted for this template (security review and licence in each skill's `SOURCE.md`).
The job's `CONTEXT.md` and `00-company/` win wherever a skill says something different: this
company's facts, voice and sending rules come from them, never from a skill. Skills live in
`.claude/skills/`, so Claude Code loads them with no link or copy.

| Skill | Use it to | Source |
|---|---|---|
| [`verification-before-completion`](../../../../.claude/skills/verification-before-completion/SKILL.md) | The gate's own rule: a QA pass needs a check run in this run, with its output | obra/superpowers, MIT |
