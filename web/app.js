/* Nudge — phone client. Three screens: enable notifications, pair an agent,
   then the inbox. */

const POLL_MS = 5000;
const PAIR_POLL_MS = 3000;

const el = (id) => document.getElementById(id);
const panes = ["loading", "permission", "pairing", "inbox"];

let device = null; // { deviceId, deviceSecret }
let pollTimer = null;
let rendered = new Map(); // question id -> serialised state

/* ---------------------------------------------------------------- *
 * Boot
 * ---------------------------------------------------------------- */

boot().catch((err) => {
  console.error(err);
  show("permission");
  fail(`Something broke on startup: ${err.message}`);
});

async function boot() {
  if (!("serviceWorker" in navigator) || !("PushManager" in window)) {
    show("permission");
    fail("This browser can't receive push notifications.");
    el("enableBtn").disabled = true;
    return;
  }

  await navigator.serviceWorker.register("/sw.js");
  navigator.serviceWorker.addEventListener("message", (e) => {
    if (e.data?.type === "refresh") refresh();
  });

  device = await loadDevice();
  wireControls();
  await route();
}

async function loadDevice() {
  const cached = localStorage.getItem("pager.device");
  if (cached) {
    const parsed = JSON.parse(cached);
    // The service worker reads creds from IndexedDB, not localStorage.
    await PagerDB.set("device", parsed);
    return parsed;
  }

  const res = await fetch("/api/devices", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ name: guessDeviceName() }),
  });
  if (!res.ok) throw new Error(`could not register device (${res.status})`);

  const created = await res.json();
  localStorage.setItem("pager.device", JSON.stringify(created));
  await PagerDB.set("device", created);
  return created;
}

function guessDeviceName() {
  const ua = navigator.userAgent;
  if (/iPhone/.test(ua)) return "iPhone";
  if (/iPad/.test(ua)) return "iPad";
  if (/Android/.test(ua)) return "Android phone";
  return "My device";
}

/* ---------------------------------------------------------------- *
 * Routing between the three screens
 * ---------------------------------------------------------------- */

async function route() {
  if (Notification.permission !== "granted") {
    show("permission");
    return;
  }

  try {
    await ensureSubscription();
    el("statusDot").classList.add("live");
  } catch (err) {
    console.error(err);
    show("permission");
    fail(`Couldn't subscribe to notifications: ${err.message}`);
    return;
  }

  const status = await api(`/api/devices/${device.deviceId}`);
  if (!status.paired) {
    await showPairing();
    return;
  }

  el("setupBtn").hidden = false;
  show("inbox");
  startPolling();
}

function wireControls() {
  el("enableBtn").addEventListener("click", async () => {
    el("permError").hidden = true;
    const result = await Notification.requestPermission();
    if (result !== "granted") {
      fail(
        result === "denied"
          ? "Notifications are blocked. Enable them for this site in your browser settings, then reload."
          : "Notifications weren't enabled.",
      );
      return;
    }
    await route();
  });

  el("copyBtn").addEventListener("click", async () => {
    const text = el("pairCmd").textContent.trim();
    try {
      await navigator.clipboard.writeText(text);
      flash(el("copyBtn"), "Copied");
    } catch {
      flash(el("copyBtn"), "Press and hold to copy");
    }
  });

  el("skipPair").addEventListener("click", () => {
    stopPolling();
    el("setupBtn").hidden = false;
    show("inbox");
    startPolling();
  });

  el("setupBtn").addEventListener("click", () => {
    stopPolling();
    showPairing();
  });

  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible") refresh();
  });
}

/* ---------------------------------------------------------------- *
 * Push subscription
 * ---------------------------------------------------------------- */

async function ensureSubscription() {
  const reg = await navigator.serviceWorker.ready;
  let sub = await reg.pushManager.getSubscription();

  if (!sub) {
    const { key } = await (await fetch("/api/vapid-public-key")).json();
    if (!key) throw new Error("server has no VAPID key configured");
    sub = await reg.pushManager.subscribe({
      userVisibleOnly: true,
      applicationServerKey: urlBase64ToUint8Array(key),
    });
  }

  await api(`/api/devices/${device.deviceId}/subscription`, {
    method: "POST",
    body: JSON.stringify(sub.toJSON()),
  });
}

function urlBase64ToUint8Array(base64) {
  const padded = (base64 + "=".repeat((4 - (base64.length % 4)) % 4))
    .replace(/-/g, "+")
    .replace(/_/g, "/");
  const raw = atob(padded);
  return Uint8Array.from([...raw].map((ch) => ch.charCodeAt(0)));
}

/* ---------------------------------------------------------------- *
 * Pairing
 * ---------------------------------------------------------------- */

