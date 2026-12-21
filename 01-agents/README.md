# Roles and jobs

One folder per role. A company has a role when it turns that role on; the lead is always on.

| File | What it is |
|---|---|
| `<role>/CONTEXT.md` | What the role is for, what it reads, does and writes, and its jobs. Short: the job files hold the steps |
| `<role>/jobs/<job>/CONTEXT.md` | One job: front matter (`key`, `schedule`, `check`, `tools`, `proof`, `fail_when`; the format is in `kit/JOBS.md`), then the **Stage contract** (Schedule, Reads, Does, Writes), then the steps |

A job's `CONTEXT.md` here is its one file: the kit's job runner and timers read it in place, by the
job's key, so a key is unique across roles. Add or change a job with the `add-a-job` skill.
