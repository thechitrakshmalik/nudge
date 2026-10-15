# Pager

Your agent hits a decision it can't make. Your phone buzzes. You tap an answer.
The agent keeps going.

Background agents block on human input constantly, and you find out twenty
minutes later. Pager closes that gap to about four seconds — and it works across
every agent you run, not just one vendor's.

```
agent ──ask_human──▶ pager server ──web push──▶ your phone
  ▲                                                  │
  └──────────────── answer ◀─────────────────────────┘
```

## Layout

| Path      | What it is                                                      |
| --------- | --------------------------------------------------------------- |
| `server/` | Hono + SQLite API. Holds the agent's long-poll, sends the push.  |
| `web/`    | The phone app. Vanilla PWA, no build step.                       |
| `mcp/`    | The MCP server agents plug into, published as `pager-mcp`.       |

## Running it locally

```bash
npm install
npm run keys          # one-time: generates VAPID keys into .env
npm run dev           # http://localhost:8787
```

Then, on your phone:

1. Open the server URL. On iPhone you **must** use Share → *Add to Home Screen*
   and open it from the icon — iOS only allows web push for installed PWAs.
2. Tap **Enable notifications**.
3. Copy the pairing command it shows you.

On the machine your agent runs on:

```bash
npx pager-mcp pair <CODE> --server <your-server-url>
claude mcp add pager -- npx -y pager-mcp
```

The phone jumps to the inbox by itself once pairing lands. Confirm the whole
loop with a real page:

```bash
npx pager-mcp test
```

It buzzes your phone, waits for you to tap, and prints the answer it got back.

### Reaching localhost from your phone

You need an **HTTPS tunnel** — there is no way around it. Service workers and
the Push API only exist in a secure context, and the sole exception is
`localhost` itself. Hitting your Mac's LAN IP over plain `http://` will not
merely fail to notify you; the service worker won't register at all, so the app
never gets past the first screen.

```bash
brew install cloudflared
cloudflared tunnel --url http://localhost:8787
```

That prints a `https://<random>.trycloudflare.com` URL. Open **that** on your
phone. `npx localtunnel --port 8787` also works without installing anything,
but it puts an interstitial page in front of the tunnel that's awkward on
mobile.

Note that this exposes your local server to the public internet for as long as
the tunnel runs. Pairing codes expire in 10 minutes and questions are scoped to
a device, but there's no account system — kill the tunnel when you're done.

## The tools your agent gets

**`ask_human`** — pages the phone and blocks until answered. Pass 2–4 short
options and the first two become buttons on the lock screen, answerable without
opening the app. Returns the answer as tool output; on timeout it returns an
error telling the agent not to retry blindly.

**`notify_human`** — one-way ping for "done", "deployed", "this failed". Returns
immediately.

## Configuration

| Variable            | Purpose                                  | Default                 |
| ------------------- | ---------------------------------------- | ----------------------- |
| `PORT`              | Server port                              | `8787`                  |
| `PAGER_DB`          | SQLite file location                     | `server/data/pager.db`  |
| `VAPID_*`           | Web push keys, written by `npm run keys` | —                       |
| `PAGER_SERVER`      | Server URL the MCP client talks to       | `http://localhost:8787` |
| `PAGER_TOKEN`       | Skips pairing (CI, containers)           | —                       |
| `PAGER_AGENT`       | Label shown on the phone                 | current directory name  |
| `PAGER_CONFIG`      | Where pairing creds live                 | `~/.pager/config.json`  |

## Tests

Both suites run against a live server (`npm run dev` in another terminal):

```bash
node server/scripts/e2e.js      # API, auth, pairing, long-poll, isolation
node mcp/scripts/e2e-mcp.js     # real JSON-RPC handshake and tool calls
```

The MCP suite takes ~35s — it waits out a real timeout on purpose.

## Known gaps

- **Single-user.** A device is the account. There are no logins and no teams.
- **Tokens don't expire or rotate**, and pairing grants one permanent token.
- **No delivery retry.** If a push fails, the question still sits in the app
  inbox, but nothing re-sends it.
- **iOS needs the PWA installed** before notifications work at all. This is the
  biggest drop-off point in onboarding by far.
- **In-memory long-poll waiters** mean a second server process would fall back
  to ~25s polling instead of instant. Fine for one box, not for horizontal
  scaling.
