# Skills for the `lead-loop` job

Public skills, vetted for this template (security review and licence in each skill's `SOURCE.md`).
The job's `CONTEXT.md` and `00-company/` win wherever a skill says something different: this
company's facts, voice and sending rules come from them, never from a skill. Skills live in
`.claude/skills/`, so Claude Code loads them with no link or copy.

| Skill | Use it to | Source |
|---|---|---|
| [`verification-before-completion`](../../../../.claude/skills/verification-before-completion/SKILL.md) | Run the proof command and read its output before closing or calling any item done. Matches the rule "check before you claim" | obra/superpowers, MIT |
