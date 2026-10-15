import Database from "better-sqlite3";
import { mkdirSync } from "node:fs";
import { dirname, resolve } from "node:path";

const DB_PATH = process.env.PAGER_DB ?? resolve(process.cwd(), "data/pager.db");

mkdirSync(dirname(DB_PATH), { recursive: true });

export const db = new Database(DB_PATH);
db.pragma("journal_mode = WAL");
db.pragma("foreign_keys = ON");

db.exec(`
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

  CREATE TABLE IF NOT EXISTS pairing_codes (
    code         TEXT PRIMARY KEY,
    device_id    TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    expires_at   INTEGER NOT NULL,
    claimed_at   INTEGER
  );

  CREATE TABLE IF NOT EXISTS questions (
    id           TEXT PRIMARY KEY,
    device_id    TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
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
`);

export interface DeviceRow {
  id: string;
  secret: string;
  token: string | null;
  name: string;
  created_at: number;
}

export interface QuestionRow {
  id: string;
  device_id: string;
  agent: string;
  context: string | null;
  question: string;
  options: string;
  allow_text: number;
  status: "pending" | "answered" | "expired" | "cancelled";
  answer: string | null;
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
