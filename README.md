# Nudge

**Your agent hits a decision it can't make. The right person's phone buzzes. They tap an answer. The agent carries on.**

Background agents block on human input constantly, and you find out twenty minutes later. Pager closes that gap to a few seconds — and on a team, it pages *whoever is qualified and awake* rather than everyone at once.

<p align="center">
  <img src="docs/screenshots/inbox.png" width="260" alt="Inbox: a question routed to one person, with numbered one-tap options" />
  <img src="docs/screenshots/routing.png" width="260" alt="Who's been asked: the escalation order, who is buzzing now, and each person's local time" />
</p>
<p align="center">
  <img src="docs/screenshots/profile.png" width="260" alt="Profile: working hours on a day bar, expertise tags, team invite code" />
  <img src="docs/screenshots/history.png" width="260" alt="History: what was asked, who answered, and how long it took" />
</p>

## How routing works

A question carries a tag. Expertise filters; availability orders within it:

| | Who gets it |
|---|---|
| 1 | Has the tag **and** awake |
| 2 | Has the tag, asleep |
| 3 | No tag match, awake |
| 4 | Everyone else |

Ties break toward whoever was paged least recently. If nobody answers, it walks down the list one person at a time, splitting the remaining time so a whole team is actually reached before the question expires.

Routing is enforced, not advisory — answering something assigned to someone else returns `403`, and every answer records **who** decided. That audit trail is the point, and **History** surfaces it: what was asked, who decided, and how long it took.

**Who's been asked** makes the chain visible while a question is still open — the order, who is buzzing right now, each person's local time, and why they sit where they do.

```
$ curl -XPOST $PAGER/api/questions -d '{"question":"Rotate the leaked key?","tag":"security"}'
{"routedTo":"Sam","routeLength":3}      # Priya owns security too, but it's 02:00 for her
```

## The three pieces

| | What it is |
|---|---|
| `server/` | Hono + SQLite. Holds the agent's long-poll, decides routing, sends the push. |
| `mcp/` | The [MCP](https://modelcontextprotocol.io) server agents plug into — gives them `ask_human` and `notify_human`. |
| `ios/` | Native SwiftUI app (iOS 26+). |
| `web/` | The original PWA. Superseded by the native app, kept as a reference. |

## Running it

There is a hosted server, so you do not need to run anything:

```
https://nudge-production-80eca261.up.railway.app
```

Open it on a phone, tap **Create my team**, and it shows a pairing code. On the machine your agent runs on:

```bash
npx agent-nudge pair <CODE>
claude mcp add nudge -- npx -y agent-nudge
```

Teammates join with the invite code from the profile screen. Each person sets their own timezone, working hours, and expertise tags — that's what routing runs on.

### Self-hosting

The hosted server is a convenience, not a guarantee — it is a single small
instance with no uptime promise, and every question your agents ask passes
through it. Run your own if that matters to you:

```bash
npm install
npm run keys          # one-time: generates web-push VAPID keys into .env
npm run dev           # http://localhost:8787
```

Then point both sides at it: `npx agent-nudge pair <CODE> --server <your-url>`,
and set the server URL in the app. See [docs/DEPLOY.md](docs/DEPLOY.md).

> **Phones can't reach `localhost`.** Service workers and the Push API need HTTPS, so use a tunnel: `cloudflared tunnel --url http://localhost:8787`. Your Mac's LAN IP over plain HTTP won't work — the service worker won't even register.

## What your agent gets

**`ask_human`** — pages a teammate and blocks until answered. Pass a `tag` so the right person is reached, and 2–4 short `options` that become one-tap buttons. Returns the answer as tool output; on timeout it returns an error telling the agent not to retry blindly.

**`notify_human`** — one-way ping for "done", "deployed", "this failed". Returns immediately.

## Configuration

| Variable | Purpose | Default |
|---|---|---|
| `PORT` | Server port | `8787` |
| `PAGER_DB` | SQLite file | `server/data/pager.db` |
| `VAPID_*` | Web push keys, written by `npm run keys` | — |
| `PAGER_MIN_STEP_MS` | Floor on how long one person holds a question | `45000` |
| `NUDGE_SERVER` | Server URL the MCP client talks to (`PAGER_SERVER` still honoured) | the hosted server |
| `PAGER_TOKEN` | Skips pairing (CI, containers) | — |
| `PAGER_AGENT` | Label shown on the phone | current directory name |

## Tests

Four suites, 68 checks. The first runs standalone; the rest need `npm run dev` in another terminal.

```bash
node server/scripts/test-routing.js   # routing: tiers, timezone wrap, tiebreaks
node server/scripts/e2e.js            # API, auth, pairing, long-poll, isolation
node server/scripts/e2e-team.js       # a real 3-person team, routing + escalation
node mcp/scripts/e2e-mcp.js           # JSON-RPC handshake and tool calls
```

## Status — read this before trying it

This is a working prototype, not a product. Specifically:

- **Push notifications don't work on the native app yet.** APNs needs a paid Apple Developer account. Until then the iOS app shows questions when you open it, rather than buzzing you. The web PWA does have working push.
- **Not published.** `agent-nudge` isn't on npm and the app isn't on the App Store, so the commands above won't resolve yet. Run the CLI from `mcp/dist/cli.js` and build the app in Xcode.
- **No hosting yet.** The server runs on your machine. See
  [docs/DEPLOY.md](docs/DEPLOY.md) for putting it on Railway — note the
  volume, without which the database is wiped on every deploy.
- **No rate limiting**, no token rotation, no push retry. Pairing codes expire in 10 minutes and are single-use, but don't expose this to the open internet and leave it there.

## License

MIT — see [LICENSE](LICENSE).

The interface uses **Archivo** by Omnibus-Type, under the SIL Open Font
License 1.1. The font files ship with the app; the licence travels with them
at [ios/Pager/Fonts/OFL.txt](ios/Pager/Fonts/OFL.txt).
