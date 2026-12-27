import { db } from "./db.js";
import type { QuestionRow, TeamRow } from "./db.js";
import { uuid } from "./ids.js";
import { sendApns, tokenIsDead } from "./apns.js";
import { db as database } from "./db.js";
import { sendToSubscriptions } from "./push.js";
import type { Candidate } from "./routing.js";
import {
  apnsTokensForUser,
  buildRoute,
  markPaged,
  subscriptionsForUser,
} from "./routing.js";
import { signal } from "./waiters.js";

const MAX_QUESTION_LEN = 2000;

/**
 * Which notification category this question's options map to.
 *
 * These names are a contract with two places in the iOS app: the categories
 * PushService registers at launch, and UNNotificationExtensionCategory in the
 * content extension's Info.plist. A category neither of them knows arrives as
 * a bare banner.
 */
export function apnsCategory(optionCount: number): string {
  if (optionCount <= 0) return "PAGER_QUESTION";
  return `PAGER_${Math.min(optionCount, 2)}`;
}

const MAX_OPTIONS = 4;
const MAX_OPTION_LEN = 60;

/** Floor and ceiling on how long one person holds a question before it moves on. */
const MIN_STEP_MS = Number(process.env.PAGER_MIN_STEP_MS ?? 45_000);
const MAX_STEP_MS = Number(process.env.PAGER_MAX_STEP_MS ?? 300_000);

export interface AskInput {
  question: string;
  options?: string[];
  context?: string;
  agent?: string;
  tag?: string;
  timeoutSeconds: number;
}

/**
 * How long the current holder gets before the question escalates.
 *
 * The remaining time is split across the people still to try, so a full
 * roster is actually reached before the question expires instead of the
 * first two people eating the entire window.
 */
function stepFor(question: QuestionRow, route: Candidate[]): number {
  const remainingPeople = Math.max(1, route.length - question.escalation_step);
  const remainingTime = Math.max(0, question.expires_at - Date.now());
  const share = remainingTime / remainingPeople;
  return Math.min(MAX_STEP_MS, Math.max(MIN_STEP_MS, share));
}

function readRoute(question: QuestionRow): Candidate[] {
  if (!question.route_plan) return [];
  try {
    return JSON.parse(question.route_plan) as Candidate[];
  } catch {
    return [];
  }
}

/**
 * Is this route stop still somebody who could actually answer?
 *
 * A route is frozen into the question when it is asked, so a person who
 * deletes their account afterwards stays in it. Escalating to them hands
 * the question to nobody: their phone, their push tokens and their user
 * row are gone, while the person who was holding it loses it. The
 * question then sits pending against a user id that resolves to nothing
 * until it expires, and the agent waits out the whole timeout for an
 * answer no one was ever asked for.
 */
function stillAnswerable(userId: string, teamId: string | null): boolean {
  // `team_id` arrived as a migration and so is nullable: a question old
  // enough to predate it has none, and for those the only question worth
  // asking is whether the user row is still there at all.
  const row = teamId
    ? db
        .prepare(`SELECT 1 AS ok FROM users WHERE id = ? AND team_id = ?`)
        .get(userId, teamId)
    : db.prepare(`SELECT 1 AS ok FROM users WHERE id = ?`).get(userId);
  return row !== undefined;
}

function reasonFor(candidate: Candidate, tag: string | null): string {
  if (candidate.hasTag && tag) {
    return candidate.awake
      ? `You're on ${tag} and awake`
      : `You're on ${tag} — nobody else on ${tag} is awake`;
  }
  return candidate.awake ? "You're awake" : "Everyone else has been tried";
}

async function page(question: QuestionRow, candidate: Candidate): Promise<number> {
  markPaged(candidate.userId);

  const options = JSON.parse(question.options) as string[];
  const reason = reasonFor(candidate, question.tag);

  // A person may have the web app on one phone and the native app on another;
  // both get it, and whoever taps first wins via the pending-status guard.
  const [web, native] = await Promise.all([
    sendToSubscriptions(subscriptionsForUser(candidate.userId), {
      id: question.id,
      agent: question.agent,
      question: question.question,
      options,
      reason,
    }),
    pageApns(question, candidate, options, reason),
  ]);

  return web + native;
}

