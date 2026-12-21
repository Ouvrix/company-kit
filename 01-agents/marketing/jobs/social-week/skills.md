# Skills for the `social-week` job

Public skills, vetted for this template (security review and licence in each skill's `SOURCE.md`).
The job's `CONTEXT.md` and `00-company/` win wherever a skill says something different: this
company's facts, voice and sending rules come from them, never from a skill. Skills live in
`.claude/skills/`, so Claude Code loads them with no link or copy.

| Skill | Use it to | Source |
|---|---|---|
| [`draft-content`](../../../../.claude/skills/draft-content/SKILL.md) | Draft each post with channel formatting and headline options | anthropics/knowledge-work-plugins, Apache-2.0 |
| [`content-creation`](../../../../.claude/skills/content-creation/SKILL.md) | Channel-specific craft that `draft-content` loads | anthropics/knowledge-work-plugins, Apache-2.0 |
| [`copywriting`](../../../../.claude/skills/copywriting/SKILL.md) | Write copy that makes only claims the repo supports. Its context file is `00-company/brand-and-voice.md` | coreyhaines31/marketingskills, MIT |
| [`copy-editing`](../../../../.claude/skills/copy-editing/SKILL.md) | Tighten a draft and strip the marks of machine writing before the publisher sees it | coreyhaines31/marketingskills, MIT |
| [`brand-review`](../../../../.claude/skills/brand-review/SKILL.md) | Check each draft against `00-company/brand-and-voice.md` before it goes to the publisher | anthropics/knowledge-work-plugins, Apache-2.0 |