async function showPairing() {
  show("pairing");
  const { code, expiresAt, pairCommand } = await api(
    `/api/devices/${device.deviceId}/pairing-code`,
    { method: "POST" },
  );

  el("pairCode").textContent = code;
  el("pairCmd").querySelector("code").textContent =
    `${pairCommand ?? "npx agent-nudge"} pair ${code} --server ${location.origin}`;

  const mins = Math.max(1, Math.round((expiresAt - Date.now()) / 60000));
  el("codeExpiry").textContent = `Expires in ${mins} minutes.`;

  // Advance automatically the moment the CLI claims the code.
  stopPolling();
  pollTimer = setInterval(async () => {
    try {
      const status = await api(`/api/devices/${device.deviceId}`);
      if (status.paired) {
        stopPolling();
        el("setupBtn").hidden = false;
        show("inbox");
        startPolling();
      }
    } catch {
      /* transient — keep polling */
    }
  }, PAIR_POLL_MS);
}

/* ---------------------------------------------------------------- *
 * Inbox
 * ---------------------------------------------------------------- */

function startPolling() {
  stopPolling();
  refresh();
  pollTimer = setInterval(refresh, POLL_MS);
}

function stopPolling() {
  if (pollTimer) clearInterval(pollTimer);
  pollTimer = null;
}

async function refresh() {
  if (!device || el("inbox").hidden) return;
  try {
    const { questions } = await api(`/api/devices/${device.deviceId}/questions`);
    renderQuestions(questions);
  } catch (err) {
    console.error("refresh failed", err);
  }
}

function renderQuestions(questions) {
  const cards = el("cards");
  el("empty").hidden = questions.length > 0;

  const seen = new Set(questions.map((q) => q.id));
  for (const [id, node] of rendered) {
    if (!seen.has(id)) {
      node.remove();
      rendered.delete(id);
    }
  }

  for (const q of questions) {
    if (rendered.has(q.id)) {
      const age = rendered.get(q.id).querySelector(".age");
      if (age) age.textContent = relativeTime(q.createdAt);
      continue;
    }
    const node = buildCard(q);
    rendered.set(q.id, node);
    cards.appendChild(node);
  }
}

function buildCard(q) {
  const card = document.createElement("div");
  card.className = "card";

  const meta = document.createElement("div");
  meta.className = "meta";
  const agent = document.createElement("span");
  agent.className = "agent";
  agent.textContent = q.agent;
  const age = document.createElement("span");
  age.className = "age";
  age.textContent = relativeTime(q.createdAt);
  meta.append(agent, age);

  const question = document.createElement("p");
  question.className = "q";
  question.textContent = q.question;

  card.append(meta, question);

  if (q.context) {
    const ctx = document.createElement("p");
    ctx.className = "ctx";
    ctx.textContent = q.context;
    card.appendChild(ctx);
  }

  if (q.options.length) {
    const opts = document.createElement("div");
    opts.className = "opts";
    for (const option of q.options) {
      const btn = document.createElement("button");
      btn.className = "opt";
      btn.textContent = option;
      btn.addEventListener("click", () => answer(card, q.id, option));
      opts.appendChild(btn);
    }
    card.appendChild(opts);
  }

  if (q.allowText) {
    const row = document.createElement("form");
    row.className = "reply";
    const input = document.createElement("input");
    input.placeholder = q.options.length ? "Or type an answer…" : "Type an answer…";
    input.autocomplete = "off";
    const send = document.createElement("button");
    send.type = "submit";
    send.textContent = "Send";
    row.append(input, send);
    row.addEventListener("submit", (e) => {
      e.preventDefault();
      const value = input.value.trim();
      if (value) answer(card, q.id, value);
    });
    card.appendChild(row);
  }

  return card;
}

async function answer(card, id, value) {
  card.classList.add("answering");
  try {
    await api(`/api/devices/${device.deviceId}/questions/${id}/answer`, {
      method: "POST",
      body: JSON.stringify({ answer: value }),
    });
    card.remove();
    rendered.delete(id);
    el("empty").hidden = rendered.size > 0;
  } catch (err) {
    card.classList.remove("answering");
    console.error("answer failed", err);
  }
}

/* ---------------------------------------------------------------- *
 * Helpers
 * ---------------------------------------------------------------- */

async function api(path, init = {}) {
  const res = await fetch(path, {
    ...init,
    headers: {
      "content-type": "application/json",
      "x-device-secret": device.deviceSecret,
      ...(init.headers ?? {}),
    },
  });
  if (!res.ok) throw new Error(`${path} → ${res.status}`);
  return res.json();
}

function relativeTime(ts) {
  const secs = Math.max(0, Math.round((Date.now() - ts) / 1000));
  if (secs < 60) return `${secs}s ago`;
  const mins = Math.round(secs / 60);
  if (mins < 60) return `${mins}m ago`;
  return `${Math.round(mins / 60)}h ago`;
}

function show(name) {
  for (const pane of panes) el(pane).hidden = pane !== name;
}

function fail(message) {
  const node = el("permError");
  node.textContent = message;
  node.hidden = false;
}

function flash(button, text) {
  const original = button.textContent;
  button.textContent = text;
  setTimeout(() => (button.textContent = original), 1600);
}
