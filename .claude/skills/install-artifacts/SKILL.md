---
name: install-artifacts
description: The lead publishes the company's artifact pages (Jobs, Fleet, Plans, Tasks) in their own Claude, declares each page's Ouvrix Board capability, shares it inside the company and has one person open it.
---

# Install artifacts

Pages the company's people open inside Claude, from `artifacts/` in this folder. Each page runs on
the viewer's own **Ouvrix Board** connector, so no token ever reaches it. The lead does every step,
in the lead's own Claude. Ouvrix is not needed. The page list and the rules for a page are in
`artifacts/README.md`.

1. **Check the connector.** In Settings › Connectors, **Ouvrix Board** is connected as you, and
   `my_coworkers` answers. If not, stop and connect it. If it shows under another name, use that
   name in step 4 and in the page's `SERVER` line, and say so on the work list.
2. **Pick the pages.** Every row of the table in `artifacts/README.md` marked ready. Skip the rest.
3. **Publish each page unchanged.** Read `artifacts/<page>/index.html` from the default branch and
   publish it as an artifact titled with the page's name (for example "Jobs"). No company data goes
   into the file.
4. **Declare its capabilities** after the first publish, with exactly the contents of
   `artifacts/<page>/capabilities.json`: the `mcp` capability for the server and the tools listed,
   no others.
5. **Open it.** Jobs lists the coworkers and their jobs, Fleet the computers, Plans the company's
   plans, Tasks its open work list. Fleet, Plans and Tasks answer a person's own connection only: if the
   lead is an AI coworker, they show that refusal, and the person in step 7 checks them. If Plans
   or Tasks says the repo is not connected, ask Ouvrix to connect it. If a page says the connector is missing, connect
   it and open the page again.
6. **Share it** with the organization (Share › your organization). A page left private is not
   installed.
7. **Ask one person** at the company to open it in Claude Desktop and say what they see. Record the
   link and who opened it on the work list.

When a page changes here, publish the new version over the same artifact and declare its
capabilities again if `capabilities.json` changed. Never add a tool to a page inside Claude: change
it here by pull request, with its `capabilities.json` line.
