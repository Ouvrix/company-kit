# Plans

A plan moves through four folders, in order, as its work moves (Doug Bishop, 2026-12-19):

| Folder | A plan is here while |
|---|---|
| `01-planning/` | it is being written and reviewed |
| `02-ready/` | it is approved and waits for someone to start it |
| `03-implementing/` | the work is under way |
| `04-finished/` | its `Verification` passed, with the evidence beside it |

Each plan is one folder, named for the feature: `02-plans/<stage>/<feature>/`, holding

- `PLAN.md`: its first line names the work-list item or issue it serves; then what changes and in
  what order; it ends with a `Verification` section, the live check that proves it works, run by
  someone other than its builder.
- `evidence/`: the outputs, screenshots and logs that show each check passed.

Move a plan to the next stage with `git mv` in a pull request, so its history follows it.
