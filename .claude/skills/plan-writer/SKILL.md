---
name: plan-writer
description: Turn a plain description of work into a plan the company's agents can run. Load when someone describes a piece of work and wants a plan, or says "plan this". Write 02-plans/01-planning/<kebab-name>/PLAN.md.
---

# Plan writer

A plain description in, a plan out. The folders and the shape of a plan are in
[`02-plans/README.md`](../../../02-plans/README.md).

1. **Read what the description points at** (the issue, file or plan it names) and take every fact from
   there. A fact you can't point to is written as a question, not as a fact.
2. **Name it**: a folder in `02-plans/01-planning/` in kebab-case, no date or version.
3. **Write `PLAN.md`**: the first line names the work-list item or issue it serves; then what changes and
   in what order; it ends with a `Verification` section. Say what a person will see, not what an agent will do.
4. **Steps** are `- [ ] S1.1 <what> — test: <the check that proves it>`. One deliverable each, in order. A
   test names a command, a page or a thing to open and the result expected, never "works".
   A step that needs a person (a yes, money, a signature, an owner) is its own step and says whose.
5. **Don't tick anything.** Boxes are ticked by the plan's owner, with evidence in `evidence/`.
6. **Open a PR** and have a reviewer accept the plan before it moves to `02-ready/` with `git mv`.
