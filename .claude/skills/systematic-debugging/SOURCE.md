# Source of `systematic-debugging`

| | |
|---|---|
| Repository | https://github.com/obra/superpowers |
| Path | `skills/systematic-debugging` |
| Commit | `522986dabe61efd8bee711a6ffe30df679cf6195` |
| Licence | MIT (the licence text is the `LICENSE` file beside this note) |
| Brought in | 2026-12-20, step S9.1 of `12-plans/03-implementing/one-folder-every-agent/PLAN.md` |
| Security review | 2026-12-20, by Ezra Holt: reviewed all text and the three non-copied files; the copied files are markdown only. The removed example handled a signing identity and called `security` and `codesign`, which a company folder has no use for |
| Changes | Not copied: `find-polluter.sh`, `condition-based-waiting.md` and `condition-based-waiting-example.ts` (test-runner code, not needed). Edited: removed the CI code-signing example (it read a signing identity from the environment and called `codesign`) and put a rule not to print secret values there; removed the `find-polluter.sh` section of `root-cause-tracing.md`; replaced two `superpowers:` skill references; one example system renamed |

To update, diff this folder against the upstream path at a newer commit, re-run the review and
change the commit above. Evidence: `12-plans/03-implementing/one-folder-every-agent/evidence/`
(S9.1).
