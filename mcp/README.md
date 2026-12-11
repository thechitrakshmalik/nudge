# agent-nudge

Get paged on your phone when your AI agent needs a decision — and on a team, page **whoever owns that area and is actually awake**.

This is the agent-side half of [Pager](https://github.com/thechitrakshmalik/nudge). It gives your agent two tools and talks to a Pager server.

> **You need a Pager server running.** This package is a client. There is no hosted service yet — you run the server yourself from the [main repo](https://github.com/thechitrakshmalik/nudge). Installing this on its own will not do anything.

## Setup

Start the server, open it on your phone, create a team, and it shows a pairing code. Then:

```bash
npx agent-nudge pair <CODE> --server https://your-pager-server
claude mcp add pager -- npx -y agent-nudge
```

Or in an MCP config file:

```json
{ "mcpServers": { "pager": { "command": "npx", "args": ["-y", "agent-nudge"] } } }
```

## Commands

```
npx agent-nudge pair <CODE> [--server URL]   Pair with the phone app
npx agent-nudge test                         Send a real page and wait for it
npx agent-nudge status                       Show current pairing
npx agent-nudge                              Run the MCP server (stdio)
```

## The tools your agent gets

**`ask_human`** — pages a teammate and blocks until answered.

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
| `NUDGE_SERVER` | Server URL (`PAGER_SERVER` still honoured) | the hosted server |
| `PAGER_TOKEN` | Skips pairing (CI, containers) | — |
| `PAGER_AGENT` | Label shown on the phone | current directory name |
| `PAGER_CONFIG` | Where pairing credentials live | `~/.pager/config.json` |

Environment variables win over the config file.

## License

MIT
