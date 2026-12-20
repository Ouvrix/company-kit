# LiteTracker adapter

Built: [`litetracker.sh`](litetracker.sh) (#469), tested in [`../test/litetracker.test.sh`](../test/litetracker.test.sh)
with a fake curl. It calls the v5 HTTP API (`https://app.litetracker.com/services/v5`, header
`X-TrackerToken`), not an MCP server.

`kit.conf` gives `LITETRACKER_PROJECT`, the project id, and `LITETRACKER_TOKEN_FILE` or
`LITETRACKER_TOKEN_CMD`, where the token comes from. The runner strips the 1Password variable from
jobs, so the adapter reads the token itself. The token goes to curl on standard input and stays out
of `kit.conf`, the logs and every printed line. Set `CLOSE_STOPS_AT=delivered` on LiteTracker: the
requester accepts, so `worklist close` comments and stops at `delivered`.

| Contract | LiteTracker |
|---|---|
| Item | a story; the id is the story id |
| Open | every story whose state is not `accepted` |
| `open` | state `unstarted`, `started` or `rejected`, with none of the labels in the next three rows |
| `blocked` | the label `blocked` |
| `parked` | the label `parked`, or a story in the icebox |
| `finished` | state `finished` |
| `delivered` | state `delivered` |
| Owner | the story's first owner; `-` when it has none |
| Requester | the story's requester |
| Comment | a story comment; `<ref>` is the comment id written `id: <n>` |
| `close` | post the reason as a comment, then step to `accepted`; with `CLOSE_STOPS_AT=delivered`, `bin/worklist` stops at `delivered` |
| `create` | a new story at the bottom of the backlog, of a type that can be delivered and accepted |
| `setup` | make the labels `blocked` and `parked` if the project lacks them |

How it settled these points:

- LiteTracker moves a story through `started`, `finished`, `delivered` and `accepted` in order.
  `set-state <id> delivered` on an unstarted story must step through the states before it, or
  refuse with a line that says which state the story is in.
- `set-state <id> open` on a delivered story is a QA fail: use the state `rejected`, which puts the
  story back at the top of its owner's work.
- Read all pages of a story list before counting: `open-count` must be the whole project.
- Field names (#492): v5 drops a field name it does not know and still answers 200, so a wrong name
  reads as empty. Reads ask for `id,title,current_state,labels,owners`: the title is `title`, not
  `name`, and the owner is `owners[0]` (an object with `id`, `initials`, `name`, `user_id`), not
  `owner_ids`. Create sends `name`, which LiteTracker answers as `title`.
- Writes are read back (#492): v5 can answer 200 and change nothing. `set-state` adds or removes
  `blocked` and `parked` one label at a time (`POST .../labels`, `DELETE .../labels/<id>`) and never
  sends the whole label list, so a label it did not set stays. It then reads the story and exits 2
  if the labels are not what it asked for. `set-owner` reads `owners` back, and `create` reads the
  new story's title back. The label and owner writes follow the documented LiteTracker v5
  routes; they were not run against a real project in #492, so the read-back is the check.
- The test's fake curl is cut from a real v5 response's shape and refuses a field or write key v5
  does not have, so a wrong name fails a test.
