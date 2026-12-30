# Artifacts

Pages the company's people open inside Claude, each a Claude artifact that reads and changes the
company's own data through the viewer's own **Ouvrix Board** connector. No token ever reaches a page:
each call runs with the signed-in person's own connection, so each person sees and changes only what
the Board lets them.

The company's lead publishes them from here in the lead's own Claude and shares them inside the
company with the lead skill `.claude/skills/install-artifacts/SKILL.md`; **Install** below is
the same steps.

| Page | Folder | Board tools it calls | State |
|---|---|---|---|
| Jobs | `jobs/` | `my_coworkers`, `run_job`, `pause_job`, `resume_job`, `update_job`, `create_job` | ready |
| Fleet | `fleet/` | `my_machines` (read only) | ready |
| Plans | `plans/` | `my_plans` (read only) | ready |
| Tasks | `tasks/` | `my_tasks` (read only) | ready |
| Agent factory | | | parked (S9.2) |

## Each page's folder

- `index.html`: the whole page, one file. It calls `claude.use("mcp")` and shows a plain message
  when the connector is missing.
- `capabilities.json`: the `mcp` capability to declare when it is published, naming exactly the
  tools the page calls and no others.

## Install

The lead does every step, in the lead's own Claude on the company's Claude Team or Enterprise.
Ouvrix is not needed. First, the **Ouvrix Board** connector is connected (Settings › Connectors)
and `my_coworkers` answers. For **Fleet**, **Plans** and **Tasks**, the person opening the page needs a person's own connection:
they refuse an AI coworker's. An owner sees everything, anyone else what is theirs or their AI
coworker's. **Plans** and **Tasks** read this company's own GitHub repo, which Ouvrix connects to the
Board once; until then they say it is not connected. Each person who opens a page needs the same connector connected as
themselves: the page runs on their connection, never on the lead's.

For each page marked ready above:

1. Read `<page>/index.html` and `<page>/capabilities.json` from the default branch. Publish the file
   unchanged: no company data goes into it.
2. Publish it as an artifact, titled with the page's name (for example "Jobs").
3. After the first publish, declare its capabilities with exactly the contents of
   `capabilities.json`: the `mcp` capability for the server **Ouvrix Board** and the tools listed,
   no others. If the connector shows under another name, use that name in the declaration and in
   the page's `SERVER` line, and say so on the work list.
4. Open it. Jobs lists the coworkers and their jobs, Fleet the computers, Plans the plans in
   `02-plans/`, Tasks the repo's open issues. If it says the connector is missing, connect it
   and open the page again.
5. Share it with the organization (Share › your organization).
6. Ask one person at the company to open it in Claude Desktop and say what they see. Record the
   link and who opened it on the work list.

When a page here changes, publish the new version over the same artifact, and declare its
capabilities again if `capabilities.json` changed. Never add a tool to a page inside Claude: change
it here by pull request.

## Rules for a page

- A value from the connector is set with `textContent`, never as markup, so nothing a coworker or a
  person typed can run in the page.
- No sample data from a real company in the page.
- Never call a tool that writes only to learn something; reads use `watchTool`, a button uses `callTool` once.
- A new tool call goes into `capabilities.json` in the same pull request. `13-board/spec/artifacts.spec.js`
  in Ouvrix's repo checks that each declared tool exists on the Board and each call is declared.

How the capability works: Claude's artifact runtime, `claude.use("mcp")`, with `watchTool` to show
data and `callTool` for an action. Anthropic's guide: [What are artifacts and how do I use them?](https://support.claude.com/en/articles/9487310-what-are-artifacts-and-how-do-i-use-them).
