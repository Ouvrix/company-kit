---
name: plan-status
description: Where are we on a plan? Load when anyone asks how far along a plan or project is, what is next on it, or whether a step is really done. Run plan-status.sh on the plan and answer from its output, not from tickets or memory.
---

# Plan status

"Where are we on `<plan>`?" is answered from the plan's boxes in `02-plans/`, by running, from the
company folder's top:

```bash
bash .claude/skills/plan-status/plan-status.sh <plan-name>
```

With no plan name it reports every plan in `02-plans/03-implementing/` and `02-plans/04-finished/`.

Answer with the ticked and accepted percentages, the next unticked step in the section asked about,
and any tick without evidence, in that order. A tick without evidence is not done: say so. Numbers
are true on the day you run it. The pull request that proves a step also ticks it: it adds
`evidence/<step>-<machine>-<UTC date>.md`, ticks the box, adds the step's row to the plan's
`## Accept or reject` table, and pastes the script's "Where we are line" into `## Where we are`. The
reviewer, never the builder, accepts the step by passing that pull request. A pull request that
doesn't prove the step leaves the box empty and says `Refs`, never `Closes`. A plan is `02-plans/<stage>/<name>/PLAN.md` plus `evidence/`
(see `02-plans/README.md`); steps are lines `- [ ] S1.1 text — test: how to check`.
