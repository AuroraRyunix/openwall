# Openwall

A small shared wall for two or three people: **To do**, **In process**, **Done**,
**Declined** and a bin. Elixir, Phoenix LiveView and one SQLite file.

- Cards with notes, a todo list and screenshots: paste them, drop them or choose
  a file (PNG, JPEG, GIF or WebP, 8 MB at most).
- Drag a card to another list, up or down, or onto the bin. On a phone the open
  card has "Move to" buttons.
- Everybody sees a change at once.
- The API can write a response under a card; a person can delete one.
- History says who did what, a person or the API.
- The bin keeps a card until somebody empties it.

## Try it

    python scripts/make_logins.py . alice bob
    set -a; . ./openwall.env; set +a
    mix deps.get && mix phx.server

Then open http://localhost:4080. The passwords and the API key are in
`openwall-logins.txt`; `openwall.env` holds only their hashes. Neither goes into
git. A new password means a new line in `OPENWALL_USERS`, and signs that person
out everywhere.

## API

Reads everything, moves cards and responds to them; it cannot edit or delete. Send the key as `Authorization: Bearer <key>` (or `X-API-Key`).

| Address | Gives |
|---|---|
| `GET /api/cards` | the whole wall: To do, In process, Done and Declined |
| `GET /api/cards?list=open` | To do and In process |
| `GET /api/cards?list=todo` | one list: `todo`, `in_process`, `done`, `declined` or `bin` |
| `GET /api/cards/12` | one card |
| `GET /api/images/<id>` | a screenshot itself |
| `POST /api/cards/12/move` | moves a card and gives it back |
| `POST /api/cards/12/responses` | writes a response under a card and gives the card back |

    curl -H "Authorization: Bearer $KEY" "https://wall.example.org/api/cards?list=open"

```json
{"cards": [{
  "id": 12, "list": "todo", "title": "Fix the menu", "text": "Only on a phone",
  "created_by": "alice",
  "created_at": "2026-12-31T21:00:00Z", "updated_at": "2026-12-31T21:04:10Z",
  "todos": [{"id": 3, "text": "Test it", "done": false}],
  "images": [{"id": "q1w2", "name": "image.png", "type": "image/png", "size": 48213,
              "url": "https://wall.example.org/api/images/q1w2"}],
  "responses": [{"id": 5, "text": "Fixed in 1.4", "created_by": "API",
                 "created_at": "2026-12-31T21:04:10Z"}]
}]}
```

The `url` of an image needs the same key.

To move a card, name the list or give its number: `todo` (1), `in_process` (2),
`done` (3), `bin` (4) or `declined` (5). It goes to the top, or to `index` (0 is the top).

    curl -X POST -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
      -d '{"list": "done"}' https://wall.example.org/api/cards/12/move

A response is plain text, line breaks included, 10,000 characters at most.

    curl -X POST -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
      -d '{"text": "Fixed in 1.4"}' https://wall.example.org/api/cards/12/responses

## In production

The release listens on a socket file, not on a port, so its container needs no
network at all; a proxy in front mounts the same folder and does https. The app
takes the visitor's address from `cf-connecting-ip` to slow down password
guessing, so the proxy has to set that header itself or come after Cloudflare.

| Setting | |
|---|---|
| `OPENWALL_HOST` | the public name |
| `OPENWALL_USERS`, `OPENWALL_API_KEY_SHA256`, `SECRET_KEY_BASE` | from `make_logins.py` |
| `OPENWALL_DATABASE` | `/data/openwall.db` |
| `OPENWALL_SOCKET` | `/socket/http.sock` |

## Tests

    mix test
    node test/browser.mjs http://127.0.0.1:4080/ alice openwall-logins.txt <folder>

The second needs Edge or Chrome (`BROWSER=<path>`) and an empty wall. It really
pastes and drags, and leaves pictures of every page in the folder.

The font is Public Sans, SIL Open Font License 1.1 (`priv/static/OFL.md`).
