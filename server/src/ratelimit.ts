import type { Context, Next } from "hono";
import { getConnInfo } from "@hono/node-server/conninfo";

/* ------------------------------------------------------------------ *
 * Rate limiting
 *
 * Two unauthenticated endpoints can create or hand out something real:
 * POST /api/devices makes an account, and POST /api/pair returns the
 * team's agent token to anyone holding a live pairing code. Neither had
 * any ceiling, so a script could make accounts without end, or grind
 * through codes until one landed.
 *
 * POST /api/questions is authenticated, which is not the same as being
 * safe: the whole point of this product is that asking makes somebody's
 * phone buzz, so a leaked team token with no ceiling is a way to buzz a
 * phone until the person turns it off. That one is counted per token.
 *
 * This is a fixed-window counter held in memory. That is the right size
 * for this app: railway.json pins the service to one replica, so there
 * is one process and one map, and a restart clearing the counters costs
 * nothing worth protecting. A shared store would be the answer for more
 * than one replica, and this would then have to be replaced rather than
 * tuned — the comment is here so that is not discovered the hard way.
 * ------------------------------------------------------------------ */

interface Window {
  count: number;
  resetAt: number;
}

const windows = new Map<string, Window>();

/** Drop windows that have already expired, so the map cannot grow forever. */
export function sweepRateLimits(now = Date.now()): void {
  for (const [key, window] of windows) {
    if (window.resetAt <= now) windows.delete(key);
  }
}

/**
 * Who is asking.
 *
 * Behind Railway the socket address is the proxy's, the same for
 * everybody, so the forwarded header is the only thing that tells one
 * caller from another. A caller can of course send that header itself,
 * which is exactly why every limit below is paired with a global one:
 * forging the header splits you across per-IP buckets, but the global
 * bucket still counts you. The socket address is the fallback for local
 * development, where there is no proxy and no header.
 */
function clientKey(c: Context): string {
  const header = c.req.header("x-real-ip") ?? c.req.header("x-forwarded-for");
  const forwarded = header?.split(",")[0]?.trim();
  if (forwarded) return forwarded;
  try {
    return getConnInfo(c).remote.address ?? "unknown";
  } catch {
    return "unknown";
  }
}

function hit(key: string, limit: number, windowMs: number, now: number): number {
  const existing = windows.get(key);
  if (!existing || existing.resetAt <= now) {
    windows.set(key, { count: 1, resetAt: now + windowMs });
    return 0;
  }
  existing.count += 1;
  if (existing.count > limit) return Math.ceil((existing.resetAt - now) / 1000);
  return 0;
}

export interface LimitOptions {
  /** Distinguishes one endpoint's counters from another's. */
  bucket: string;
  /** Requests allowed per window from a single apparent caller. */
  perCaller: number;
  /** Requests allowed per window from everyone together. */
  global: number;
  windowMs: number;
  /**
   * What counts as one caller, where the apparent IP is the wrong thing
   * to count. An agent reaches this API from wherever it happens to run
   * — a laptop, CI, a container that moves — and several agents share
   * one team token, so on the agent-facing endpoints the token is the
   * thing worth counting and the address is noise. Defaults to the
   * address.
   */
  keyBy?: (c: Context) => string;
}

/**
 * Hono middleware enforcing `options`, answering 429 with Retry-After.
 *
 * Limits are deliberately generous. They exist to stop a script, not to
 * get in the way of a person whose phone is retrying, or of the seed and
 * end-to-end scripts that register several devices from one machine —
 * hence the env override, which those scripts set.
 */
export function rateLimit(options: LimitOptions) {
  const scale = Number(process.env.PAGER_RATE_LIMIT_SCALE ?? 1);
  const perCaller = Math.max(1, Math.round(options.perCaller * scale));
  const global = Math.max(1, Math.round(options.global * scale));
  const identify = options.keyBy ?? clientKey;

  return async (c: Context, next: Next) => {
    const now = Date.now();
    const retryAfter =
      hit(`${options.bucket}:who:${identify(c)}`, perCaller, options.windowMs, now) ||
      hit(`${options.bucket}:all`, global, options.windowMs, now);

    if (retryAfter > 0) {
      c.header("Retry-After", String(retryAfter));
      return c.json({ error: "too many requests, slow down" }, 429);
    }
    return next();
  };
}
