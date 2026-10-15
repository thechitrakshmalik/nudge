/* Service worker: receives pages, renders them as notifications, and answers
   them in place when the user taps an action. */
importScripts("/idb.js");

self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) =>
  event.waitUntil(self.clients.claim()),
);

self.addEventListener("push", (event) => {
  let data = {};
  try {
    data = event.data ? event.data.json() : {};
  } catch {
    data = {};
  }

  const options = Array.isArray(data.options) ? data.options : [];
  // Platforms cap visible actions at two; the rest live in the app.
  const actions = options.slice(0, 2).map((label, i) => ({
    action: `opt:${i}`,
    title: label,
  }));

  event.waitUntil(
    self.registration.showNotification(data.agent || "Your agent", {
      body: data.question || "needs a decision",
      tag: data.id,
      renotify: true,
      requireInteraction: true,
      vibrate: [40, 60, 40],
      icon: "/icon-192.png",
      badge: "/icon-192.png",
      actions,
      data: { id: data.id, options },
    }),
  );
});

self.addEventListener("notificationclick", (event) => {
  const { id, options = [] } = event.notification.data || {};
  const match = /^opt:(\d+)$/.exec(event.action || "");

  event.notification.close();

  if (!match) {
    event.waitUntil(openApp());
    return;
  }

  const answer = options[Number(match[1])];
  if (!answer) {
    event.waitUntil(openApp());
    return;
  }

  event.waitUntil(
    answerQuestion(id, answer)
      .then(() => notifyClients())
      .catch(() =>
        self.registration.showNotification("Couldn't send answer", {
          body: "Open Pager to answer.",
          tag: `${id}-error`,
        }),
      ),
  );
});

async function answerQuestion(id, answer) {
  const creds = await self.PagerDB.get("device");
  if (!creds) throw new Error("not paired");

  const res = await fetch(
    `/api/devices/${creds.deviceId}/questions/${id}/answer`,
    {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-device-secret": creds.deviceSecret,
      },
      body: JSON.stringify({ answer }),
    },
  );

  if (!res.ok && res.status !== 409) throw new Error(`http ${res.status}`);
}

async function notifyClients() {
  const clients = await self.clients.matchAll({ type: "window" });
  for (const client of clients) client.postMessage({ type: "refresh" });
}

async function openApp() {
  const clients = await self.clients.matchAll({
    type: "window",
    includeUncontrolled: true,
  });
  for (const client of clients) {
    if ("focus" in client) return client.focus();
  }
  return self.clients.openWindow("/");
}
