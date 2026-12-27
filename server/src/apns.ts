import { createSign } from "node:crypto";
import { readFileSync } from "node:fs";
import http2 from "node:http2";

/**
 * Minimal APNs client over Node's built-in HTTP/2 — no dependency needed.
 *
 * Apple requires HTTP/2 and a short-lived ES256 JWT signed with the .p8 key
 * from the developer portal. The token is reused (Apple rate-limits token
 * generation) and refreshed well inside the one-hour ceiling.
 */

const KEY_PATH = process.env.APNS_KEY_PATH ?? "";
const KEY_INLINE = process.env.APNS_KEY ?? "";
const KEY_ID = process.env.APNS_KEY_ID ?? "";
const TEAM_ID = process.env.APNS_TEAM_ID ?? "";
const TOPIC = process.env.APNS_TOPIC ?? "com.chitrakshmalik.nudge";

/**
 * A device token is only valid against the environment that issued it, and
 * the two cannot be told apart by looking at them. An Xcode build registers
 * a sandbox token; a TestFlight or App Store build registers a production
 * one — and the same server has to serve both, because the day we ship is
 * the day development carries on.
 *
 * So the environment travels with the token (the app reports it, the
 * `apns_tokens` row stores it) and each send picks its own host. There is no
 * global switch to forget to flip: sending a production token to the sandbox
 * host returns BadDeviceToken, which we treat as a dead token and delete, so
 * one wrong flag would have quietly unsubscribed every shipped phone.
 *
 * That is not hypothetical. On 27 December a Release build signed with a
 * development certificate reported itself as production while holding a
 * sandbox token, and this deletion duly unsubscribed the one phone it was
 * installed on. The app now reads `aps-environment` out of its own signing
 * profile instead of inferring it from the build configuration, so what it
 * reports here is what Apple actually issued it.
 */
export type ApnsEnvironment = "sandbox" | "production";

const HOSTS: Record<ApnsEnvironment, string> = {
  production: "https://api.push.apple.com",
  sandbox: "https://api.sandbox.push.apple.com",
};

function loadKey(): string | null {
  if (KEY_INLINE) return KEY_INLINE.replace(/\\n/g, "\n");
  if (!KEY_PATH) return null;
  try {
    return readFileSync(KEY_PATH, "utf8");
  } catch (err) {
    console.error(`[apns] cannot read ${KEY_PATH}:`, (err as Error).message);
    return null;
  }
}

const privateKey = loadKey();

export const apnsConfigured = Boolean(privateKey && KEY_ID && TEAM_ID);

if (!apnsConfigured) {
  console.warn(
    "[apns] not configured — native iOS push is off. " +
      "Set APNS_KEY_PATH, APNS_KEY_ID and APNS_TEAM_ID.",
  );
}

const base64url = (input: Buffer | string) =>
  Buffer.from(input).toString("base64url");

let cachedToken: { value: string; madeAt: number } | null = null;

/** Apple rejects tokens older than an hour; refresh at 45 minutes. */
function authToken(): string {
  const now = Date.now();
  if (cachedToken && now - cachedToken.madeAt < 45 * 60_000) {
    return cachedToken.value;
  }

  const header = base64url(JSON.stringify({ alg: "ES256", kid: KEY_ID }));
  const payload = base64url(
    JSON.stringify({ iss: TEAM_ID, iat: Math.floor(now / 1000) }),
  );

  const signer = createSign("SHA256");
  signer.update(`${header}.${payload}`);
  const signature = signer.sign(
    { key: privateKey!, dsaEncoding: "ieee-p1363" },
    "base64url",
  );

  cachedToken = { value: `${header}.${payload}.${signature}`, madeAt: now };
  return cachedToken.value;
}

export interface ApnsAlert {
  title: string;
  body: string;
  /** Matches a UNNotificationCategory registered in the app. */
  category?: string;
  /** Round-trips back to the app when the user taps an action. */
  data?: Record<string, unknown>;
  /** Minutes Apple should keep retrying before giving up. */
  expiresInSeconds?: number;
}

export interface ApnsResult {
  ok: boolean;
  status: number;
  /** Apple's reason string, e.g. BadDeviceToken / Unregistered. */
  reason?: string;
}

/** One long-lived HTTP/2 session per environment, opened on first use. */
const sessions = new Map<ApnsEnvironment, http2.ClientHttp2Session>();

function connect(environment: ApnsEnvironment): http2.ClientHttp2Session {
  const open = sessions.get(environment);
  if (open && !open.closed && !open.destroyed) return open;

  const session = http2.connect(HOSTS[environment]);
  session.on("error", (err) => {
    console.error(`[apns:${environment}] session error:`, err.message);
    sessions.delete(environment);
  });
  session.on("close", () => {
    if (sessions.get(environment) === session) sessions.delete(environment);
  });
  sessions.set(environment, session);
  return session;
}

export function sendApns(
  deviceToken: string,
  alert: ApnsAlert,
  environment: ApnsEnvironment = "sandbox",
): Promise<ApnsResult> {
  if (!apnsConfigured) {
    return Promise.resolve({ ok: false, status: 0, reason: "NotConfigured" });
  }

  const body = JSON.stringify({
    aps: {
      alert: { title: alert.title, body: alert.body },
      sound: "default",
      category: alert.category,
      // Time Sensitive pierces Focus modes — a blocked agent is exactly the
      // case Apple added this for, and the whole product depends on arriving.
      "interruption-level": "time-sensitive",
    },
    ...(alert.data ?? {}),
  });

  return new Promise((resolve) => {
    let settled = false;
    const done = (result: ApnsResult) => {
      if (settled) return;
      settled = true;
      resolve(result);
    };

    try {
      const client = connect(environment);
      const req = client.request({
        ":method": "POST",
        ":path": `/3/device/${deviceToken}`,
        authorization: `bearer ${authToken()}`,
        "apns-topic": TOPIC,
        "apns-push-type": "alert",
        "apns-priority": "10",
        "apns-expiration": String(
          Math.floor(Date.now() / 1000) + (alert.expiresInSeconds ?? 300),
        ),
        "content-type": "application/json",
        "content-length": Buffer.byteLength(body),
      });

      let status = 0;
      let payload = "";

      req.on("response", (headers) => {
        status = Number(headers[":status"] ?? 0);
      });
      req.setEncoding("utf8");
      req.on("data", (chunk) => (payload += chunk));
      req.on("error", (err) =>
        done({ ok: false, status: 0, reason: err.message }),
      );
      req.on("end", () => {
        if (status === 200) return done({ ok: true, status });
        let reason: string | undefined;
        try {
          reason = (JSON.parse(payload) as { reason?: string }).reason;
        } catch {
          reason = payload || undefined;
        }
        done({ ok: false, status, reason });
      });

      req.setTimeout(10_000, () => {
        req.close();
        done({ ok: false, status: 0, reason: "Timeout" });
      });

      req.end(body);
    } catch (err) {
      done({ ok: false, status: 0, reason: (err as Error).message });
    }
  });
}

/** Apple says this token is dead and we should stop using it. */
export function tokenIsDead(result: ApnsResult): boolean {
  return (
    result.status === 410 ||
    result.reason === "Unregistered" ||
    result.reason === "BadDeviceToken"
  );
}
