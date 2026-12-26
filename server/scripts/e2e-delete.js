#!/usr/bin/env node
/* Account deletion over HTTP: what goes, what stays, and what the team can
   still read afterwards. Apple requires the route (5.1.1(v)); these checks
   are about the promise the delete screen makes — that answers survive with
   the name taken off them — actually holding. */

const BASE = process.env.PAGER_SERVER ?? "http://localhost:8787";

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
const register = async (name, inviteCode) =>
  (await json("/api/devices", {
    method: "POST",
    body: JSON.stringify(inviteCode ? { name, inviteCode } : { name }),
  })).body;

async function run() {
  /* ---- a team of two, an agent, and one answered question ---- */

  const ada = await register("Ada");
  const invite = (await json(`/api/devices/${ada.deviceId}`, { headers: asDevice(ada) }))
    .body.team.inviteCode;
  const grace = await register("Grace", invite);

  const code = (await json(`/api/devices/${ada.deviceId}/pairing-code`, {
    method: "POST",
    headers: asDevice(ada),
  })).body.code;
  const token = (await json("/api/pair", {
    method: "POST",
    body: JSON.stringify({ code }),
  })).body.token;
  const bearer = { authorization: `Bearer ${token}` };

  const asked = await json("/api/questions", {
    method: "POST",
    headers: bearer,
    body: JSON.stringify({
      agent: "delete-test",
      question: "Does the history survive?",
      options: ["Yes", "No"],
    }),
  });
  const qid = asked.body.id;

  // Whoever routing picked answers it, so there is a real answer on record.
  // Which of the two that is depends on their timezones and the hour, so it
  // is found rather than assumed.
  for (const d of [ada, grace]) {
    const inbox = (await json(`/api/devices/${d.deviceId}/questions`, {
      headers: asDevice(d),
    })).body.questions;
    if (inbox.some((q) => q.id === qid)) {
      await json(`/api/devices/${d.deviceId}/questions/${qid}/answer`, {
        method: "POST",
        headers: asDevice(d),
        body: JSON.stringify({ answer: "Yes" }),
      });
      d.answered = true;
    }
  }
  const answerer = [ada, grace].find((d) => d.answered);
  const other = [ada, grace].find((d) => !d.answered);
  check("someone answered the question", Boolean(answerer), answerer?.name);

  const before = (await json(`/api/devices/${other.deviceId}/history`, {
    headers: asDevice(other),
  })).body;
  check(
    "history names the answerer beforehand",
    before.entries[0]?.answeredBy === answerer.name,
    `answeredBy=${before.entries[0]?.answeredBy}`,
  );

  const routeBefore = (await json(
    `/api/devices/${other.deviceId}/questions/${qid}/route`,
    { headers: asDevice(other) },
  )).body;
  check(
    "route lists both people beforehand",
    routeBefore.stops.some((s) => s.name === answerer.name),
    routeBefore.stops.map((s) => s.name).join(" → "),
  );

  /* ---- the answerer deletes their account ---- */

  const gone = await json(`/api/devices/${answerer.deviceId}`, {
    method: "DELETE",
    headers: asDevice(answerer),
  });
  check("delete succeeds", gone.status === 200, `status ${gone.status}`);
  check("team survives while someone is left", gone.body?.teamDeleted === false);

  const stale = await json(`/api/devices/${answerer.deviceId}`, {
    headers: asDevice(answerer),
  });
  check("the deleted device can no longer sign in", stale.status === 401);

  /* ---- what the remaining teammate sees ---- */

  const after = (await json(`/api/devices/${other.deviceId}/history`, {
    headers: asDevice(other),
  })).body;
  check("the question is still in the history", after.entries.length === before.entries.length);
  check("the answer itself survives", after.entries[0]?.answer === "Yes");
  check("but the name is gone from it", after.entries[0]?.answeredBy === null,
    `answeredBy=${JSON.stringify(after.entries[0]?.answeredBy)}`);

  const routeAfter = (await json(
    `/api/devices/${other.deviceId}/questions/${qid}/route`,
    { headers: asDevice(other) },
  )).body;
  check(
    "the route no longer names them either",
    !routeAfter.stops.some((s) => s.name === answerer.name),
    routeAfter.stops.map((s) => s.name).join(" → "),
  );
  check(
    "the route says so plainly rather than going blank",
    routeAfter.stops.some((s) => s.name === "Former teammate"),
  );

  /* ---- the last member out takes the team with them ---- */

  const solo = await json(`/api/devices/${other.deviceId}`, {
    method: "DELETE",
    headers: asDevice(other),
  });
  check("deleting the last member deletes the team", solo.body?.teamDeleted === true);

  const orphaned = await json("/api/questions", {
    method: "POST",
    headers: bearer,
    body: JSON.stringify({ agent: "delete-test", question: "Anyone there?" }),
  });
  check("the team's agent token stops working", orphaned.status === 401,
    `status ${orphaned.status}`);

  /* ---- a refused delete must change nothing ---- */

  const bystander = await register("Bystander");
  const refused = await json(`/api/devices/${bystander.deviceId}`, {
    method: "DELETE",
    headers: { "x-device-secret": "wrong-secret" },
  });
  check("a wrong secret cannot delete an account", refused.status === 401);
  const intact = await json(`/api/devices/${bystander.deviceId}`, {
    headers: asDevice(bystander),
  });
  check("and the account is untouched afterwards", intact.status === 200);

  console.log(
    failures ? `\n${failures} deletion check(s) failed.` : "\nAll deletion checks passed.",
  );
  process.exit(failures ? 1 : 0);
}

run().catch((err) => {
  console.error("harness crashed:", err);
  process.exit(1);
});
