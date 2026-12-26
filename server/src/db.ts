import Database from "better-sqlite3";
import { mkdirSync } from "node:fs";
import { dirname, resolve } from "node:path";

const DB_PATH = process.env.PAGER_DB ?? resolve(process.cwd(), "data/pager.db");

mkdirSync(dirname(DB_PATH), { recursive: true });

export const db = new Database(DB_PATH);
db.pragma("journal_mode = WAL");
db.pragma("foreign_keys = ON");

db.exec(`
  CREATE TABLE IF NOT EXISTS teams (
    id           TEXT PRIMARY KEY,
    name         TEXT NOT NULL DEFAULT 'My team',
    token        TEXT,
    invite_code  TEXT,
    created_at   INTEGER NOT NULL
  );

  CREATE TABLE IF NOT EXISTS users (
    id             TEXT PRIMARY KEY,
    team_id        TEXT NOT NULL REFERENCES teams(id) ON DELETE CASCADE,
    name           TEXT NOT NULL DEFAULT 'Teammate',
    timezone       TEXT NOT NULL DEFAULT 'UTC',
    hours_start    INTEGER NOT NULL DEFAULT 9,
    hours_end      INTEGER NOT NULL DEFAULT 22,
    last_paged_at  INTEGER NOT NULL DEFAULT 0,
    created_at     INTEGER NOT NULL
  );

  CREATE TABLE IF NOT EXISTS user_tags (
    user_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    tag          TEXT NOT NULL,
    PRIMARY KEY (user_id, tag)
  );

  CREATE TABLE IF NOT EXISTS devices (
    id           TEXT PRIMARY KEY,
    secret       TEXT NOT NULL,
    token        TEXT,
    name         TEXT NOT NULL DEFAULT 'My phone',
    created_at   INTEGER NOT NULL
  );

  CREATE TABLE IF NOT EXISTS push_subscriptions (
    endpoint     TEXT PRIMARY KEY,
    device_id    TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    p256dh       TEXT NOT NULL,
    auth         TEXT NOT NULL,
    created_at   INTEGER NOT NULL
  );

  CREATE TABLE IF NOT EXISTS apns_tokens (
    token        TEXT PRIMARY KEY,
    device_id    TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    environment  TEXT NOT NULL DEFAULT 'sandbox',
    created_at   INTEGER NOT NULL
  );

  CREATE TABLE IF NOT EXISTS pairing_codes (
    code         TEXT PRIMARY KEY,
    device_id    TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    expires_at   INTEGER NOT NULL,
    claimed_at   INTEGER
  );

  CREATE TABLE IF NOT EXISTS questions (
    id           TEXT PRIMARY KEY,
    -- Nullable, and SET NULL rather than CASCADE: this is provenance, not
    -- ownership. Every read of a question is by team_id, and deleting an
    -- account must not erase the team's record of what was decided. The
    -- migration below brings older databases to the same shape.
    device_id    TEXT REFERENCES devices(id) ON DELETE SET NULL,
    agent        TEXT NOT NULL DEFAULT 'agent',
    context      TEXT,
    question     TEXT NOT NULL,
    options      TEXT NOT NULL,
    allow_text   INTEGER NOT NULL DEFAULT 1,
    status       TEXT NOT NULL DEFAULT 'pending',
    answer       TEXT,
    created_at   INTEGER NOT NULL,
    expires_at   INTEGER NOT NULL,
    answered_at  INTEGER
  );

  CREATE INDEX IF NOT EXISTS idx_questions_device_status
    ON questions(device_id, status);
  CREATE INDEX IF NOT EXISTS idx_subs_device ON push_subscriptions(device_id);
  CREATE INDEX IF NOT EXISTS idx_apns_device ON apns_tokens(device_id);
`);

/* ------------------------------------------------------------------ *
 * Migration to team routing
 *
 * The single-user build made a *device* the unit of identity. Teams need a
 * person, so devices now hang off users and users off teams. Columns are
 * added in place rather than rebuilt so an existing database survives.
 * ------------------------------------------------------------------ */

function addColumn(table: string, column: string, definition: string): void {
  const columns = db.prepare(`PRAGMA table_info(${table})`).all() as {
    name: string;
  }[];
  if (columns.some((c) => c.name === column)) return;
  db.exec(`ALTER TABLE ${table} ADD COLUMN ${column} ${definition}`);
}

addColumn("devices", "user_id", "TEXT REFERENCES users(id) ON DELETE CASCADE");
addColumn("questions", "team_id", "TEXT REFERENCES teams(id) ON DELETE CASCADE");
addColumn("questions", "tag", "TEXT");
addColumn("questions", "assigned_user_id", "TEXT");
addColumn("questions", "answered_by_user_id", "TEXT");
addColumn("questions", "escalation_step", "INTEGER NOT NULL DEFAULT 0");
addColumn("questions", "escalated_at", "INTEGER NOT NULL DEFAULT 0");
addColumn("questions", "route_plan", "TEXT");

db.exec(`
  CREATE INDEX IF NOT EXISTS idx_questions_team_status
    ON questions(team_id, status);
  CREATE INDEX IF NOT EXISTS idx_users_team ON users(team_id);
  CREATE INDEX IF NOT EXISTS idx_devices_user ON devices(user_id);
`);

