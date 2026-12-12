import { db } from "./db.js";
import type { UserRow } from "./db.js";
import type { ApnsEnvironment } from "./apns.js";

/**
 * Who should answer this, and in what order.
 *
 * Expertise is the filter; availability orders people within it. A security
 * question goes to a security person who is awake, then to a security person
 * who is asleep, and only then to anyone else — because waking the right
 * person beats asking the wrong one.
 */

export const TIERS = [
  "tagged-awake",
  "tagged-asleep",
  "untagged-awake",
  "untagged-asleep",
] as const;

export type Tier = (typeof TIERS)[number];

export interface Candidate {
  userId: string;
  name: string;
  tier: Tier;
  awake: boolean;
  hasTag: boolean;
}

/**
 * Local wall-clock hour for a user, or null if their timezone is unusable.
 * `h23` matters: the default en-US cycle reports midnight as 24.
 */
function localHour(timezone: string, now: Date): number | null {
  try {
    const formatted = new Intl.DateTimeFormat("en-US", {
      timeZone: timezone,
      hour: "numeric",
      hourCycle: "h23",
    }).format(now);
    const hour = Number(formatted);
    return Number.isFinite(hour) ? hour : null;
  } catch {
    return null;
  }
}

export function isAwake(user: UserRow, now = new Date()): boolean {
  const hour = localHour(user.timezone, now);
  // An unreadable timezone shouldn't silently exclude someone from paging —
  // treat them as available and let escalation sort it out.
  if (hour === null) return true;

  const { hours_start: start, hours_end: end } = user;
  if (start === end) return true; // always on call
  if (start < end) return hour >= start && hour < end;
  return hour >= start || hour < end; // window wraps past midnight
}

/**
 * Full ordered roster for a question. Everyone on the team appears exactly
 * once, so escalation can walk to the end rather than dead-ending.
 */
export function buildRoute(
  teamId: string,
  tag: string | null,
  now = new Date(),
): Candidate[] {
  const users = db
    .prepare(`SELECT * FROM users WHERE team_id = ?`)
    .all(teamId) as UserRow[];

  const tagged = new Set<string>();
  if (tag) {
    const rows = db
      .prepare(
        `SELECT user_id FROM user_tags
         WHERE tag = ? AND user_id IN (SELECT id FROM users WHERE team_id = ?)`,
      )
      .all(tag.toLowerCase(), teamId) as { user_id: string }[];
    for (const row of rows) tagged.add(row.user_id);
  }

  const candidates: Candidate[] = users.map((user) => {
    const awake = isAwake(user, now);
    const hasTag = tagged.has(user.id);
    return {
      userId: user.id,
      name: user.name,
      awake,
      hasTag,
      tier: hasTag
        ? awake
          ? "tagged-awake"
          : "tagged-asleep"
        : awake
          ? "untagged-awake"
          : "untagged-asleep",
    };
  });

  const rank = new Map(TIERS.map((tier, i) => [tier, i]));
  const lastPaged = new Map(users.map((u) => [u.id, u.last_paged_at]));

  return candidates.sort((a, b) => {
    const byTier = rank.get(a.tier)! - rank.get(b.tier)!;
    if (byTier !== 0) return byTier;
    // Spread the load: whoever was bothered least recently goes first.
    const byRecency = lastPaged.get(a.userId)! - lastPaged.get(b.userId)!;
    if (byRecency !== 0) return byRecency;
    return a.name.localeCompare(b.name);
  });
}

export function markPaged(userId: string, at = Date.now()): void {
  db.prepare(`UPDATE users SET last_paged_at = ? WHERE id = ?`).run(at, userId);
}

/** Every push subscription belonging to one person, across their devices. */
export function subscriptionsForUser(userId: string) {
  return db
    .prepare(
      `SELECT s.endpoint, s.p256dh, s.auth
       FROM push_subscriptions s
       JOIN devices d ON d.id = s.device_id
       WHERE d.user_id = ?`,
    )
    .all(userId) as { endpoint: string; p256dh: string; auth: string }[];
}

/**
 * Every APNs device token belonging to one person, across their devices,
 * each with the environment that issued it. A person can hold a sandbox
 * token (their Xcode build) and a production one (TestFlight) at the same
 * time, and both have to be pushed to their own host.
 */
export function apnsTokensForUser(userId: string) {
  return db
    .prepare(
      `SELECT a.token, a.environment
       FROM apns_tokens a
       JOIN devices d ON d.id = a.device_id
       WHERE d.user_id = ?`,
    )
    .all(userId) as { token: string; environment: ApnsEnvironment }[];
}
