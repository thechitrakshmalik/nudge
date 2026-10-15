import "./env.js";

import { serve } from "@hono/node-server";
import { serveStatic } from "@hono/node-server/serve-static";
import { Hono } from "hono";
import type { Context } from "hono";
import { fileURLToPath } from "node:url";
import { relative, resolve } from "node:path";

import { db, sweepExpired } from "./db.js";
import type { DeviceRow, QuestionRow } from "./db.js";
import { apiToken, pairingCode, safeEqual, secret, uuid } from "./ids.js";
import { sendPage, vapidPublicKey } from "./push.js";
import { signal, waitFor } from "./waiters.js";

const PORT = Number(process.env.PORT ?? 8787);
const PAIRING_TTL_MS = 10 * 60 * 1000;
const MAX_QUESTION_LEN = 2000;
const MAX_OPTIONS = 4;
const MAX_OPTION_LEN = 60;
const DEFAULT_TIMEOUT_S = 900;
const MAX_TIMEOUT_S = 3600;
const LONG_POLL_MS = 25_000;

const app = new Hono();

/* ------------------------------------------------------------------ *
 * Auth helpers
 * ------------------------------------------------------------------ */

/** Phone-side auth: device id in the path, secret in a header. */
function authDevice(c: Context): DeviceRow | null {
  const id = c.req.param("id");
  const provided = c.req.header("x-device-secret");
  if (!id || !provided) return null;

  const device = db
    .prepare(`SELECT * FROM devices WHERE id = ?`)
    .get(id) as DeviceRow | undefined;
  if (!device) return null;

  return safeEqual(device.secret, provided) ? device : null;
}

/** Agent-side auth: bearer token issued at pairing time. */
function authToken(c: Context): DeviceRow | null {
  const header = c.req.header("authorization") ?? "";
  const token = header.startsWith("Bearer ") ? header.slice(7) : "";
  if (!token) return null;

  const device = db
    .prepare(`SELECT * FROM devices WHERE token = ?`)
    .get(token) as DeviceRow | undefined;
  if (!device?.token) return null;

  return safeEqual(device.token, token) ? device : null;
}

function unauthorized(c: Context) {
  return c.json({ error: "unauthorized" }, 401);
}

function toPublicQuestion(row: QuestionRow) {
  return {
    id: row.id,
    agent: row.agent,
    context: row.context,
    question: row.question,
    options: JSON.parse(row.options) as string[],
    allowText: row.allow_text === 1,
    status: row.status,
    answer: row.answer,
    createdAt: row.created_at,
    expiresAt: row.expires_at,
  };
}

/* ------------------------------------------------------------------ *
 * Public
 * ------------------------------------------------------------------ */

app.get("/api/health", (c) => c.json({ ok: true }));

app.get("/api/vapid-public-key", (c) => c.json({ key: vapidPublicKey() }));

/* ------------------------------------------------------------------ *
 * Device registration (phone)
 * ------------------------------------------------------------------ */

app.post("/api/devices", async (c) => {
  const body = await c.req
    .json<{ name?: string }>()
    .catch(() => ({}) as { name?: string });
  const id = uuid();
  const deviceSecret = secret();
  const name = (body.name ?? "My phone").slice(0, 60);

  db.prepare(
    `INSERT INTO devices (id, secret, token, name, created_at)
     VALUES (?, ?, NULL, ?, ?)`,
  ).run(id, deviceSecret, name, Date.now());

  return c.json({ deviceId: id, deviceSecret, name }, 201);
});

app.get("/api/devices/:id", (c) => {
  const device = authDevice(c);
  if (!device) return unauthorized(c);

  return c.json({
    deviceId: device.id,
    name: device.name,
    paired: Boolean(device.token),
  });
});