async function pageApns(
  question: QuestionRow,
  candidate: Candidate,
  options: string[],
  reason: string,
): Promise<number> {
  const tokens = apnsTokensForUser(candidate.userId);
  if (tokens.length === 0) return 0;

  const results = await Promise.all(
    tokens.map(async ({ token, environment }) => {
      const result = await sendApns(
        token,
        {
          title: question.agent,
          body: question.question,
          // The app registers one category per option count, so the action
          // buttons on the lock screen match the question. Zero options is
          // its own category: `PAGER_0` is registered by nothing — not the
          // app, not the content extension — so a question without options
          // arrived with no reply field and no buttons, answerable only by
          // opening the app.
          category: apnsCategory(options.length),
          data: {
            questionId: question.id,
            options,
            reason,
            tag: question.tag,
          },
          expiresInSeconds: Math.max(
            60,
            Math.floor((question.expires_at - Date.now()) / 1000),
          ),
        },
        environment,
      );

      if (!result.ok && tokenIsDead(result)) {
        database.prepare(`DELETE FROM apns_tokens WHERE token = ?`).run(token);
      } else if (!result.ok) {
        console.error(
          `[apns:${environment}] ${result.status} ${result.reason ?? ""}`.trim(),
        );
      }
      return result.ok ? 1 : 0;
    }),
  );

  return results.reduce<number>((a, b) => a + b, 0);
}

export async function createQuestion(
  team: TeamRow,
  deviceId: string,
  input: AskInput,
): Promise<{ id: string; delivered: number; route: Candidate[] }> {
  const options = (input.options ?? [])
    .filter((o) => typeof o === "string" && o.trim())
    .slice(0, MAX_OPTIONS)
    .map((o) => o.trim().slice(0, MAX_OPTION_LEN));

  const tag = input.tag?.trim().toLowerCase().slice(0, 40) || null;
  const route = buildRoute(team.id, tag);
  const first = route[0] ?? null;

  const id = uuid();
  const now = Date.now();
  const expiresAt = now + input.timeoutSeconds * 1000;

  db.prepare(
    `INSERT INTO questions
       (id, device_id, team_id, agent, context, question, options, allow_text,
        tag, assigned_user_id, escalation_step, escalated_at, route_plan,
        status, created_at, expires_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, 'pending', ?, ?)`,
  ).run(
    id,
    deviceId,
    team.id,
    (input.agent ?? "agent").slice(0, 80),
    input.context?.slice(0, MAX_QUESTION_LEN) ?? null,
    input.question.slice(0, MAX_QUESTION_LEN),
    JSON.stringify(options),
    1,
    tag,
    first?.userId ?? null,
    now,
    JSON.stringify(route),
    now,
    expiresAt,
  );

  const question = db
    .prepare(`SELECT * FROM questions WHERE id = ?`)
    .get(id) as QuestionRow;

  const delivered = first ? await page(question, first) : 0;
  return { id, delivered, route };
}

/**
 * Move every pending question whose holder has run out of time on to the next
 * person in its route. Returns how many were advanced.
 */
export async function escalateDue(now = Date.now()): Promise<number> {
  const pending = db
    .prepare(
      `SELECT * FROM questions WHERE status = 'pending' AND expires_at > ?`,
    )
    .all(now) as QuestionRow[];

  let advanced = 0;

  for (const question of pending) {
    const route = readRoute(question);

    // Walk past anybody who has left since the route was built, rather
    // than paging a stop with nothing behind it. If every remaining stop
    // has gone, the question stays with whoever holds it now: they are
    // still here and can still answer, which beats moving it to no one.
    let nextStep = question.escalation_step + 1;
    while (
      nextStep < route.length &&
      !stillAnswerable(route[nextStep]!.userId, question.team_id)
    ) {
      nextStep++;
    }
    if (nextStep >= route.length) continue; // nobody left to try

    if (now - question.escalated_at < stepFor(question, route)) continue;

    const next = route[nextStep]!;
    db.prepare(
      `UPDATE questions
         SET assigned_user_id = ?, escalation_step = ?, escalated_at = ?
       WHERE id = ? AND status = 'pending'`,
    ).run(next.userId, nextStep, now, question.id);

    const updated = db
      .prepare(`SELECT * FROM questions WHERE id = ?`)
      .get(question.id) as QuestionRow;

    await page(updated, next);
    // Wake the phone that had it so the card leaves their inbox promptly.
    signal(question.id);
    advanced++;
  }

  return advanced;
}
