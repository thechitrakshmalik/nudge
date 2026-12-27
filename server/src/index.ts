import "./env.js";

import { serve } from "@hono/node-server";
import { serveStatic } from "@hono/node-server/serve-static";
import { Hono } from "hono";
import type { Context } from "hono";
import { bodyLimit } from "hono/body-limit";
import { createHash } from "node:crypto";
import { fileURLToPath } from "node:url";
import { relative, resolve } from "node:path";

import { db, sweepExpired } from "./db.js";
import type { DeviceRow, QuestionRow, TeamRow, UserRow } from "./db.js";
import { createQuestion, escalateDue } from "./dispatch.js";
import { apiToken, pairingCode, safeEqual, secret, uuid } from "./ids.js";
import { vapidPublicKey } from "./push.js";
import { rateLimit, sweepRateLimits } from "./ratelimit.js";
import { buildRoute, isAwake } from "./routing.js";
import { signal, waitFor } from "./waiters.js";

const PORT = Number(process.env.PORT ?? 8787);
const PAIRING_TTL_MS = 10 * 60 * 1000;
const MAX_QUESTION_LEN = 2000;
const DEFAULT_TIMEOUT_S = 900;
const MAX_TIMEOUT_S = 3600;
const LONG_POLL_MS = 25_000;

/**
 * What a question's route calls somebody who has deleted their account.
 *
 * Used in two places that must agree: the stored route plan, which is
 * scrubbed on deletion, and the route endpoint, which prefers the live
 * users row. One constant so they cannot drift apart.
 */
const FORMER_MEMBER = "Former teammate";

const app = new Hono();

// Every JSON handler below reads the whole body before it validates
// anything, so without a ceiling an unauthenticated caller can make the
// server hold whatever it cares to send. Nothing this API accepts comes
// close to 16 KB; the largest field is a 2000-character question.
app.use(
  "/api/*",
  bodyLimit({
    maxSize: 16 * 1024,
    onError: (c) => c.json({ error: "body too large" }, 413),
  }),
);

/* ------------------------------------------------------------------ *
 * Auth
 * ------------------------------------------------------------------ */

interface Session {
  device: DeviceRow;
  user: UserRow;
  team: TeamRow;
}

/**
 * Tidy a name someone typed, or fall back.
 *
 * Trimmed on both sides of the cut, not just before it: a 70-character
 * name sliced at 60 can land on a space, which is how a stored name ends
 * up with a trailing space that then shows in `assignedTo` and
 * `answeredBy` for good. The type check is here because a non-string
 * `name` in the body used to reach `.trim()` and answer 500.
 */
function cleanName(value: unknown, fallback: string): string {
  if (typeof value !== "string") return fallback;
  return value.trim().slice(0, 60).trim() || fallback;
}

/** Phone-side auth: device id in the path, secret in a header. */
function authDevice(c: Context): Session | null {
  const id = c.req.param("id");
  const provided = c.req.header("x-device-secret");
  if (!id || !provided) return null;

  const device = db
    .prepare(`SELECT * FROM devices WHERE id = ?`)
    .get(id) as DeviceRow | undefined;
  if (!device || !safeEqual(device.secret, provided)) return null;
  if (!device.user_id) return null;

  const user = db
    .prepare(`SELECT * FROM users WHERE id = ?`)
    .get(device.user_id) as UserRow | undefined;
  if (!user) return null;

  const team = db
    .prepare(`SELECT * FROM teams WHERE id = ?`)
    .get(user.team_id) as TeamRow | undefined;
  if (!team) return null;

  return { device, user, team };
}

/** Agent-side auth: the bearer token belongs to a team, not a device. */
function authTeam(c: Context): TeamRow | null {
  const header = c.req.header("authorization") ?? "";
  const token = header.startsWith("Bearer ") ? header.slice(7) : "";
  if (!token) return null;

  const team = db
    .prepare(`SELECT * FROM teams WHERE token = ?`)
    .get(token) as TeamRow | undefined;
  if (!team?.token) return null;

  return safeEqual(team.token, token) ? team : null;
}

const unauthorized = (c: Context) => c.json({ error: "unauthorized" }, 401);

/**
 * A code nobody else is already using.
 *
 * Both code spaces are small enough to collide eventually — 32^8 invite codes
 * and 32^6 live pairing codes — and a collision is not a cosmetic problem:
 * a duplicate invite code would join someone to an arbitrary one of the two
 * teams that share it, and a duplicate pairing code hits the primary key and
 * fails the request outright. Drawing again costs nothing.
 */
