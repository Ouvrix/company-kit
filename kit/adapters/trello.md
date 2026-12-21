# Trello adapter: written spec

Not built. This page says what `adapters/trello.sh` must do to meet [the contract](README.md).

`kit.conf` gives `TRELLO_BOARD`, the board id. The adapter signs in with the client's own Trello API
key and token, read from the place the client stores them and handed to the program that calls
Trello. Both stay out of `kit.conf`, the logs and every printed line.

| Contract | Trello |
|---|---|
| Item | a card; the id is the card's short link |
| Open | every card that is not archived and not in the list `Done` |
| State | the list the card is in: `To do` or `Doing` is `open`; the lists `Blocked`, `Parked`, `Finished` and `Delivered` are the other four |
| Owner | the card's first member; `-` when it has none. `set-owner` takes the member's username |
| Requester | the member who created the card |
| Comment | a comment on the card; `<ref>` is the card's link with the comment's id |
| `close` | post the reason as a comment, then move the card to `Done` |
| `create` | a new card at the bottom of `To do`, with the body as its description |
| `setup` | make the lists `Blocked`, `Parked`, `Finished`, `Delivered` and `Done` if the board lacks them |

Points to settle when it is built:

- A client's board has its own list names. Read the five list names from a small map file beside
  the adapter, so nobody has to rename a list the staff already use.
- An AI coworker has no Trello username unless the client gives it a seat. Without one, hold the
  owner as a label `owner:<name>` on the card, as the GitHub adapter does.
- The card's creator is found in the card's first action, not on the card itself.
