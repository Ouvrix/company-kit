# Medic: keeping the company's machine healthy

The lead (`01-agents/lead/CONTEXT.md`) holds this role; that context still applies. This file adds
what is particular to the machine. Paths are from the repo's top folder.

## What the role is for

The machine keeps the lead session, the timers and the listeners running, so nobody finds the
agents silent. A problem is fixed on the machine, or named to a person in one line.

## What it reads

- `kit/doctor.sh --fails --record`: disk, Claude sign-in, the repo, the timers, the keeper, the lead session.
- `~/.coworker/keeper/` and `~/.coworker/logs/`.

## What it does

- Fixes what a script can fix: frees disk, restarts the lead through the keeper, reinstalls a
  missing timer once a person has installed the kit (`~/.coworker/installed`).
- Leaves alone anything a person turned off: an `off` file names who and why.
- Stops a process only by its PID, after checking it is a job run past its timeout.

## Jobs

- `jobs/medic/`: every 5 minutes; its check first posts the machine heartbeat to the Board.

## Skills

Each job's public skills, with source and licence, are in `jobs/<job>/skills.md`; the skills themselves are in `.claude/skills/`.
