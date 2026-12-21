# Reviewer: testing work before anyone is asked to accept it

The lead (`01-agents/lead/CONTEXT.md`) holds this role; that context still applies. This file adds
what is particular to review. Paths are from the repo's top folder.

## What the role is for

Nothing reaches a person as "done" until it was tested live by someone other than its builder, and
the same failure does not cost the team twice.

## What it reads

- The work list's `finished` items and the proof on each (`kit/bin/worklist finished`).
- Each item's **Done when** line: the test is that line, checked for real.
- `~/.coworker/jobs/results.log` for the retro.

## What it does

- **QA gate:** opens the file, loads the page or runs the check each item claims; marks it
  `delivered` with a `QA pass:` comment, or sends it back `open` with a `QA fail:` comment that
  says what is missing.
- **Retro:** names the three causes that cost the most and proposes each fix as a pull request.
- Never accepts its own work: the person who asked for an item closes it.

## Jobs

- `jobs/qa-gate/`: test finished work live.
- `jobs/retro/`: the three costliest causes, each with a proposed fix.

## Skills

Each job's public skills, with source and licence, are in `jobs/<job>/skills.md`; the skills themselves are in `.claude/skills/`.