app.post("/api/devices/:id/subscription", async (c) => {
  const device = authDevice(c);
  if (!device) return unauthorized(c);

  const sub = await c.req
    .json<{ endpoint?: string; keys?: { p256dh?: string; auth?: string } }>()
    .catch(() => null);

  if (!sub?.endpoint || !sub.keys?.p256dh || !sub.keys.auth) {
    return c.json({ error: "invalid subscription" }, 400);
  }

  db.prepare(
    `INSERT INTO push_subscriptions (endpoint, device_id, p256dh, auth, created_at)
     VALUES (?, ?, ?, ?, ?)
     ON CONFLICT(endpoint) DO UPDATE SET
       device_id = excluded.device_id,
       p256dh    = excluded.p256dh,
       auth      = excluded.auth`,
  ).run(sub.endpoint, device.id, sub.keys.p256dh, sub.keys.auth, Date.now());

  return c.json({ ok: true });
});

app.post("/api/devices/:id/pairing-code", (c) => {
  const device = authDevice(c);
  if (!device) return unauthorized(c);

  // Only one live code per device — issuing a new one retires the old.
  db.prepare(
    `DELETE FROM pairing_codes WHERE device_id = ? AND claimed_at IS NULL`,
  ).run(device.id);

  const code = pairingCode();
  const expiresAt = Date.now() + PAIRING_TTL_MS;

  db.prepare(
    `INSERT INTO pairing_codes (code, device_id, expires_at) VALUES (?, ?, ?)`,
  ).run(code, device.id, expiresAt);

  // Before the CLI is published to npm, `npx pager-mcp` doesn't resolve — local
  // setups override this with an absolute path to the built cli.js.
  return c.json({
    code,
    expiresAt,
    pairCommand: process.env.PAGER_PAIR_CMD ?? "npx pager-mcp",
  });
});

app.get("/api/devices/:id/questions", (c) => {
  const device = authDevice(c);
  if (!device) return unauthorized(c);

  sweepExpired();

  const rows = db
    .prepare(
      `SELECT * FROM questions
       WHERE device_id = ? AND status = 'pending'
       ORDER BY created_at ASC`,
    )
    .all(device.id) as QuestionRow[];

  return c.json({ questions: rows.map(toPublicQuestion) });
});

app.post("/api/devices/:id/questions/:qid/answer", async (c) => {
  const device = authDevice(c);
  if (!device) return unauthorized(c);

  const qid = c.req.param("qid");
  const body = await c.req.json<{ answer?: string }>().catch(() => null);
  const answer = body?.answer?.trim();

  if (!answer) return c.json({ error: "answer required" }, 400);

  const row = db
    .prepare(`SELECT * FROM questions WHERE id = ? AND device_id = ?`)
    .get(qid, device.id) as QuestionRow | undefined;

  if (!row) return c.json({ error: "not found" }, 404);
  if (row.status !== "pending") {
    return c.json({ error: `already ${row.status}`, status: row.status }, 409);
  }

  db.prepare(
    `UPDATE questions SET status = 'answered', answer = ?, answered_at = ?
     WHERE id = ? AND status = 'pending'`,
  ).run(answer.slice(0, MAX_QUESTION_LEN), Date.now(), qid);

  signal(qid);
  return c.json({ ok: true });
});

/* ------------------------------------------------------------------ *
 * Pairing (CLI claims a code for a long-lived token)
 * ------------------------------------------------------------------ */

app.post("/api/pair", async (c) => {
  const body = await c.req.json<{ code?: string }>().catch(() => null);
  const code = body?.code?.trim().toUpperCase().replace(/[^A-Z0-9]/g, "");
  if (!code) return c.json({ error: "code required" }, 400);

  const row = db
    .prepare(`SELECT * FROM pairing_codes WHERE code = ?`)
    .get(code) as
    | { code: string; device_id: string; expires_at: number; claimed_at: number | null }
    | undefined;

  if (!row || row.claimed_at || row.expires_at < Date.now()) {
    return c.json({ error: "invalid or expired code" }, 400);
  }

  const token = apiToken();

  const claim = db.transaction(() => {
    db.prepare(`UPDATE pairing_codes SET claimed_at = ? WHERE code = ?`).run(
      Date.now(),
      code,
    );
    db.prepare(`UPDATE devices SET token = ? WHERE id = ?`).run(
      token,
      row.device_id,
    );
  });
  claim();

  return c.json({ token, deviceId: row.device_id });
});

