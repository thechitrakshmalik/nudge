import webpush from "web-push";
import { db } from "./db.js";

const PUBLIC_KEY = process.env.VAPID_PUBLIC_KEY ?? "";
const PRIVATE_KEY = process.env.VAPID_PRIVATE_KEY ?? "";
const SUBJECT = process.env.VAPID_SUBJECT ?? "mailto:hello@pager.dev";

export const pushConfigured = Boolean(PUBLIC_KEY && PRIVATE_KEY);

if (pushConfigured) {
  webpush.setVapidDetails(SUBJECT, PUBLIC_KEY, PRIVATE_KEY);
} else {
  console.warn(
    "[push] VAPID keys missing — notifications are disabled. Run `npm run keys`.",
  );
}

export function vapidPublicKey(): string {
  return PUBLIC_KEY;
}

interface SubRow {
  endpoint: string;
  p256dh: string;
  auth: string;
}

export interface PagePayload {
  id: string;
  agent: string;
  question: string;
  options: string[];
}

/**
 * Fan a page out to every device subscription. Subscriptions that the push
 * service reports as dead (404/410) are pruned so they don't accumulate.
 */
export async function sendPage(
  deviceId: string,
  payload: PagePayload,
): Promise<number> {
  if (!pushConfigured) return 0;

  const subs = db
    .prepare(
      `SELECT endpoint, p256dh, auth FROM push_subscriptions WHERE device_id = ?`,
    )
    .all(deviceId) as SubRow[];

  const body = JSON.stringify(payload);
  let delivered = 0;

  await Promise.all(
    subs.map(async (sub) => {
      try {
        await webpush.sendNotification(
          {
            endpoint: sub.endpoint,
            keys: { p256dh: sub.p256dh, auth: sub.auth },
          },
          body,
          { TTL: 300, urgency: "high" },
        );
        delivered++;
      } catch (err) {
        const status = (err as { statusCode?: number }).statusCode;
        if (status === 404 || status === 410) {
          db.prepare(`DELETE FROM push_subscriptions WHERE endpoint = ?`).run(
            sub.endpoint,
          );
        } else {
          console.error("[push] delivery failed:", status ?? err);
        }
      }
    }),
  );

  return delivered;
}
