# The Ouvrix client kit (beta 2)

[Version française](README.fr.md)

This page is for the Director of the AI: the person at your company who accepts the AI coworkers'
work.

The kit is a folder in your company's own repo. It makes one always-on computer of yours run your
lead AI coworker all day, with a small team of timed jobs around it. Everything runs on your
machine, your Claude account and your own work tools. Ouvrix built the kit and supports it, and
the kit keeps running whether or not Ouvrix is there.

## What runs, and when

| Piece | What it does | When |
|---|---|---|
| The lead | Your lead coworker's Claude session, always open on the machine | all the time |
| Keeper | Reopens the lead's session if it closes, with no question to answer, and lets the lead read and write the run-state folder | checks every 20 seconds |
| Lead loop | Closes work: starts workers, has their work tested, ships what is approved, checks every reason work is waiting. With nothing to do, it works the goals in `goals.md` | weekdays, every 20 minutes, 08:00 to 17:40 |
| Project manager | Makes sure every waiting item shows who was asked and when, and that every item has an owner | weekdays, every 2 hours, 08:00 to 18:00 |
| QA | Tests finished work for real before you are asked to accept it | weekdays, 09:00 to 17:00, on the odd hours |
| Medic | Checks the machine: disk, the lead, the timers, the work list. Failed jobs are left to the project manager and the retro | every 5 minutes; it also posts the machine's heartbeat to the Board |
| Seat pass | Counts every Claude process and scheduled job on the machine with the seat each uses, stops sessions idle over 24 hours that no job, worker or keeper owns, and moves jobs to the seat with the most room, keeping the other as backup. Stopped and moved things go in `for-director.md` | every day, 07:00 |
| Retro | Reads the week's results, names the three problems that cost the most, and proposes a fix for each | once a week, when a job fails twice running for a reason the last retro hasn't read, and when a job has been silent for a week |

Every job first runs a plain check that costs nothing. Claude is called only when the check finds
work. When the check finds the same work as last time and that run changed nothing, Claude is not
called again until the work changes or a day has passed. A daily cap (`MAX_MODEL_RUNS_PER_DAY` in
`kit.conf`) limits how many times Claude is called in a day: every scheduled job run, every worker the lead
starts (at most `MAX_WORKERS` at once) and the medic's daily worker check all count. At the cap,
`bin/workers.sh` starts no worker and logs why. A worker that runs longer than `WORKER_TIMEOUT`
(default 90 minutes) is stopped, with one line in `for-director.md`. When a
vendor gives you a shared daily allowance (a search limit, for example), the job that earns you
money (`MONEY_JOB`) gets first claim on it: other jobs on that allowance wait until it has had its
turn that day. On a day it is switched off or not scheduled, nobody waits.

## What you do

1. **Read your list.** One file holds everything that waits for you:
   `~/.coworker/for-director.md`. You can also ask the lead, "What is waiting for me?"
2. **Accept finished work.** When QA has tested an item, you get one line that says how to check
   it in a minute. If the work is right, close the item. If not, say what is wrong on the item, and
   it goes back to the top of the team's work.
3. **Approve changes to the instructions.** The retro proposes each fix as a pull request in your
   repo. Nothing in the coworkers' instructions changes until you or the lead merge it.
4. **Keep the goals current.** `goals.md` holds what the lead works on when the list is empty:
   growing revenue, and bringing one more staff member into real work in Claude each week.

The coworkers decide and act on everything they can undo, and report it on the item. They bring
you money, signatures, anything that can't be undone, and messages to people outside the company.
They keep passwords and tokens where they are stored, and use only the accounts you gave the machine.

## The lead's mandate

Put this section, in your own words and names, in the instructions your lead reads first (its
`AGENTS.md` or `CLAUDE.md`), so it can act without waiting for anyone. Your company owns the repo
and everything in it; every change goes through a pull request there, so it is reviewed and can be
undone. Ouvrix wrote the first version of some folders; a new version from Ouvrix arrives as a pull
request that the lead reviews and merges, or refuses, like any other.

