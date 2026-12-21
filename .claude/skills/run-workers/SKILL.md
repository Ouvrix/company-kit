---
name: run-workers
description: Start a headless Claude worker in its own git worktree on a named seat, watch its log, read its result, stop it, and keep the number running at once under a cap. Works on macOS and Linux (WSL). Use when the lead has a task that should run beside it, such as one issue, one review or one batch, or when the lead asks what its workers are doing.
---

# Run workers

You, the lead, hand a task to a worker and keep your own hands free. A worker is one detached
`claude -p` with a brief you wrote, working in its **own worktree** on its **own branch**
(`worker/<name>`), so two workers never edit the same files and every change is versioned.
`run-workers.sh` beside this file does it, over the kit's `bin/workers.sh`. Run it from inside the company's repo
(`~/GitHub/<repo>`).

## A seat

A seat is one Claude sign-in the client owns and granted. `kit.conf` names two: the primary
(`CLAUDE_CONFIG_DIR`) and the backup (`CLAUDE_CONFIG_DIR_BACKUP`). `--seat backup` runs the worker on
the backup, so it spends that seat's usage and no other; with no `--seat` it uses the primary. A
person signs a seat in once (`CLAUDE_CONFIG_DIR=<folder> claude`, then `/login`). The script never
reads or prints a seat's files.

## The steps

1. Write the brief to a file: the task, the files it may change, and the **Done when** line. A worker
   has no memory of this chat, so the brief must stand alone.
2. Start it: `bash .claude/skills/run-workers/run-workers.sh start <name> <brief-file> [routine|heavy] [--seat primary|backup]`.
   `<name>` is letters, digits, `.`, `_`, `-`. A start past the cap is refused: wait or stop one.
3. Watch: `... list` (the running workers, with the log path) and `... show <name>`.
4. Read the answer: `... show <name>` says `running` or `finished`, then the end of the log, which
   holds the worker's answer.
5. Review what it changed in its worktree (`git -C <worktree> log`, `git -C <worktree> diff main`)
   before anything merges; use `requesting-code-review`. A worker's work is a branch, never a merge.
6. Stop a runaway: `... stop <name>`. Clean up when done: `... remove <name>` (deletes the worktree,
   keeps the branch). It refuses a worktree with uncommitted work; `remove <name> --force` throws
   that work away.

## The cap

`MAX_WORKERS` in `kit.conf` is how many may run at once; `workers.sh` refuses a start past it. A
worker also stops after `WORKER_TIMEOUT`. Set `MAX_WORKERS` lower when the seat's usage is tight.

## Where things are

The worktree is `<repo>-worker-<name>/` beside the company's folder, on branch `worker/<name>`. Its
PID file and log are in `~/.coworker/workers/` (`workers.sh` is the kit's). Tokens (`GH_TOKEN`,
`GITHUB_TOKEN`, `OP_SERVICE_ACCOUNT_TOKEN`) are not passed to a worker: give a worker only what its
brief needs, and never put a secret in a brief.
