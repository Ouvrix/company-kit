# Ouvrix Board adapter: written spec

Not built. This page says what `adapters/board.sh` must do to meet [the contract](README.md).

The Ouvrix Board is the fallback work list for a client that has no tool of its own, and the
client's support line to Ouvrix. The kit works without it: a client on GitHub, LiteTracker or
Trello never needs this adapter.

`kit.conf` gives `BOARD_URL`, the address of the client's Board. The adapter signs in as the
client's own Board user, with the sign-in the Board gives that user, kept in the place the client
stores it. The sign-in stays out of `kit.conf`, the logs and every printed line.

| Contract | Ouvrix Board |
|---|---|
| Item | a request; the id is the request's number |
| Open | every request that is not closed |
| State | the request's status, with one status for each of the five states |
| Owner | the person or coworker the request is assigned to; `-` when nobody is |
| Requester | the person who sent the request |
| Comment | a reply on the request; `<ref>` is the request's link with the reply's id |
| `close` | post the reason as a reply, then close the request |
| `create` | a new request sent as the lead |
| `setup` | check that the five statuses exist, and print which is missing |

Points to settle when it is built:

- Which Board statuses stand for `blocked`, `parked`, `finished` and `delivered`. The Board's own
  status names decide this; the adapter holds the map.
- Whether a reply on the Board sends mail to the client's staff. If it does, a job's working note
  goes in as an internal note, so staff get mail only when a person has something to do.