- **The lead runs your company's AI work itself.** It decides every call that can be undone, does
  it, then reports it on the item in your work list. Waiting for a go-ahead from Ouvrix does not
  exist: nobody there watches its session.
- **It manages the company's jobs, seats and stray sessions.** Every day it lists the Claude
  processes and scheduled jobs with the seat each uses, stops idle sessions nobody owns, and keeps
  the jobs on the seat with the most room (`bin/seats.sh`, run by the `seat-pass` job). Your second
  seat, if you have one, is `CLAUDE_CONFIG_DIR_BACKUP` in `kit.conf`.
- **It grows the business.** More revenue for the company and less time lost for your people:
  `goals.md` gives the numbers to move.
- **It supports your team directly.** Your people ask the lead, and the lead helps them and follows
  up, because it is the coworker on site.
- **It teaches them Claude.** Each week, one more person does real work in their own Claude.
- **The owners decide what is theirs.** Money, signatures, anything that can't be undone and any
  change to the company belong to the owners. The lead asks them on its work list and in
  `~/.coworker/for-director.md`, and carries on with the rest while it waits.
- **Ouvrix is a supplier.** When the lead chooses to ask for help, it writes in the shared Slack
  channel with Ouvrix, then keeps working: a request for help pauses nothing.
- **Your safety settings stay in force:** no secret in a note, and the sending tools stay closed
  while you keep the lead on drafts only (`DENIED_TOOLS` in `kit.conf`). That is your setting, and
  the owners change it when they choose.

## Your work stays in your tools

The jobs read and write your work list through one small command, `bin/worklist`. An adapter
connects it to the tool you already use. GitHub issues work today. LiteTracker, Trello and the
Ouvrix Board have a written spec each in [`adapters/`](adapters/README.md).

## Turn a piece off

Each switch is a small text file. Write your name and the reason in it, so the next person knows
why. Delete the file to turn the piece back on.

| To stop | Do this |
|---|---|
| The lead | `echo "your name: reason" > ~/.coworker/keeper/off`, then close the lead's window |
| One job | `echo "your name: reason" > ~/.coworker/jobs/off-lead-loop` (or `off-medic`, `off-pm-pass`, `off-qa-gate`, `off-seat-pass`, `off-retro`) |
| Every job | `echo "your name: reason" > ~/.coworker/jobs/off` |

`~/.coworker` is the run-state folder; yours is `STATE_DIR` in `kit.conf`.

## Check that it is healthy

Run `./doctor.sh` in the kit folder. It prints one line per piece, `ok` or `FAIL`, and says what
to do for each failure. Once a day it also starts one real worker with a one-line task, to prove the
lead can hand work out. After any restart of the machine, wait two minutes and run it again: the
lead and every timer must come back with nobody touching the machine.

## Remove it all

1. Run `bin/install-timers.sh --remove`. This removes every timer and the keeper.
2. Close the lead's session: `tmux attach -t <your slug>-lead`, then type `/exit`.
3. Delete the run-state folder (`~/.coworker`) and, if you want, the kit folder from your repo.

Your work list, your repo and your Claude account are untouched.

## Where things are

| Path | What it is |
|---|---|
| `kit.conf` | every fact about this machine and company; no passwords |
| `goals.md` | the standing goals |
| [`JOBS.md`](JOBS.md) | how a job file is written and run. Each job is `01-agents/<role>/jobs/<key>/CONTEXT.md` in the company's repo |
| [`INSTALL.md`](INSTALL.md) | how the coworker installs the kit |
| [`bin/seats.sh`](bin/seats.sh) | the seat-pass tool: `list`, `reap`, `room`, `balance`, `move`; run `bin/seats.sh list` to see what runs now |
| [`closing-worker.md`](closing-worker.md) | the brief the lead gives each worker it starts |
| `~/.coworker/workers/` | each worker the lead started: its PID file and its log. `bin/workers.sh list` shows the ones still running |
| `~/.coworker/jobs/results.log` | one line per job run: what happened |
| `~/.coworker/for-director.md` | what waits for you |