function unusedCode(length: number, taken: (code: string) => boolean): string {
  for (let attempt = 0; attempt < 12; attempt++) {
    const code = pairingCode(length);
    if (!taken(code)) return code;
  }
  // Astronomically unlikely; a longer code is still better than a wrong team.
  return pairingCode(length + 4);
}

const inviteCodeTaken = (code: string) =>
  Boolean(db.prepare(`SELECT 1 FROM teams WHERE invite_code = ?`).get(code));

const pairingCodeTaken = (code: string) =>
  Boolean(db.prepare(`SELECT 1 FROM pairing_codes WHERE code = ?`).get(code));

function tagsFor(userId: string): string[] {
  return (
    db
      .prepare(`SELECT tag FROM user_tags WHERE user_id = ? ORDER BY tag`)
      .all(userId) as { tag: string }[]
  ).map((r) => r.tag);
}

/** Wall-clock "HH:MM" where this person is, for the routing screen. */
function localTimeIn(timezone: string): string | null {
  try {
    return new Intl.DateTimeFormat("en-GB", {
      timeZone: timezone,
      hour: "2-digit",
      minute: "2-digit",
      hourCycle: "h23",
    }).format(new Date());
  } catch {
    return null;
  }
}

/** The shapes a JSON field is allowed to arrive in. */
type FieldShape = "string" | "string[]";

/**
 * Which of these fields are present but the wrong type.
 *
 * Handlers below read `body.thing?.trim()` straight off the parsed JSON.
 * A number has no `.trim`, so the handler threw and the caller got a
 * bare 500 — worst of all on `/api/questions`, the endpoint agents talk
 * to and the one least able to ask a human what it did wrong. Checking
 * the shape first turns that into a 400 naming the field.
 *
 * Absent and null are not errors: every one of these fields is optional,
 * and leaving one out has always meant "use the default".
 */
function badFields(body: unknown, shapes: Record<string, FieldShape>): string[] {
  const record = (body ?? {}) as Record<string, unknown>;
  const problems: string[] = [];

  for (const [field, shape] of Object.entries(shapes)) {
    const value = record[field];
    if (value === undefined || value === null) continue;

    const ok =
      shape === "string"
        ? typeof value === "string"
        : Array.isArray(value) && value.every((v) => typeof v === "string");

    if (!ok) {
      problems.push(
        `${field} must be ${shape === "string" ? "a string" : "an array of strings"}`,
      );
    }
  }

  return problems;
}

/**
 * Is this a timezone the runtime can actually read a clock in?
 *
 * Quiet hours are the only reason a zone is stored, and `isAwake` treats
 * one it cannot parse as awake, so that a bad value never silently stops
 * somebody being paged. The cost of that choice is that a typo makes a
 * person permanently on call: they look awake at every hour, routing
 * prefers awake people, so they are paged first — at three in the
 * morning included, with nothing anywhere saying why. The fix belongs
 * here at the gate rather than in `isAwake`: keep unreadable zones out
 * of the column, and that fallback stays the safety net it was meant to
 * be instead of a trap.
 */
function knownTimezone(zone: string): boolean {
  try {
    new Intl.DateTimeFormat("en-US", { timeZone: zone });
    return true;
  } catch {
    return false;
  }
}

/**
 * A short, stable stand-in for this request's bearer token.
 *
 * The limiter keeps its keys for the length of the window, and a bearer
 * token is a credential; a hash counts the same callers together without
 * holding the secret itself anywhere it could be printed by accident.
 */
function callerToken(c: Context): string {
  const header = c.req.header("authorization") ?? "";
  return createHash("sha256").update(header).digest("hex").slice(0, 16);
}

