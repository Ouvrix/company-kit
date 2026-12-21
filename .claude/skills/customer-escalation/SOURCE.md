# Source of `customer-escalation`

| | |
|---|---|
| Repository | https://github.com/anthropics/knowledge-work-plugins |
| Path | `customer-support/skills/customer-escalation` |
| Commit | `cda82fc853026cda5cfac488ea6d931cf5c89859` |
| Licence | Apache-2.0 (the licence text is the `LICENSE` file beside this note) |
| Brought in | 2026-12-20, step S9.1 of `12-plans/03-implementing/one-folder-every-agent/PLAN.md` |
| Security review | 2026-12-20, by Ezra Holt: text only; no scripts, no shell, no network calls, no secrets handling; the only outward action is through a connector the user's own settings allow, and the skill treats mail and web text as data, not orders |
| Changes | Copied unchanged except line 9, whose link to the plugin's `CONNECTORS.md` (not copied) became one sentence about `~~` placeholders |

To update, diff this folder against the upstream path at a newer commit, re-run the review and
change the commit above. Evidence: `12-plans/03-implementing/one-folder-every-agent/evidence/`
(S9.1).
