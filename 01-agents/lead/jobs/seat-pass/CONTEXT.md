---
key: seat-pass
name: "Seat pass: every Claude process and job is accounted for, strays are stopped, jobs sit on the seat with the most room"
owner: lead
objective: "Every Claude process and job is accounted for, and no stray session spends a seat"
used_by: "the lead"
enabled: true
trigger: "schedule: every day 07:00; the check stops idle strays with no model, then the model runs the rest"
schedule: "0 7 * * *"
check: "bin/seats.sh check"
class: routine
max_turns: 30
timeout: "20m"
report_to: a line in for-director.md and a dated comment on the item for any problem found
proof: "unowned Claude processes: the number of `owner=none` lines in `bin/seats.sh list`"
fail_when: "proof_after is not 0, or a stopped or moved thing is not in the report"
---
**Stage contract.**

- **Schedule:** Every day at 07:00 in `TIMEZONE` (`schedule:` above).
- **Reads:** the `bin/seats.sh check` output, each seat's usage screen.
- **Does:** lists every Claude process and scheduled job with its seat, stops idle strays, moves jobs to the seat with the most room.
- **Writes:** `<run-state>/seats/room-*`, `<run-state>/jobs/seat-*`, `<run-state>/logs/seats.log`, one result line.

Managing jobs and accounts is part of the lead's duty (Ouvrix, 2026-12-20). Paths: `bin/...` is in the kit folder, the run's working folder.

## Steps

1. Start from the output of the `check:` script, which ran first with no model and already stopped
   every Claude process idle over 24 hours that no job, worker or keeper owns. Count the
   `owner=none` lines still listed as `proof_before`.
2. Read each process line: its seat, age, idle time and owner. A `none` line left is a session
   under 24 hours idle: leave it, and name it in the report.
3. Read each `timers outside the kit` line. A timer that starts Claude and is not one of this
   company's jobs goes in the report with its file: the owners decide on it.
4. Read the room left on each seat from its usage screen (open Claude with that seat's
   `CLAUDE_CONFIG_DIR` and read `/usage`). If you can't read one, say so and skip steps 5 and 6.
5. Record it: `bin/seats.sh room primary <percent>` and, with a second seat, `bin/seats.sh room backup <percent>`.
6. Run `bin/seats.sh balance`. It moves the scheduled jobs to the seat with the most room, when it
   leads by 20 points, and the other seat stays as the backup. With one seat in `kit.conf` it moves
   nothing: if that seat is nearly full, put the Director's ask for a second seat on the work list.
7. Run `bin/seats.sh list` again. Note the `owner=none` count as `proof_after`.
8. Report, dated, in `<run-state>/for-director.md`: what you stopped (the check printed it), what
   you moved, each seat's room, and anything left for the owners.
9. Write the result line to `<run-state>/logs/seat-pass.result`:
   `<UTC> seat-pass proof_before=<n> proof_after=<n> pass|fail <stopped, moved>`.

Limits: the two in `kit/JOBS.md`. Stop only what `bin/seats.sh` stops: never `kill` a process by hand
that a job or the keeper owns.
