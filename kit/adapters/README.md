# Work-list adapters

The kit's jobs read and change the client's work list through one command, [`bin/worklist`](../bin/worklist).
An adapter connects that command to the tool the client already uses, so the kit never tells a
client which tool to keep its work in.

| Adapter | Tool | Status |
|---|---|---|
| [`github.sh`](github.sh) | GitHub issues | built and tested |
| [`litetracker.sh`](litetracker.sh) | LiteTracker, v5 HTTP API ([mapping](litetracker.md)) | built and tested with a fake curl |
| [`trello.md`](trello.md) | Trello | written spec |
| [`board.md`](board.md) | Ouvrix Board | written spec |

`WORKLIST_ADAPTER` in `kit.conf` names the adapter. Each adapter signs in as the client's own
account, with that tool's own sign-in. The adapter stores no password and no token.

## The contract

An adapter is one file, `adapters/<name>.sh`, that `bin/worklist` runs as `bash adapters/<name>.sh
<command> <arguments>`. `bin/worklist` has already checked the arguments. Text for `comment`,
`close` and `create` arrives on standard input. Fields in a listing are separated by tabs. A tab
or line break inside a title is written as `\t` or `\n`.

| Command | The adapter prints | Exit |
|---|---|---|
| `stuck` | One line per stuck open item, `<id> <reason> <title>`, then `count: <n>`. The reasons, first match wins: `no-ask`, the item is blocked and no comment carries proof of an ask; `stale-ask`, the newest proof is older than `WL_ASK_CUTOFF` (epoch seconds, set by `bin/worklist`); `no-owner`, the item has no owner | 1 above 0, 0 at 0 |
| `finished` | One line per item in state `finished`, `<id> <title>`, then `count: <n>` | 1 above 0, 0 at 0 |
| `open-count` | `open: <n>`, every open item whatever its state | 0 |
| `list <state> <owner>` | One line per open item that matches, `<id> <state> <owner> <title>`, then `count: <n>`. Either argument can be `all`. An item with no owner shows `-` | 0 |
| `show <id>` | `title:`, `state:`, `owner:` and `requester:` lines, an empty line, the body, then each comment, oldest first, under a line `--- <author> <UTC time>` | 0 |
| `comment <id>` | `commented: <id> <ref>`, where `<ref>` is a link to the comment or its id, or `-` when the tool gives neither | 0 |
| `set-state <id> <state>` | `state: <id> <state>` | 0 |
| `set-owner <id> <name>` | `owner: <id> <name>` | 0 |
| `close <id>` | `closed: <id>`, after posting the reason from standard input on the item | 0 |
| `create <title>` | `created: <id>`, with the body from standard input | 0 |
| `setup` | `setup: ok`, after making whatever the tool needs to hold the five states | 0 |

When the tool can't be reached or refuses, the adapter prints one line on standard error that
starts `worklist: <adapter>:` and exits 2.

## What every adapter maps

- **Item**: one piece of work. Its id is letters, digits, `-` and `_`.
- **Open**: not closed, done or archived. `open-count` counts these and nothing else, because the
  lead's loop scores a run by the items that leave this count.
- **State**: `open`, `blocked`, `parked`, `finished` or `delivered`. An item holds one at a time, so
  `set-state` removes the other four.
- **Owner**: the one name that has the next move.
- **Requester**: the person who asked for the work, or the item's author when nobody is named.
- **Proof of an ask**: a comment line that starts `Asked:` or `Chased:` and carries a link
  (`http://` or `https://`) or an id written `id:` or `id=` and a value. The comment's own date is
  the date of the ask.

## Test a new adapter

Copy [`../test/worklist.test.sh`](../test/worklist.test.sh), replace the fake `gh` with a fake of
your tool's program, and keep every assertion on what `bin/worklist` prints. Then run each command
once by hand against a test item in the real tool.
