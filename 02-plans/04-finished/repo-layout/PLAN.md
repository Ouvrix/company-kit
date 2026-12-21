Serves: the work-list item "Number every top-level folder".

# Repo layout: every folder numbered, history in one archive

A finished plan, kept as an example of the shape a plan takes. It comes from Ouvrix's own repo, the
supplier of this kit, so its folder names are Ouvrix's, not yours. It moved about 690 tracked files in
one pull request so that every top-level folder carries a two-digit number. Only `.claude/` and
`.github/` stay unnumbered, because Claude and GitHub fix their names.

## The rule

Every top-level folder carries a two-digit number. Live docs go to the stage folder they serve.
History goes to one read-only `99-archive/`. A CI check refuses any new top-level folder without a
number, so the layout cannot drift back.

## The target tree

```text
repo/
├── .claude/  .github/    names fixed by Claude and GitHub: no change
├── CLAUDE.md, README.md
├── 00-overview/ … 11-…   the lifecycle folders keep their numbers
├── 12-plans/             plans, one folder per stage
├── 13-…  14-…  15-…      code, one numbered folder each
└── 99-archive/           read-only history
```

Folders 00–11 keep their numbers. Renumbering them would rewrite hundreds of links for no reader
gain, and 99 sorts the archive last.

## How it shipped

Five commits on one branch, so a reviewer can read each on its own:

1. Moves only, with `git mv`. Every file shows as a rename at 100% similarity, so history follows.
2. Path rewrites, by script: relative links, backticked paths, and the code and config paths.
   The script changes a string only when it resolves to a real file.
3. The indexes: root `CLAUDE.md` and `README.md`, the documentation status table, the archive's
   README, and a decision record for the layout.
4. The new content for the design folder.
5. CI and the rollout kit: a docs link check, a layout check that refuses a new unnumbered
   top-level folder, and a check script each machine runs.

## Getting it to every machine

On each machine, the check script walks five steps:

1. Close sessions open inside the clone, because Windows keeps an open folder locked.
2. Pull with `--ff-only`. A clone with local edits or on another branch won't fast-forward, and
   the check names it.
3. Clear leftovers. Git moves tracked files only, so ignored files (`node_modules`, local env
   files) keep the old folder alive.
4. Re-point anything that names an old path: scheduled jobs, services, and the folders saved in
   Claude projects.
5. Run the check. It passes when the clone holds the merge commit, no unnumbered top-level folder
   is left, and nothing from step 4 names an old path.

The plan is finished only when every machine passes.

## Verification

- The link check reports no more broken links than before, and none to a removed folder.
- `git diff -M --stat` on commit 1 shows only renames, and `git log --follow` on a moved file
  shows its history from before the move.
- `git ls-tree -d HEAD` lists only numbered folders, plus `.claude` and `.github`.
- `git grep` for the old folder names finds them only in the archive and in dated notes.
- Every test suite and both CI workflows pass.
- Every machine passes the layout check.
