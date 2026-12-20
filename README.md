# Ouvrix company kit

The one-folder template every Ouvrix company starts from. A company's whole AI setup is one git
repo: the folder is the agent. This repo is the starting copy: the layout, the roles and their
jobs, the skills, and the `kit/` that runs them on the company's own machine.

**This README is for the lead agent** (Claude Code, signed in to the company's Claude account) that
sets a company up with it. A person's part is the sign-ins the steps below name, each done once.

## What you get

| Path | What it holds |
|---|---|
| `AGENTS.md`, `CLAUDE.md` | Routing under 60 lines; `CLAUDE.md` is one line, `@AGENTS.md` |
| `00-company/` | Brand, people (`people/<first-name>/`), the company's own rules, `add-your-computer.md` |
| `01-agents/<role>/` | `lead`, `support`, `sales`, `marketing`, `reviewer`, `medic`, `google-admin`: each a `CONTEXT.md` and a `jobs/<job>/CONTEXT.md` per job |
| `02-plans/` | Four flow folders: `01-planning/`, `02-ready/`, `03-implementing/`, `04-finished/`; one folder per plan (`PLAN.md` and `evidence/`) |
| `03-work/`, `04-memory/`, `05-knowledge/` | Tasks, memory, reference |
| `.claude/skills/` | The company's skills, one folder each (`google-connect`, `tailnet-setup`, `add-a-job`) |
| `kit/` | The keeper, job runner, timers, doctor and tests that run the agents. It finds each job at `01-agents/<role>/jobs/<job>/CONTEXT.md` |

The empty folders (`00-company/people/` and the four plan folders) carry a `.gitkeep`; setup fills
them. Every file is real: the repo holds no symbolic links, so it checks out the same on macOS,
Linux, WSL and Windows.

## Set a company up

You need `git`, `bash`, `claude` and `gh`, with `gh` signed in to the company's GitHub account
(a person does that once).

1. **Make the company's repo from this one.** Copy, don't fork: the company owns its folder.
   ```
   git clone --depth 1 https://github.com/Ouvrix/company-kit ~/GitHub/<company>-agents
   cd ~/GitHub/<company>-agents && rm -rf .git
   ```
2. **Fill in the names.** Run `bash tests/setup.test.sh` first if you want proof the copy is sound.
   ```
   bash setup.sh "<Company>" "<Lead name>"
   ```
   It fills the two names into the Markdown files, stops if a symbolic link is present, and removes
   `setup.sh`, `tests/` and this README.
3. **Commit it to the company's own private repo.**
   ```
   git init -b main && git add -A && git commit -m "Company folder from the Ouvrix company kit"
   gh repo create <org>/<company>-agents --private --source . --push
   ```
4. **Install the kit** on the company's always-on machine: open `kit/INSTALL.md` and follow it
   step by step. Each step has a check; go on only when it passes. Then run `bash kit/doctor.sh`.
5. **Do every other setup yourself.** Each setup is a skill in `.claude/skills/`: a person gives
   you access once (one sign-in or one consent click) and you do the rest over the vendor's API.
   Google: `google-connect`. A private network and more computers: `tailnet-setup` and
   `00-company/add-your-computer.md`. A new job: `add-a-job`.
6. **Fill the company's own facts** into `00-company/` and `kit/goals.md` with the owners. Turn a
   role off by deleting its folder in the first pull request.

From then on every change to a definition (a role, a job, a skill, a plan) lands by pull request.

## Test it

```
bash kit/test/run-all.sh      # the kit's tests: bash, jq and git; no network and no Claude calls
bash tests/setup.test.sh      # this repo's shape and setup.sh, run on temporary copies
```

## Support

Ouvrix builds and supports the kit; each copy belongs to the company that makes it. Secrets never
go in this repo: keep them in the company's password manager.
