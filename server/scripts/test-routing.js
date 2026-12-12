#!/usr/bin/env node
/* Unit tests for the routing engine against a throwaway database. */
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

process.env.PAGER_DB = join(mkdtempSync(join(tmpdir(), "pager-route-")), "t.db");

const { db } = await import("../dist/db.js");
const { buildRoute, isAwake, markPaged } = await import("../dist/routing.js");

let failures = 0;
const check = (label, ok, detail = "") => {
  console.log(`${ok ? "  ok  " : " FAIL "} ${label}${detail ? ` — ${detail}` : ""}`);
  if (!ok) failures++;
};

const TEAM = "team-1";
db.prepare(`INSERT INTO teams (id, name, created_at) VALUES (?, 'Test', ?)`)
  .run(TEAM, Date.now());

function addUser(id, name, tz, start, end, tags = []) {
  db.prepare(
    `INSERT INTO users (id, team_id, name, timezone, hours_start, hours_end, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?)`,
  ).run(id, TEAM, name, tz, start, end, Date.now());
  for (const tag of tags) {
    db.prepare(`INSERT INTO user_tags (user_id, tag) VALUES (?, ?)`).run(id, tag);
  }
}

// 12:00 UTC. Kolkata = 17:30 (awake), Los_Angeles = 05:00 (asleep),
// Tokyo = 21:00 (awake), Berlin = 14:00 (awake).
const NOON_UTC = new Date("2026-10-16T12:00:00Z");

addUser("priya", "Priya", "America/Los_Angeles", 9, 18, ["security"]); // 05:00 asleep
addUser("sam", "Sam", "Asia/Kolkata", 9, 22, ["security"]);            // 17:30 awake
addUser("alex", "Alex", "Europe/Berlin", 9, 18, ["tech"]);             // 14:00 awake
addUser("jordan", "Jordan", "America/Los_Angeles", 9, 18, []);         // 05:00 asleep

/* --- availability --- */
const users = Object.fromEntries(
  db.prepare(`SELECT * FROM users`).all().map((u) => [u.id, u]),
);
check("awake inside working hours", isAwake(users.sam, NOON_UTC) === true);
check("asleep outside working hours", isAwake(users.priya, NOON_UTC) === false);

/* --- the user's own scenario: a security question --- */
const sec = buildRoute(TEAM, "security", NOON_UTC);
check(
  "security goes to the awake security person first",
  sec[0].userId === "sam",
  sec[0]?.name,
);
check(
  "then the sleeping security person, ahead of awake non-experts",
  sec[1].userId === "priya",
  sec[1]?.name,
);
check(
  "then an awake non-expert",
  sec[2].userId === "alex",
  sec[2]?.name,
);
check("then everyone else", sec[3].userId === "jordan", sec[3]?.name);
check("roster covers the whole team exactly once",
  sec.length === 4 && new Set(sec.map((c) => c.userId)).size === 4);

/* --- a tech question reorders the same people --- */
const tech = buildRoute(TEAM, "tech", NOON_UTC);
check("tech routes to the awake tech person", tech[0].userId === "alex", tech[0]?.name);
check("awake non-expert outranks sleeping non-expert",
  tech[1].userId === "sam", tech[1]?.name);

/* --- untagged question falls back to pure availability --- */
const any = buildRoute(TEAM, null, NOON_UTC);
check("untagged question prefers awake people",
  any.slice(0, 2).every((c) => c.awake) && !any[3].awake,
  any.map((c) => c.name).join(" > "));

/* --- least-recently-paged breaks ties --- */
markPaged("alex", Date.now());           // Alex just got bothered
const afterPaging = buildRoute(TEAM, null, NOON_UTC);
check("recently paged person drops behind their equals",
  afterPaging.findIndex((c) => c.userId === "alex") >
    afterPaging.findIndex((c) => c.userId === "sam"),
  afterPaging.map((c) => c.name).join(" > "));

/* --- overnight shift wraps past midnight --- */
addUser("nox", "Nox", "UTC", 22, 6, ["security"]);
const nightOwl = db.prepare(`SELECT * FROM users WHERE id = 'nox'`).get();
check("overnight shift awake at 02:00",
  isAwake(nightOwl, new Date("2026-10-16T02:00:00Z")) === true);
check("overnight shift asleep at 12:00",
  isAwake(nightOwl, NOON_UTC) === false);
check("overnight shift awake at 23:00",
  isAwake(nightOwl, new Date("2026-10-16T23:00:00Z")) === true);

/* --- degenerate configs --- */
addUser("always", "Always", "UTC", 0, 0, []);
const alwaysOn = db.prepare(`SELECT * FROM users WHERE id = 'always'`).get();
check("start == end means always on call", isAwake(alwaysOn, NOON_UTC) === true);

addUser("broken", "Broken", "Not/AZone", 9, 18, []);
const broken = db.prepare(`SELECT * FROM users WHERE id = 'broken'`).get();
check("unusable timezone is treated as available, not dropped",
  isAwake(broken, NOON_UTC) === true);

/* --- a tag nobody owns degrades to availability, not an empty route --- */
const orphan = buildRoute(TEAM, "legal", NOON_UTC);
check("unknown tag still returns the full team",
  orphan.length === 7 && orphan.every((c) => !c.hasTag));
check("unknown tag still prefers awake people", orphan[0].awake === true);

/* --- notification categories are a contract with two files in the app --- */
const { apnsCategory } = await import("../dist/dispatch.js");

// These four strings must appear in PushService.registerCategories and in
// NudgeContent/Info.plist's UNNotificationExtensionCategory. A category
// neither knows arrives as a bare banner with nothing to tap.
check("no options maps to the no-options category",
  apnsCategory(0) === "PAGER_QUESTION", apnsCategory(0));
check("one option", apnsCategory(1) === "PAGER_1");
check("two options", apnsCategory(2) === "PAGER_2");
check("more than two options still uses a registered category",
  apnsCategory(4) === "PAGER_2", apnsCategory(4));

console.log(failures === 0 ? "\nAll routing checks passed." : `\n${failures} failed.`);
process.exit(failures === 0 ? 0 : 1);