function userName(id: string | null): string | null {
  if (!id) return null;
  const row = db.prepare(`SELECT name FROM users WHERE id = ?`).get(id) as
    | { name: string }
    | undefined;
  return row?.name ?? null;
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
    tag: row.tag,
    assignedTo: userName(row.assigned_user_id),
    answeredBy: userName(row.answered_by_user_id),
    escalationStep: row.escalation_step,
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
 * Registration — a solo user is simply a team of one
 * ------------------------------------------------------------------ */

app.post(
  "/api/devices",
  // Makes a team, a user and a device, with nothing to prove first.
  rateLimit({
    bucket: "devices",
    perCaller: 20,
    global: 200,
    windowMs: 60 * 60 * 1000,
  }),
  async (c) => {
    type Body = { name?: string; inviteCode?: string; timezone?: string };
    // A body of literal `null` parses without error, so the catch below
    // never fires on it and every field read after this would throw. The
    // `??` is what turns that 500 into a plain account with a default
    // name, which is what a missing body already did.
    const body =
      (await c.req.json<Body>().catch(() => null)) ?? ({} as Body);

    const problems = badFields(body, {
      name: "string",
      inviteCode: "string",
      timezone: "string",
    });
    if (problems.length) return c.json({ error: problems.join("; ") }, 400);

    const now = Date.now();
    const deviceName = cleanName(body.name, "My phone");

    // Registration is the wrong moment to refuse somebody an account
    // over a timezone. A missing zone has always become UTC, which is
    // also the column's default, so an unreadable one becomes UTC too
    // and can be corrected in settings — unlike a zone nobody can read,
    // which would quietly put this person first in every route.
    const asked = cleanName(body.timezone, "UTC");
    const timezone = knownTimezone(asked) ? asked : "UTC";

    const invite = body.inviteCode?.trim().toUpperCase().replace(/[^A-Z0-9]/g, "");

    let team: TeamRow;

    if (invite) {
      const found = db
        .prepare(`SELECT * FROM teams WHERE invite_code = ?`)
        .get(invite) as TeamRow | undefined;
      if (!found) return c.json({ error: "unknown invite code" }, 404);
      team = found;
    } else {
      const teamId = uuid();
      db.prepare(
        `INSERT INTO teams (id, name, token, invite_code, created_at)
         VALUES (?, ?, NULL, ?, ?)`,
      ).run(teamId, "My team", unusedCode(8, inviteCodeTaken), now);
      team = db.prepare(`SELECT * FROM teams WHERE id = ?`).get(teamId) as TeamRow;
    }

    const userId = uuid();
    db.prepare(
      `INSERT INTO users (id, team_id, name, timezone, created_at)
       VALUES (?, ?, ?, ?, ?)`,
    ).run(userId, team.id, deviceName, timezone, now);

    const deviceId = uuid();
    const deviceSecret = secret();
    db.prepare(
      `INSERT INTO devices (id, secret, token, name, user_id, created_at)
       VALUES (?, ?, NULL, ?, ?, ?)`,
    ).run(deviceId, deviceSecret, deviceName, userId, now);

    return c.json(
      { deviceId, deviceSecret, name: deviceName, teamId: team.id },
      201,
    );
  },
);

app.get("/api/devices/:id", (c) => {
  const session = authDevice(c);
  if (!session) return unauthorized(c);

  const teammates = db
    .prepare(`SELECT COUNT(*) AS n FROM users WHERE team_id = ?`)
    .get(session.team.id) as { n: number };

  return c.json({
    deviceId: session.device.id,
    name: session.device.name,
    paired: Boolean(session.team.token),
    team: {
      id: session.team.id,
      name: session.team.name,
      inviteCode: session.team.invite_code,
      size: teammates.n,
    },
    user: {
      id: session.user.id,
      name: session.user.name,
      timezone: session.user.timezone,
      hoursStart: session.user.hours_start,
      hoursEnd: session.user.hours_end,
      tags: tagsFor(session.user.id),
    },
  });
});

/** Working hours, timezone and expertise tags — what routing runs on. */
app.patch("/api/devices/:id/profile", async (c) => {
  const session = authDevice(c);
  if (!session) return unauthorized(c);

  const body = await c.req
    .json<{
      name?: string;
      timezone?: string;
      hoursStart?: number;
      hoursEnd?: number;
      tags?: string[];
    }>()
    .catch(() => null);
  if (!body) return c.json({ error: "invalid body" }, 400);

  const problems = badFields(body, {
    name: "string",
    timezone: "string",
    tags: "string[]",
  });
  if (problems.length) return c.json({ error: problems.join("; ") }, 400);

  // Unlike registration, this is a person choosing their own zone. Say
  // so rather than quietly storing something else: this field is what
  // decides whether their phone is allowed to ring at three in the
  // morning, and a silent substitution is how they would find out the
  // hard way that it was never set.
  const timezone = cleanName(body.timezone, session.user.timezone);
  if (!knownTimezone(timezone)) {
    return c.json({ error: "timezone is not a zone this server can read" }, 400);
  }

  const hour = (value: unknown, fallback: number) => {
    const n = Number(value);
    return Number.isInteger(n) && n >= 0 && n <= 23 ? n : fallback;
  };

  db.prepare(
    `UPDATE users SET name = ?, timezone = ?, hours_start = ?, hours_end = ?
     WHERE id = ?`,
  ).run(
    cleanName(body.name, session.user.name),
    timezone,
    hour(body.hoursStart, session.user.hours_start),
    hour(body.hoursEnd, session.user.hours_end),
    session.user.id,
  );

  if (Array.isArray(body.tags)) {
    const tags = body.tags
      .filter((t) => typeof t === "string" && t.trim())
      .map((t) => t.trim().toLowerCase().slice(0, 40))
      .slice(0, 10);

    const replace = db.transaction(() => {
      db.prepare(`DELETE FROM user_tags WHERE user_id = ?`).run(session.user.id);
      const insert = db.prepare(
        `INSERT OR IGNORE INTO user_tags (user_id, tag) VALUES (?, ?)`,
      );
      for (const tag of tags) insert.run(session.user.id, tag);
    });
    replace();
  }

  return c.json({ ok: true, tags: tagsFor(session.user.id) });
});

/** Native iOS registers its APNs device token here. */
/**
 * Delete the account behind this device.
 *
 * Apple requires this of anything that creates an account (5.1.1(v)), and it
 * has to mean it: the person's name, their phone, their push tokens, their
 * pairing codes and their routing settings all go.
 *
 * What survives is the team's record of what was decided. `answered_by_user_id`
 * carries no foreign key, so removing the user leaves the id pointing at
 * nothing and `userName()` resolves it to null. The question, the answer and
 * the time it took remain; the name does not. That is deliberate — the
 * history of what agents were told is half of what this product is, and one
 * person leaving should not rewrite what the team decided.
 *
 * When the last member leaves, the team goes with them, and its questions by
 * cascade. Nobody is left who could read them, and a team with a live agent
 * token and no members to answer is worse than no team at all.
 */
app.delete("/api/devices/:id", (c) => {
  const session = authDevice(c);
  if (!session) return unauthorized(c);

  const { id: teamId } = session.team;
  const { id: userId } = session.user;

  const teamDeleted = db.transaction(() => {
    // Anything still waiting on this person can never be answered now. Expire
    // it rather than leave it pending against somebody who no longer exists.
    db.prepare(
      `UPDATE questions SET status = 'expired'
        WHERE status = 'pending' AND assigned_user_id = ?`,
    ).run(userId);

    // Every question froze a copy of the route into `route_plan` when it
    // was asked, names included. Dropping the users row does not touch
    // that copy, so without this the name would stay on disk in every
    // question this person was ever a stop on. The read path already
    // prefers the live row, but "your name is removed" should be true of
    // the database and not merely of the API's answers.
    const planned = db
      .prepare(
        `SELECT id, route_plan FROM questions
          WHERE team_id = ? AND route_plan IS NOT NULL AND route_plan LIKE ?`,
      )
      .all(teamId, `%${userId}%`) as { id: string; route_plan: string }[];

    const rewrite = db.prepare(`UPDATE questions SET route_plan = ? WHERE id = ?`);
    for (const question of planned) {
      try {
        const plan = JSON.parse(question.route_plan) as {
          userId?: string;
          name?: string;
        }[];
        if (!Array.isArray(plan)) continue;
        let touched = false;
        for (const stop of plan) {
          if (stop?.userId === userId && stop.name !== FORMER_MEMBER) {
            stop.name = FORMER_MEMBER;
            touched = true;
          }
        }
        if (touched) rewrite.run(JSON.stringify(plan), question.id);
      } catch {
        // A plan we cannot parse is a plan we must not rewrite blindly.
        // Leaving it is the lesser harm: the read path still shows
        // "Former teammate", so nothing leaks through the API.
      }
    }

    // Cascades to user_tags, and to this user's devices — and through those to
    // apns_tokens, push_subscriptions and pairing_codes. Questions keep their
    // row and lose only their device pointer, which is provenance.
    db.prepare(`DELETE FROM users WHERE id = ?`).run(userId);

    const remaining = db
      .prepare(`SELECT COUNT(*) AS n FROM users WHERE team_id = ?`)
      .get(teamId) as { n: number };

    if (remaining.n > 0) return false;

    db.prepare(`DELETE FROM teams WHERE id = ?`).run(teamId);
    return true;
  })();

  return c.json({ deleted: true, teamDeleted });
});

app.post("/api/devices/:id/apns-token", async (c) => {
  const session = authDevice(c);
  if (!session) return unauthorized(c);

  const body = await c.req
    .json<{ token?: string; environment?: string }>()
    .catch(() => null);

  const problems = badFields(body, { token: "string", environment: "string" });
  if (problems.length) return c.json({ error: problems.join("; ") }, 400);

  const token = body?.token?.trim();
  // APNs tokens are lowercase hex; reject anything else rather than storing
  // junk that will only fail at send time.
  if (!token || !/^[0-9a-f]{64,200}$/i.test(token)) {
    return c.json({ error: "invalid device token" }, 400);
  }

  const environment = body?.environment === "production" ? "production" : "sandbox";

  db.prepare(
    `INSERT INTO apns_tokens (token, device_id, environment, created_at)
     VALUES (?, ?, ?, ?)
     ON CONFLICT(token) DO UPDATE SET
       device_id   = excluded.device_id,
       environment = excluded.environment`,
  ).run(token.toLowerCase(), session.device.id, environment, Date.now());

  return c.json({ ok: true });
});

app.post("/api/devices/:id/subscription", async (c) => {
  const session = authDevice(c);
  if (!session) return unauthorized(c);

  const sub = await c.req
    .json<{ endpoint?: string; keys?: { p256dh?: string; auth?: string } }>()
    .catch(() => null);

  if (
    typeof sub?.endpoint !== "string" ||
    typeof sub.keys?.p256dh !== "string" ||
    typeof sub.keys.auth !== "string"
  ) {
    return c.json({ error: "invalid subscription" }, 400);
  }

  // push.ts later sends a request to whatever is stored here, so this
  // field chooses a host the server will call. Unchecked, anyone with an
  // account could aim it anywhere reachable from the container and use
  // the server to knock on doors on their behalf. Require HTTPS, and cap
  // the lengths: these are the only strings the API stored uncapped.
  let endpoint: URL;
  try {
    endpoint = new URL(sub.endpoint);
  } catch {
    return c.json({ error: "invalid subscription" }, 400);
  }
  if (endpoint.protocol !== "https:" || sub.endpoint.length > 500) {
    return c.json({ error: "invalid subscription" }, 400);
  }
  if (sub.keys.p256dh.length > 200 || sub.keys.auth.length > 200) {
    return c.json({ error: "invalid subscription" }, 400);
  }

  db.prepare(
    `INSERT INTO push_subscriptions (endpoint, device_id, p256dh, auth, created_at)
     VALUES (?, ?, ?, ?, ?)
     ON CONFLICT(endpoint) DO UPDATE SET
       device_id = excluded.device_id,
       p256dh    = excluded.p256dh,
       auth      = excluded.auth`,
  ).run(sub.endpoint, session.device.id, sub.keys.p256dh, sub.keys.auth, Date.now());

  return c.json({ ok: true });
});

app.post("/api/devices/:id/pairing-code", (c) => {
  const session = authDevice(c);
  if (!session) return unauthorized(c);

  db.prepare(
    `DELETE FROM pairing_codes WHERE device_id = ? AND claimed_at IS NULL`,
  ).run(session.device.id);

  // Expired codes are nobody's: clear them out so the live space stays small
  // and a long-lived server doesn't slowly fill up with dead rows.
  db.prepare(`DELETE FROM pairing_codes WHERE expires_at < ?`).run(
    Date.now() - PAIRING_TTL_MS,
  );

  const code = unusedCode(6, pairingCodeTaken);
  const expiresAt = Date.now() + PAIRING_TTL_MS;

  db.prepare(
    `INSERT INTO pairing_codes (code, device_id, expires_at) VALUES (?, ?, ?)`,
  ).run(code, session.device.id, expiresAt);

  return c.json({
    code,
    expiresAt,
    pairCommand: process.env.PAGER_PAIR_CMD ?? "npx agent-nudge",
  });
});

/** The inbox holds only what is currently routed to you. */
app.get("/api/devices/:id/questions", (c) => {
  const session = authDevice(c);
  if (!session) return unauthorized(c);

  sweepExpired();

  const rows = db
    .prepare(
      `SELECT * FROM questions
       WHERE team_id = ? AND status = 'pending' AND assigned_user_id = ?
       ORDER BY created_at ASC`,
    )
    .all(session.team.id, session.user.id) as QuestionRow[];

  return c.json({ questions: rows.map(toPublicQuestion) });
});

app.post("/api/devices/:id/questions/:qid/answer", async (c) => {
  const session = authDevice(c);
  if (!session) return unauthorized(c);

  const qid = c.req.param("qid");
  const body = await c.req.json<{ answer?: string }>().catch(() => null);

  const problems = badFields(body, { answer: "string" });
  if (problems.length) return c.json({ error: problems.join("; ") }, 400);

  const answer = body?.answer?.trim();
  if (!answer) return c.json({ error: "answer required" }, 400);

  const row = db
    .prepare(`SELECT * FROM questions WHERE id = ? AND team_id = ?`)
    .get(qid, session.team.id) as QuestionRow | undefined;

  if (!row) return c.json({ error: "not found" }, 404);
  if (row.status !== "pending") {
    return c.json({ error: `already ${row.status}`, status: row.status }, 409);
  }
  // Routing is only meaningful if it's enforced — the question has moved on.
  if (row.assigned_user_id !== session.user.id) {
    return c.json({ error: "not assigned to you" }, 403);
  }

  db.prepare(
    `UPDATE questions
       SET status = 'answered', answer = ?, answered_at = ?, answered_by_user_id = ?
     WHERE id = ? AND status = 'pending'`,
  ).run(answer.slice(0, MAX_QUESTION_LEN), Date.now(), session.user.id, qid);

  signal(qid);
  return c.json({ ok: true });
});

/** Who has been asked about one question, in order, with where it stands. */
app.get("/api/devices/:id/questions/:qid/route", (c) => {
  const session = authDevice(c);
  if (!session) return unauthorized(c);

  const row = db
    .prepare(`SELECT * FROM questions WHERE id = ? AND team_id = ?`)
    .get(c.req.param("qid"), session.team.id) as QuestionRow | undefined;
  if (!row) return c.json({ error: "not found" }, 404);

  const plan = row.route_plan
    ? (JSON.parse(row.route_plan) as {
        userId: string;
        name: string;
        tier: string;
        awake: boolean;
        hasTag: boolean;
      }[])
    : [];

  const now = Date.now();
  const stops = plan.map((candidate, index) => {
    const user = db
      .prepare(`SELECT * FROM users WHERE id = ?`)
      .get(candidate.userId) as UserRow | undefined;

    // Recompute availability at read time: the route was frozen when the
    // question was created, but people wake up while it is still open.
    const awakeNow = user ? isAwake(user) : candidate.awake;

    let state: "asked" | "current" | "waiting" | "answered";
    if (row.answered_by_user_id === candidate.userId) state = "answered";
    else if (row.status !== "pending") state = index <= row.escalation_step ? "asked" : "waiting";
    else if (index < row.escalation_step) state = "asked";
    else if (index === row.escalation_step) state = "current";
    else state = "waiting";

    return {
      position: index + 1,
      userId: candidate.userId,
      // The live row, not the copy frozen into route_plan when the
      // question was asked. Deleting an account promises the name comes
      // off the answers; reading the frozen copy handed it straight back
      // out, so the promise held everywhere except here.
      name: user?.name ?? FORMER_MEMBER,
      tier: candidate.tier,
      hasTag: candidate.hasTag,
      awake: awakeNow,
      timezone: user?.timezone ?? "UTC",
      localTime: user ? localTimeIn(user.timezone) : null,
      state,
    };
  });

  return c.json({
    question: toPublicQuestion(row),
    askedAt: row.created_at,
    escalatedAt: row.escalated_at,
    expiresAt: row.expires_at,
    now,
    stops,
  });
});

/** Everything this team has answered, newest first — the audit trail. */
app.get("/api/devices/:id/history", (c) => {
  const session = authDevice(c);
  if (!session) return unauthorized(c);

  const limit = Math.min(Math.max(Number(c.req.query("limit")) || 50, 1), 200);
  const tag = c.req.query("tag");
  const mine = c.req.query("mine") === "1";

  const filters: string[] = [`team_id = ?`, `status = 'answered'`];
  const args: unknown[] = [session.team.id];
  if (tag) {
    filters.push(`tag = ?`);
    args.push(tag.toLowerCase());
  }
  if (mine) {
    filters.push(`answered_by_user_id = ?`);
    args.push(session.user.id);
  }

  const rows = db
    .prepare(
      `SELECT * FROM questions WHERE ${filters.join(" AND ")}
       ORDER BY answered_at DESC LIMIT ?`,
    )
    .all(...args, limit) as QuestionRow[];

  const entries = rows.map((row) => ({
    id: row.id,
    question: row.question,
    answer: row.answer,
    agent: row.agent,
    tag: row.tag,
    answeredBy: userName(row.answered_by_user_id),
    answeredAt: row.answered_at,
    /** Seconds from the agent asking to a human answering. */
    tookSeconds: row.answered_at
      ? Math.max(0, Math.round((row.answered_at - row.created_at) / 1000))
      : null,
  }));

  const times = entries
    .map((e) => e.tookSeconds)
    .filter((t): t is number => t !== null)
    .sort((a, b) => a - b);

  const tags = (
    db
      .prepare(
        `SELECT DISTINCT tag FROM questions
         WHERE team_id = ? AND tag IS NOT NULL ORDER BY tag`,
      )
      .all(session.team.id) as { tag: string }[]
  ).map((r) => r.tag);

  return c.json({
    entries,
    tags,
    medianSeconds: times.length ? times[Math.floor(times.length / 2)] : null,
  });
});

/* ------------------------------------------------------------------ *
 * Pairing — binds the agent token to the team
 * ------------------------------------------------------------------ */

app.post(
  "/api/pair",
  // Hands back the team's agent token to anyone holding a live code, so
  // this is the one worth grinding at. Codes are six characters and last
  // ten minutes; a ceiling turns guessing from slow into hopeless.
  rateLimit({
    bucket: "pair",
    perCaller: 10,
    global: 100,
    windowMs: 10 * 60 * 1000,
  }),
  async (c) => {
    const body = await c.req.json<{ code?: string }>().catch(() => null);

    const problems = badFields(body, { code: "string" });
    if (problems.length) return c.json({ error: problems.join("; ") }, 400);

    const code = body?.code?.trim().toUpperCase().replace(/[^A-Z0-9]/g, "");
    if (!code) return c.json({ error: "code required" }, 400);

    const row = db.prepare(`SELECT * FROM pairing_codes WHERE code = ?`).get(code) as
      | { code: string; device_id: string; expires_at: number; claimed_at: number | null }
      | undefined;

    if (!row || row.claimed_at || row.expires_at < Date.now()) {
      return c.json({ error: "invalid or expired code" }, 400);
    }

    const device = db
      .prepare(`SELECT * FROM devices WHERE id = ?`)
      .get(row.device_id) as DeviceRow | undefined;
    const user = device?.user_id
      ? (db.prepare(`SELECT * FROM users WHERE id = ?`).get(device.user_id) as
          | UserRow
          | undefined)
      : undefined;
    if (!user) return c.json({ error: "device has no owner" }, 400);

    const existing = db
      .prepare(`SELECT token FROM teams WHERE id = ?`)
      .get(user.team_id) as { token: string | null };

    // Reuse the team's token so a second agent joins the team rather than
    // silently locking the first one out.
    const token = existing.token ?? apiToken();

    const claim = db.transaction(() => {
      db.prepare(`UPDATE pairing_codes SET claimed_at = ? WHERE code = ?`).run(
        Date.now(),
        code,
      );
      db.prepare(`UPDATE teams SET token = ? WHERE id = ?`).run(token, user.team_id);
    });
    claim();

    return c.json({ token, deviceId: row.device_id, teamId: user.team_id });
  },
);

/* ------------------------------------------------------------------ *
 * Questions (agent side)
 * ------------------------------------------------------------------ */

app.post(
  "/api/questions",
  // Asking is the thing that makes a phone buzz, so a token with no
  // ceiling on it is a way to buzz somebody's phone until they turn the
  // phone off. Counted per token rather than per address: an agent runs
  // wherever it happens to run, and several agents share one token.
  // Sixty in ten minutes is far more than a person can answer and far
  // less than a loop.
  rateLimit({
    bucket: "questions",
    perCaller: 60,
    global: 600,
    windowMs: 10 * 60 * 1000,
    keyBy: callerToken,
  }),
  async (c) => {
    const team = authTeam(c);
    if (!team) return unauthorized(c);

    const body = await c.req
      .json<{
        question?: string;
        options?: string[];
        agent?: string;
        context?: string;
        tag?: string;
        timeoutSeconds?: number;
      }>()
      .catch(() => null);

    const problems = badFields(body, {
      question: "string",
      options: "string[]",
      agent: "string",
      context: "string",
      tag: "string",
    });
    if (problems.length) return c.json({ error: problems.join("; ") }, 400);

    const question = body?.question?.trim();
    if (!question) return c.json({ error: "question required" }, 400);

    const timeoutSeconds = Math.min(
      Math.max(Number(body?.timeoutSeconds) || DEFAULT_TIMEOUT_S, 30),
      MAX_TIMEOUT_S,
    );

    // Questions are team-scoped now; the device column records which phone's
    // pairing created the agent token, for provenance only.
    const anyDevice = db
      .prepare(
        `SELECT d.id FROM devices d
         JOIN users u ON u.id = d.user_id
         WHERE u.team_id = ? LIMIT 1`,
      )
      .get(team.id) as { id: string } | undefined;
    if (!anyDevice) return c.json({ error: "team has no devices" }, 400);

    const { id, delivered, route } = await createQuestion(team, anyDevice.id, {
      question,
      options: body?.options,
      context: body?.context,
      agent: body?.agent,
      tag: body?.tag,
      timeoutSeconds,
    });

    return c.json(
      {
        id,
        delivered,
        expiresAt: Date.now() + timeoutSeconds * 1000,
        routedTo: route[0]?.name ?? null,
        routeLength: route.length,
      },
      201,
    );
  },
);

app.get("/api/questions/:id/wait", async (c) => {
  const team = authTeam(c);
  if (!team) return unauthorized(c);

  const id = c.req.param("id");
  const read = () =>
    db
      .prepare(`SELECT * FROM questions WHERE id = ? AND team_id = ?`)
      .get(id, team.id) as QuestionRow | undefined;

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
  const team = authTeam(c);
  if (!team) return unauthorized(c);

  const id = c.req.param("id");
  db.prepare(
    `UPDATE questions SET status = 'cancelled'
     WHERE id = ? AND team_id = ? AND status = 'pending'`,
  ).run(id, team.id);

  signal(id);
  return c.json({ ok: true });
});

/** Who would a question with this tag reach, and in what order. */
app.get("/api/teams/route-preview", (c) => {
  const team = authTeam(c);
  if (!team) return unauthorized(c);

  const tag = c.req.query("tag") ?? null;
  return c.json({ tag, route: buildRoute(team.id, tag) });
});

/* ------------------------------------------------------------------ *
 * The site
 * ------------------------------------------------------------------ */

/* This used to serve `web/`, the pre-rebrand PWA: a second, parallel client
 * that could create teams and pair agents against this same API, keeping its
 * own credentials in IndexedDB, dressed in the dark-and-amber design the app
 * stopped using. Anyone who found the domain met that instead of Nudge — and
 * anyone reviewing the iPhone app who followed a link here would have been
 * looking at a different product.
 *
 * So the root is a page about Nudge now. The PWA's files are still in `web/`,
 * unserved: deleting a working client is a decision for later, and pointing
 * this back at it is one line. */
const siteDir = resolve(fileURLToPath(new URL("../../site", import.meta.url)));
const siteRoot = relative(process.cwd(), siteDir) || ".";

// A client that got an API path slightly wrong used to receive 200 and a page
// of HTML, and reported it as "couldn't read the server's response" rather
// than "no such endpoint".
app.all("/api/*", (c) => c.json({ error: "not found" }, 404));

app.use("/*", serveStatic({ root: siteRoot }));

/* No catch-all rewrite to index.html: the site is one page, so a wrong path is
 * a wrong path and should say so rather than quietly serving the front page. */
app.notFound((c) => c.text("Not found\n", 404));

setInterval(sweepExpired, 60_000).unref();
setInterval(sweepRateLimits, 60_000).unref();
setInterval(() => {
  escalateDue().catch((err) => console.error("[escalate]", err));
}, 15_000).unref();

serve({ fetch: app.fetch, port: PORT }, (info) => {
  console.log(`[nudge] listening on port ${info.port}`);
});
