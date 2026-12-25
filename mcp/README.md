# agent-nudge

Get nudged on your phone when your AI agent needs a decision — and on a team, ask **whoever owns that area and is actually awake**.

This is the agent-side half of [Nudge](https://github.com/thechitrakshmalik/nudge). It gives your agent two tools and talks to a Nudge server.

> **The iPhone app is not on the App Store yet.** Pairing needs it, so this package is only useful today if you are running the app yourself from the [main repo](https://github.com/thechitrakshmalik/nudge).

## Setup

Open the app, create a team, and it shows a pairing code. Then:

```bash
npx agent-nudge pair <CODE>
claude mcp add nudge -- npx -y agent-nudge
```

Or in an MCP config file:

```json
{ "mcpServers": { "nudge": { "command": "npx", "args": ["-y", "agent-nudge"] } } }
```

Pairing talks to the hosted server by default. Self-hosting? Add `--server https://your-server`.

## Commands

```
npx agent-nudge pair <CODE> [--server URL]   Pair with the phone app
npx agent-nudge test                         Send a real nudge and wait for it
npx agent-nudge status                       Show current pairing
npx agent-nudge                              Run the MCP server (stdio)
```

## The tools your agent gets

**`ask_human`** — asks a teammate and blocks until answered.

| Parameter | What it does |
|---|---|
| `question` | One short sentence. |
| `options` | 2–4 short answers; the first two become buttons on the lock screen. |
| `tag` | The area this belongs to — `security`, `infra`, `db`, `billing`. Routing uses it. |
| `context` | Detail shown under the question. |
| `timeout_seconds` | Defaults to 900. |

Returns the human's answer as tool output. On timeout it returns an error telling the agent not to retry blindly.

**`notify_human`** — one-way ping for "done", "deployed", "this failed". Returns immediately.

## Configuration

| Variable | Purpose | Default |
|---|---|---|
| `NUDGE_SERVER` | Server URL | the hosted server |
| `NUDGE_TOKEN` | Skips pairing (CI, containers) | — |
| `NUDGE_AGENT` | Label shown on the phone | current directory name |
| `NUDGE_CONFIG` | Where pairing credentials live | `~/.nudge/config.json` |

Environment variables win over the config file. The `PAGER_`-prefixed names
from before the rename are still honoured, and an existing pairing at
`~/.pager/config.json` is still read when there is nothing at the new path,
so the rename does not log you out.

## License

MIT
