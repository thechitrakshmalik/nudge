# Deploying Nudge

The server is a plain Node process with a SQLite file. It wants a host that
runs a long-lived container with a disk. Railway fits; Cloudflare Workers
does not, for reasons at the bottom.

## Railway

### 1. Create the service

New Project → Deploy from GitHub repo → pick `pager`. Railway reads
`railway.json`, builds with `npm ci && npm run build`, and starts with
`npm start`.

### 2. Add a volume — do this before the first real use

**Without a volume the database is deleted on every deploy**, taking every
team, pairing and device token with it. SQLite is a file, and a container's
filesystem is not kept.

Service → **Variables / Settings → Volumes → New Volume**, mount path `/data`.
Then set `PAGER_DB=/data/pager.db`.

### 3. Set the variables

See [`.env.example`](../.env.example) for the full list with notes. The ones
that matter:

| Variable | Value |
|---|---|
| `PAGER_DB` | `/data/pager.db` — must be inside the volume |
| `VAPID_PUBLIC_KEY` / `VAPID_PRIVATE_KEY` | from `npm run keys`, run once locally |
| `VAPID_SUBJECT` | `mailto:you@example.com` |
| `APNS_TEAM_ID` | 10 characters, from Membership |
| `APNS_KEY_ID` | 10 characters, shown when you made the key |
| `APNS_KEY` | the `.p8` contents, newlines written as `\n` |
| `APNS_TOPIC` | `com.chitrakshmalik.nudge` |

There is no `APNS_ENV`. Each phone reports whether its push token came from
an Xcode build (sandbox) or from TestFlight / the App Store (production), and
the server sends to the matching Apple host. Both work against one deployment,
so shipping needs no change here — and there is no flag whose wrong value
would silently unsubscribe every shipped phone.

Leave `PORT` alone — Railway sets it.

### 4. Keep it at one replica

`railway.json` pins `numReplicas: 1`, and it should stay there. Two things
in the server are per-process:

- the long-poll waiters that let an agent unblock the instant someone taps,
  which live in memory
- the escalation sweep, which runs on an interval inside the process

Two replicas would each run their own sweep, so a question could escalate
twice as fast and page two people at once. Scaling past one instance means
moving both to shared state first.

### 5. Point the clients at it

- **iOS**: `ServerSettings.url` in `DeviceStore.swift` still defaults to
  the hosted server. Change it to your own deployed URL before you ship a
  build to anyone.
- **Agents**: `npx agent-nudge pair <CODE> --server https://your-url`
- **Info.plist**: `NSAllowsLocalNetworking` exists only so the simulator can
  reach a Mac over plain HTTP. Production is HTTPS, so drop it from
  App Store builds.

## Cloudflare

Use it for **DNS and the custom domain**, pointed at the Railway service.
That part works well.

Do not try to run the server on **Workers**. Three things stop it, and none
is a small fix:

- `better-sqlite3` is a native Node addon; Workers cannot load one.
- The database is a file on disk; Workers has no filesystem. Storage would
  have to move to D1.
- APNs needs an HTTP/2 client, which `node:http2` provides and Workers does
  not expose.

It is portable in principle — D1 for storage, `fetch` for APNs, Durable
Objects for the long-poll — but that is a rewrite of the server, not a
deployment.

## Checks after deploying

```bash
curl https://your-url/api/health          # {"ok":true}
curl -o /dev/null -w '%{http_code}\n' https://your-url/   # 200, the PWA
```

Then open the URL on a phone, create a team, and pair an agent against it.
