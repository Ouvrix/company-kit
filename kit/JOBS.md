# The kit's jobs

A job is one file, `01-agents/<role>/jobs/<key>/CONTEXT.md` in the company's repo: a numbered list
of steps that gets real work done on a timer. That file is the job's one home. The job runner,
[`bin/run-job.sh`](bin/run-job.sh), finds it from the repo's top folder by its key, so a key is
unique across roles. It starts the job with a fresh model run, and only after the job's plain check
script says there is work.

The six standard jobs ship in Ouvrix's company template:

| Job | Runs | Check that runs first, with no model | Proof number |
|---|---|---|---|
| `01-agents/medic/jobs/medic/` | every 5 minutes | `bin/heartbeat.sh` (the machine's heartbeat to the Board, with the sync service's last run where it runs), `bin/timers-sync.sh` (timers follow `main`), `bin/disk-trim.sh` (under 15 GB free, trims a running Colima disk), then `./doctor.sh --fails --record` (writes `<state>/doctor-last`, the result Ouvrix's kit watch reads) | checks failing on this machine |
| `01-agents/lead/jobs/pm-pass/` | weekdays, every 2 hours from 08:00 to 18:00 | `bin/pm-check.sh` | stuck items: blocked with no proof of an ask, or no owner |
| `01-agents/reviewer/jobs/qa-gate/` | weekdays, on the odd hours from 09:00 to 17:00 | `bin/worklist finished` | finished items not yet tested |
| `01-agents/lead/jobs/lead-loop/` | weekdays, every 20 minutes from 08:00 to 17:40 | `bin/lead-check.sh` | items closed this run, with the open count beside it |
| `01-agents/lead/jobs/seat-pass/` | every day, 07:00 | `bin/seats.sh check` (it stops idle sessions nobody owns, itself) | unowned Claude processes left |
| `01-agents/reviewer/jobs/retro/` | checked every hour; due weekly, when a job fails twice running, and when a scheduled job has written nothing for a week | `bin/retro-check.sh` | causes named with a fix in a pull request |

Times are in the `TIMEZONE` of `kit.conf`.

## The job file

A job file starts with front matter between two `---` lines on line 1, because the runner reads it
there. Then come the **Stage contract** (Schedule, Reads, Does, Writes) and the steps.

| Field | What it sets |
|---|---|
| `key` | the job's name: the same as its folder, `jobs/<key>/`; the timer and the off switch carry it |
| `name` | one line that says what the job is for |
| `owner` | the Board coworker the job belongs to, by its key: the same as the `coworker:` line of the role's `CONTEXT.md`. The Board refuses a key it doesn't know. In a company with no Board, the role name is enough |
| `role` | optional: the role the run works as, and signs as (`project manager`, `QA`). Without it, the run uses `owner` |
| `objective` | what the job is for, in one sentence a client reads. **Required**: a job with none is refused (see below) |
| `steps` | optional: what the coworker does, as a one-line JSON list, e.g. `["Read the inbox", "Draft a reply"]`. Without this line, the sync sends the numbered list under `## Steps`. The Board puts 1 to 30 steps, each up to 2,000 characters, in the job's instruction; a longer list or step is not stored, and the sync warns `bad_steps`. A job with no stored steps gets one from `objective` and `proof`. Removing the steps keeps those the Board already has |
| `used_by` | the people the job's work is for |
| `machine` | the machine that runs it: a `machines.key`, the same name and meaning as in Ouvrix's own job files (`00-overview/jobs/`). Set by S11.3 |
| `spec` | `path#section`: the staff member's spec the job follows. A section is a `#` heading or a line that starts with a bold label, `**The job:**`. `bin/job-lint.sh` refuses a job whose file or section is missing. Words after a space are a note. `none: <why>` or `none yet: <why>` when the job follows no spec |
| `enabled` | `true` or `false`; pausing a job is `enabled: false`, merged ([below](#pausing-a-job)). No line means on; any other value is refused |
| `trigger` | when it runs, in words |
| `machine` | the `MACHINE_KEY` of the one machine that runs it (`kit.conf.local`). Another machine installs no timer and `run-job.sh` refuses it. None means any machine |
| `schedule` | when it runs, as five cron fields: minute, hour, day, month, weekday. A job with none gets no timer |
| `check` | a command run from the kit folder before any model call. Exit 0 means nothing to do, and no model starts. Exit 2 means the check could not read what it counts (a sign-in, a connector): the run fails with the check's last line and no model starts. Any other exit starts the model with the check's output |
| `class` | `routine`, `heavy` or `lead`: which model from `kit.conf` runs it |
| `allowance` | a shared vendor allowance the job spends, by name (a daily search limit, a credit pool). When `MONEY_JOB` in `kit.conf` names a job that spends the same allowance, this job is held until the money job has had its turn that day (a model run, a check that found no work or could not run, or a skip as unchanged), so the job that earns money gets first claim. No hold on a day the money job is switched off or its `schedule:` has no run, or when it has no `schedule:` |
| `max_turns`, `timeout` | the run's limits. Without them: 80 turns, 45 minutes |
| `tools` | optional: this job's own allowed tools, separated by spaces, in place of `ALLOWED_TOOLS` in `kit.conf`. Name a connector as `mcp__<server>` |
| `report_to` | where the run reports |
| `proof` | the one number read live at the start and the end of every run. **Required**, like `objective` |
| `fail_when` | when the run is a fail |

### The refusal rule

A job file with no `objective` or no `proof` is refused: [`bin/run-job.sh`](bin/run-job.sh) logs
`refused:` and exits 1 before the check or any model starts, and the company repo's
`.github/workflows/job-check.yml` fails the pull request. Both run [`bin/job-lint.sh`](bin/job-lint.sh),
which also needs `enabled`, when set, to be `true` or `false`. Run it by hand: `bin/job-lint.sh`.

### Waiting on a person, and drafts-only runs

Two outcomes are not failures, so `bin/failed-jobs.sh` doesn't count them and no retro runs for them:

- **Waiting on a person.** When a job needs a setting only a person can give, its check prints
  `waiting on an answer: <what is missing>` as its last line and exits 2. The job is listed as
  `job <key> waiting on a person: ...` and `doctor.sh` shows it as a note, until its next real run.
  That holds when the run before the wait failed: the job is waiting, not failed.
- **Drafts only.** A run by hand that may not send or write puts `drafts-only` in its result line's reason.
  A person reads its drafts; the run counts as neither a pass nor a fail.

## How to write a step

1. Write each step as an action: read, run, post, fix. A model follows "do this" more reliably
   than "don't do that".
2. Give the reason in the same sentence when the step could be misread.
3. Do mechanical work in a script, and let the model do the judging. A count belongs in a check script.
4. Reach the work list only through [`bin/worklist`](bin/worklist), so the job works on any tool.
5. End with the proof read live again, then the result line:
   `<UTC time> <key> proof_before=<n> proof_after=<n> pass|fail <why>`.
   The run writes that line to `<run-state>/logs/<key>.result`. No line means fail.

## What the Board hears

On a machine with `BOARD_URL` and its own token set in `kit.conf`, each model run posts twice through
[`bin/heartbeat.sh`](bin/heartbeat.sh): when the model starts, and when the run ends, with `ok` or
`fail` and the run's result line. The job's page on the Board then shows the run, and the client reads
the words after `pass` or `fail` as its note, so write them for the client. The Board takes a run only
for a job it knows, under the file's `owner:`, whose `machine:` is this machine; a job with no
`machine:` is refused. A run that starts no model (a check that found nothing, a hold, a skip) and a
`--dry` send nothing.

The Board can't stop a kit job: its Pause is refused and says to set `enabled: false` in the file, unless the
company's repo is connected, and then Pause opens that pull request. Its Run now is refused too, because the
kit claims no request.

A post never changes a run. A refused or failed one is a `job-start` or `job-end` line in
`<run-state>/logs/heartbeat.log`, and a slow one is stopped after 30 seconds.

## What a run does alone, and what waits for a person

A run decides every call it can undo, acts, and reports what it did on the item. These go to the
lead, and from the lead to the Director of the AI: the client's money, a signature, a step that
can't be undone, and a message to a person outside the company. A run writes that message's exact
text on the item and gives the item to the lead, who sends it by the company's own channel.

The Director's list is one file, `<run-state>/for-director.md`. Jobs add a dated line there when a
person must act: an item to accept, a sign-in to renew, a pull request to approve.

## The two limits

1. **Secrets stay where they are stored.** Hand a token, password or key to the tool that needs it,
   and keep it out of every message, comment, file and command output, because a pasted secret
   can't be taken back.
2. **Act only with the accounts this machine was given.** A change to who can reach a system, a
   new account, or a wider permission goes to the Director, because access is the client's to give.

Everything else is the run's own call.

## Changing a job

Change a job file on a branch and land it through a pull request. The company's `add-a-job` skill
(`.claude/skills/add-a-job/`) gives the steps. A run reads its job file from
the main branch at the start of every run, so a merged change takes effect at the next run with
nothing to install. After adding or removing a job, or changing a `schedule:`, run
`bin/install-timers.sh --apply` so the machine's timers match the job files.

On a company whose Board row names its repo (`jobs_repo`), the Ouvrix Board's job tools and the Jobs
page do the same: each change opens a pull request on the job file, authored by whoever made it, and
the Board's row changes only after the merge. A pause is `enabled: false`, merged
(one-folder-every-agent S11.6). To stop a job on one machine now, before a merge, create
`<run-state>/jobs/off-<key>` (or `jobs/off` for every job). `bin/heartbeat.sh` sends those switches
to the Board on every heartbeat, and the Fleet page shows them, so a switch is never forgotten. A medic run
longer than 5 minutes keeps sending that heartbeat itself, because its timer waits for the run to end.

### Pausing a job

- **`enabled: false` in the job file, merged**, pauses it on every machine. `run-job.sh` reads the file from
  the main branch at the start of each run, so from the merge on no run starts, by timer or by hand, `--dry`
  included; the log says `skipped: paused`. `install-timers.sh` gives it no timer, and the next timer sync
  removes the one it had. `enabled: true`, merged, brings the job and its timer back.
- **An off switch on the machine wins** over `enabled: true`: the job stays off there until the file is deleted.
- **Stop the medic with its off switch**, not `enabled: false`: the medic's check runs the timer sync, so with
  its timer gone nothing brings it back until someone runs `bin/install-timers.sh --apply`.

Until 2026-12, a job lived at `kit/jobs/<key>.md`, often as a link. The runner still reads that
old place when `01-agents/` has no folder for the key; that fallback is marked for removal once every
company repo has moved (#508).
