#!/usr/bin/env node
/* Escalation across an account deletion.
 *
 * Shipping account deletion put a hole in escalation: the route is frozen
 * into the question when it is asked, so somebody who leaves afterwards
 * stays in it, and escalating handed the question to a user id with no
 * phone behind it. It sat pending on a ghost until it expired — nobody
 * was asked, and the person who had been holding it lost it.
 *
 * This waits for real sweeps rather than calling escalateDue() directly,
 * because the bug was in what the timer did, not in what a unit test of
 * the function would have called. That needs a server whose steps are
 * short enough to watch:
 *
 *   PORT=8820 PAGER_DB=/tmp/esc.db \
 *     PAGER_MIN_STEP_MS=1000 PAGER_MAX_STEP_MS=2000 npx tsx src/index.ts
 *   PAGER_SERVER=http://localhost:8820 node scripts/e2e-escalate.js
 *
 * Against a default server (45s steps) it will report failures that are
 * only impatience, so it is kept out of `npm run test:e2e`.
 */

const BASE = process.env.PAGER_SERVER ?? "http://localhost:8787";
const SWEEP_MS = 15_000; // index.ts runs escalateDue on this interval
const WAIT_MS = SWEEP_MS * 2 + 5_000;

let failures = 0;
const check = (label, ok, detail = "") => {
  console.log(`${ok ? "  ok  " : " FAIL "} ${label}${detail ? ` — ${detail}` : ""}`);
  if (!ok) failures++;
};

const json = async (path, init = {}) => {
  const res = await fetch(`${BASE}${path}`, {
    ...init,
    headers: { "content-type": "application/json", ...(init.headers ?? {}) },
  });
  return { status: res.status, body: await res.json().catch(() => null) };
};

const asDevice = (d) => ({ "x-device-secret": d.deviceSecret });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const register = async (name, inviteCode) =>
  (await json("/api/devices", {
    method: "POST",
    body: JSON.stringify(inviteCode ? { name, inviteCode } : { name }),
  })).body;

const inviteOf = async (device) =>
  (await json(`/api/devices/${device.deviceId}`, { headers: asDevice(device) }))
    .body.team.inviteCode;

const pair = async (device) => {
  const code = (await json(`/api/devices/${device.deviceId}/pairing-code`, {
    method: "POST",
    headers: asDevice(device),
  })).body.code;
  const token = (await json("/api/pair", {
    method: "POST",
    body: JSON.stringify({ code }),
  })).body.token;
  return { authorization: `Bearer ${token}` };
};

const ask = async (agent, question) =>
  (await json("/api/questions", {
    method: "POST",
    headers: agent,
    body: JSON.stringify({ question, agent: "escalation test" }),
  })).body;

/* The route endpoint carries both the order and where the question
   stands, so one read answers "who is in the route" and "who holds it
   now" — and it resolves the holder from the live users row, which is
   what makes a question handed to a departed teammate visible from
   outside as a null name. */
const view = async (device, qid) =>
  (await json(`/api/devices/${device.deviceId}/questions/${qid}/route`, {
    headers: asDevice(device),
  })).body;

async function run() {
  /* ---- the person who left is the last stop ---- */

  const ada = await register("Ada");
  const grace = await register("Grace", await inviteOf(ada));
  const agent = await pair(ada);

  const first = await ask(agent, "Drop the session table?");
  const route = (await view(ada, first.id)).stops.map((s) => s.name);

  check("the route reaches both of them", route.join() === "Ada,Grace", route.join());
  check("it starts with Ada", first.routedTo === "Ada", String(first.routedTo));

  const goneLast = await json(`/api/devices/${grace.deviceId}`, {
    method: "DELETE",
    headers: asDevice(grace),
  });
  check("Grace deletes her account", goneLast.status === 200);

  console.log(`  ..    waiting ${WAIT_MS / 1000}s for two escalation sweeps`);
  await sleep(WAIT_MS);

  const held = (await view(ada, first.id)).question;
  check("the question is still live", held?.status === "pending", String(held?.status));
  // The name is what proves it: a question handed to somebody who no
  // longer exists resolves to null here, which is exactly what the bug
  // looked like from the outside.
  check(
    "it is still held by a name, not by nobody",
    typeof held?.assignedTo === "string",
    String(held?.assignedTo),
  );
  check(
    "and that name is the teammate who is still here",
    held?.assignedTo === "Ada",
    String(held?.assignedTo),
  );

  /* ---- the person who left is in the middle of the route ---- */

  const bea = await register("Bea");
  const invite = await inviteOf(bea);
  const gina = await register("Gina", invite);
  await register("Zoe", invite);
  const agent2 = await pair(bea);

  const second = await ask(agent2, "Ship it?");
  const route2 = (await view(bea, second.id)).stops.map((s) => s.name);
  check("the route reaches all three", route2.join() === "Bea,Gina,Zoe", route2.join());

  const goneMiddle = await json(`/api/devices/${gina.deviceId}`, {
    method: "DELETE",
    headers: asDevice(gina),
  });
  check("Gina deletes her account", goneMiddle.status === 200);

  /* Watched rather than sampled at the end. Given two sweeps the old
     code also arrived at Zoe eventually — it just handed the question to
     Gina first and left it on her for a whole sweep. Checking only the
     final state would call that a pass, so instead: watch every holder
     the question has while it is open, and require that none of them is
     nobody. */
  console.log(`  ..    watching every holder for ${WAIT_MS / 1000}s`);
  const seen = [];
  for (let waited = 0; waited < WAIT_MS; waited += 1_000) {
    const now = (await view(bea, second.id)).question;
    if (now?.status !== "pending") break;
    const who = now.assignedTo === null ? "NOBODY" : now.assignedTo;
    if (seen[seen.length - 1] !== who) seen.push(who);
    await sleep(1_000);
  }
  console.log(`  ..    holders in order: ${seen.join(" -> ")}`);

  check(
    "it is never held by nobody along the way",
    !seen.includes("NOBODY"),
    seen.join(" -> "),
  );
  check(
    "the question reaches the live person after her",
    seen[seen.length - 1] === "Zoe",
    String(seen[seen.length - 1]),
  );

  console.log(
    failures
      ? `\n${failures} escalation check(s) failed.`
      : "\nAll escalation checks passed.",
  );
  process.exit(failures ? 1 : 0);
}

run().catch((err) => {
  console.error("harness crashed:", err);
  process.exit(1);
});
