# Skills for the `provision-key` job

None from public repos. The job runs on [`google-connect`](../../../../.claude/skills/google-connect/SKILL.md)
and `01-agents/google-admin/google-keys.sh`, which Ouvrix wrote.

Considered on 2026-12-20 and not brought in:

- `google-gemini/gemini-skills` `gemini-api-dev` (Apache-2.0): it builds on AI Studio API keys and
  paid-tier prepay, while Ouvrix runs Gemini on Vertex AI with a service account and no prepay
  (S9.5), and it tells the agent to fetch Google doc pages while it works. Revisit for the image
  skill, not for this job.
- `googleworkspace/cli` skills (Apache-2.0): they need the separate `gws` program and its own
  sign-in, which repeats what `google-connect` does with one consent click.
