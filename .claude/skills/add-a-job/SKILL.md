---
name: add-a-job
description: Add, change or remove a scheduled job in this company folder, so the job runner and the machine's timers pick it up.
---

# Add a job

A job is one file, `01-agents/<role>/jobs/<key>/CONTEXT.md`. The kit's job runner and timers find
it there by its key, so it needs no link or copy anywhere. Do the work on a branch in a git
worktree under `~/.coworker/work/`, because the shared clone is what the jobs run from.

1. Pick the role the job belongs to. If `01-agents/<role>/` does not exist, write its `CONTEXT.md`
   first (what the role is for, reads, does, writes, its jobs).
2. Write `01-agents/<role>/jobs/<key>/CONTEXT.md`. `<key>` is lower-case letters, digits and hyphens,
   and no other role has a job of that name. Start with the front matter in `kit/JOBS.md` on
   line 1, then a **Stage contract** block (Schedule, Reads, Does, Writes), then numbered steps
   that end with the result line.
   If the job follows a staff member's wish, update `00-company/specs/<person>.md` first, then set
   `spec: 00-company/specs/<person>.md#<section>` in the job's front matter. Never copy a spec into the job.
3. Test it without a model: `kit/bin/run-job.sh <key> --dry` prints the prompt and settings.
   Then run it once for real by hand and read its result line in `~/.coworker/jobs/results.log`.
4. Open a pull request with the job and the role's `CONTEXT.md` line for it.
5. After the merge, a job with a `schedule:` needs its timer: `kit/bin/install-timers.sh --apply`.

To remove a job, delete its folder in a pull request, then run
`kit/bin/install-timers.sh --apply`, which removes timers whose job is gone.