/* ------------------------------------------------------------------ *
 * Questions (agent side)
 * ------------------------------------------------------------------ */

app.post("/api/questions", async (c) => {
  const device = authToken(c);
  if (!device) return unauthorized(c);

  const body = await c.req
    .json<{
      question?: string;
      options?: string[];
      agent?: string;
      context?: string;
      allowText?: boolean;
      timeoutSeconds?: number;
    }>()
    .catch(() => null);

  const question = body?.question?.trim();
  if (!question) return c.json({ error: "question required" }, 400);

  const options = (body?.options ?? [])
    .filter((o) => typeof o === "string" && o.trim())
    .slice(0, MAX_OPTIONS)
    .map((o) => o.trim().slice(0, MAX_OPTION_LEN));

  const timeoutSeconds = Math.min(
    Math.max(Number(body?.timeoutSeconds) || DEFAULT_TIMEOUT_S, 30),
    MAX_TIMEOUT_S,
  );

  const id = uuid();
  const now = Date.now();

  db.prepare(
    `INSERT INTO questions
       (id, device_id, agent, context, question, options, allow_text,
        status, created_at, expires_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?)`,
  ).run(
    id,
    device.id,
    (body?.agent ?? "agent").slice(0, 80),
    body?.context?.slice(0, MAX_QUESTION_LEN) ?? null,
    question.slice(0, MAX_QUESTION_LEN),
    JSON.stringify(options),
    body?.allowText === false ? 0 : 1,
    now,
    now + timeoutSeconds * 1000,
  );

  const delivered = await sendPage(device.id, {
    id,
    agent: (body?.agent ?? "agent").slice(0, 80),
    question: question.slice(0, MAX_QUESTION_LEN),
    options,
  });

  return c.json({ id, delivered, expiresAt: now + timeoutSeconds * 1000 }, 201);
});

app.get("/api/questions/:id/wait", async (c) => {
  const device = authToken(c);
  if (!device) return unauthorized(c);

  const id = c.req.param("id");
  const read = () =>
    db
      .prepare(`SELECT * FROM questions WHERE id = ? AND device_id = ?`)
      .get(id, device.id) as QuestionRow | undefined;

  let row = read();
  if (!row) return c.json({ error: "not found" }, 404);

  if (row.status === "pending" && row.expires_at > Date.now()) {
    const budget = Math.min(LONG_POLL_MS, row.expires_at - Date.now());
    await waitFor(id, budget);
    row = read() ?? row;
  }

  if (row.status === "pending" && row.expires_at <= Date.now()) {
    db.prepare(
      `UPDATE questions SET status = 'expired' WHERE id = ? AND status = 'pending'`,
    ).run(id);
    row = read() ?? row;
  }

  return c.json(toPublicQuestion(row));
});

app.delete("/api/questions/:id", (c) => {
  const device = authToken(c);
  if (!device) return unauthorized(c);

  const id = c.req.param("id");
  db.prepare(
    `UPDATE questions SET status = 'cancelled'
     WHERE id = ? AND device_id = ? AND status = 'pending'`,
  ).run(id, device.id);

  signal(id);
  return c.json({ ok: true });
});

/* ------------------------------------------------------------------ *
 * Static PWA
 * ------------------------------------------------------------------ */

const webDir = resolve(fileURLToPath(new URL("../../web", import.meta.url)));
// serveStatic resolves `root` against cwd, which differs between `npm run dev`
// (server/) and a root-level start — so hand it a cwd-relative path.
const webRoot = relative(process.cwd(), webDir) || ".";

app.use("/*", serveStatic({ root: webRoot }));
app.get("/*", serveStatic({ path: `${webRoot}/index.html` }));

setInterval(sweepExpired, 60_000).unref();

serve({ fetch: app.fetch, port: PORT }, (info) => {
  console.log(`[pager] listening on http://localhost:${info.port}`);
  console.log(`[pager] serving PWA from ${webDir}`);
});