/* ------------------------------------------------------------------ *
 * Keep the record when a phone goes away
 *
 * `questions.device_id` was declared ON DELETE CASCADE back when a device
 * was the unit of identity. It is provenance now — every read of a question
 * is by `team_id`, never by device — but the cascade still meant that
 * removing a device destroyed every question it had created.
 *
 * Account deletion has to remove the person without erasing the team's
 * record of what was decided, so the constraint becomes ON DELETE SET NULL.
 * SQLite cannot alter a foreign key in place, so the table is rebuilt once,
 * guarded by reading the live constraint rather than a version number.
 * ------------------------------------------------------------------ */

interface ForeignKeyRow {
  from: string;
  on_delete: string;
}

const questionFks = db
  .prepare(`PRAGMA foreign_key_list(questions)`)
  .all() as ForeignKeyRow[];

if (questionFks.some((fk) => fk.from === "device_id" && fk.on_delete === "CASCADE")) {
  const columns = (
    db.prepare(`PRAGMA table_info(questions)`).all() as { name: string }[]
  ).map((c) => c.name);
  const columnList = columns.join(", ");

  // Foreign keys must be off for the swap, and that cannot happen inside a
  // transaction — so the pragma brackets it rather than sitting within.
  db.pragma("foreign_keys = OFF");
  try {
    db.exec(`
      BEGIN;

      CREATE TABLE questions_rebuilt (
        id                   TEXT PRIMARY KEY,
        device_id            TEXT REFERENCES devices(id) ON DELETE SET NULL,
        agent                TEXT NOT NULL DEFAULT 'agent',
        context              TEXT,
        question             TEXT NOT NULL,
        options              TEXT NOT NULL,
        allow_text           INTEGER NOT NULL DEFAULT 1,
        status               TEXT NOT NULL DEFAULT 'pending',
        answer               TEXT,
        created_at           INTEGER NOT NULL,
        expires_at           INTEGER NOT NULL,
        answered_at          INTEGER,
        team_id              TEXT REFERENCES teams(id) ON DELETE CASCADE,
        tag                  TEXT,
        assigned_user_id     TEXT,
        answered_by_user_id  TEXT,
        escalation_step      INTEGER NOT NULL DEFAULT 0,
        escalated_at         INTEGER NOT NULL DEFAULT 0,
        route_plan           TEXT
      );

      INSERT INTO questions_rebuilt (${columnList})
        SELECT ${columnList} FROM questions;

      DROP TABLE questions;
      ALTER TABLE questions_rebuilt RENAME TO questions;

      CREATE INDEX idx_questions_device_status ON questions(device_id, status);
      CREATE INDEX idx_questions_team_status ON questions(team_id, status);

      COMMIT;
    `);
  } catch (error) {
    db.exec("ROLLBACK");
    throw error;
  } finally {
    db.pragma("foreign_keys = ON");
  }
}

/* ------------------------------------------------------------------ *
 * Repair: names stored before they were trimmed on the way in.
 *
 * The write paths trim now, but rows saved before that still carry the
 * padding, and a padded name is not a cosmetic problem: it is handed out
 * in `assignedTo` and `answeredBy`, so it reaches every agent that asks
 * who answered. SQLite's one-argument trim() only strips spaces, hence
 * the explicit character list — space, tab, newline, carriage return and
 * a non-breaking space, which is what a phone keyboard can produce.
 *
 * Both statements are no-ops once clean, so this runs on every boot
 * rather than needing a flag to remember it happened.
 * ------------------------------------------------------------------ */

const PAD = "char(32,9,10,13,160)";
for (const table of ["users", "devices"]) {
  db.prepare(
    `UPDATE ${table} SET name = trim(name, ${PAD})
      WHERE name <> trim(name, ${PAD})`,
  ).run();
}

export interface TeamRow {
  id: string;
  name: string;
  token: string | null;
  invite_code: string | null;
  created_at: number;
}

export interface UserRow {
  id: string;
  team_id: string;
  name: string;
  timezone: string;
  hours_start: number;
  hours_end: number;
  last_paged_at: number;
  created_at: number;
}

export interface DeviceRow {
  id: string;
  secret: string;
  token: string | null;
  name: string;
  user_id: string | null;
  created_at: number;
}

export interface QuestionRow {
  id: string;
  device_id: string;
  team_id: string | null;
  agent: string;
  context: string | null;
  question: string;
  options: string;
  allow_text: number;
  status: "pending" | "answered" | "expired" | "cancelled";
  answer: string | null;
  tag: string | null;
  assigned_user_id: string | null;
  answered_by_user_id: string | null;
  escalation_step: number;
  escalated_at: number;
  route_plan: string | null;
  created_at: number;
  expires_at: number;
  answered_at: number | null;
}

/** Flip any pending question past its deadline to `expired`. */
export function sweepExpired(): void {
  db.prepare(
    `UPDATE questions SET status = 'expired'
     WHERE status = 'pending' AND expires_at <= ?`,
  ).run(Date.now());
}
