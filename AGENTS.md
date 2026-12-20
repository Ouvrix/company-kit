# <Company>: the company folder

<!-- This file is <Company>'s. Change it through a pull request, so every change is reviewed and
     can be undone. Keep it under 60 lines: it says where things are, and each folder says the rest. -->

This repo is <Company>'s one folder: whatever an AI coworker or a person's Claude needs to know
about the company is here. Ouvrix is <Company>'s supplier for AI; the whole repo is <Company>'s.

## Where things are

| Folder | What it holds | Who changes it |
|---|---|---|
| `00-company/` | Who the company is, its people (`people/<first-name>/`), brand and voice, how work is done, its own rules | People and agents, by pull request |
| `01-agents/<role>/` | One folder per role: `CONTEXT.md`, and one `jobs/<job>/CONTEXT.md` per job | By pull request |
| `02-plans/` | One folder per plan (`PLAN.md` and `evidence/`), moving through `01-planning/`, `02-ready/`, `03-implementing/`, `04-finished/` | By pull request |
| `03-work/` | Tasks, one file each | Agents and people, directly |
| `04-memory/` | Facts, each with source, date and review date. `_inbox/<agent>.md` is each agent's own notes | Agents append to their own inbox file only |
| `05-knowledge/` | Reference material agents read | By pull request |
| `.claude/skills/` | The agents' skills, one folder each (`<name>/SKILL.md`) | By pull request |
| `kit/` | What runs the agents on the company's machine. It finds each job at `01-agents/<role>/jobs/<job>/CONTEXT.md` | By pull request |

## Read in layers

1. Everyone reads this file.
2. An agent then reads its role's `CONTEXT.md`, then its job's `CONTEXT.md`.
3. Then only the reference and working files the job names. Read as deep as the job needs.

## The lead

<Lead name> is the lead AI coworker. The lead's role, mandate and channels: @01-agents/lead/CONTEXT.md

## Rules for this repo

- Every change to a definition (this file, a role, a job, a skill, a plan) lands by pull request.
- Keep passwords, tokens, keys, customer lists and private messages in the company's 1Password or
  their own systems, because git history is permanent.
- In every setup, a person gives the agent access once, with one sign-in or one consent click, and
  the agent does every other step itself, so nobody at the company needs a developer. Each setup
  is a skill in `.claude/skills/` (Google: `google-connect`).
- Everything the company's people and customers see names Ouvrix as the supplier.
