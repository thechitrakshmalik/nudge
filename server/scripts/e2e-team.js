#!/usr/bin/env node
/* Full team-routing flow over HTTP: build a team, set expertise and hours,
   ask a tagged question, and watch it route and escalate. */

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

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/* --- 1. Founder registers; a solo user is a team of one --- */
const founder = (await json("/api/devices", {
  method: "POST",
  body: JSON.stringify({ name: "Sam", timezone: "Asia/Kolkata" }),
})).body;
const samHdr = { "x-device-secret": founder.deviceSecret };
check("founder registers and gets a team", !!founder.teamId);

const status = await json(`/api/devices/${founder.deviceId}`, { headers: samHdr });
const invite = status.body.team.inviteCode;
check("team has an invite code", !!invite, invite);
check("team starts with one member", status.body.team.size === 1);

/* --- 2. Teammates join with the invite code --- */
const join = async (name, timezone) =>
  (await json("/api/devices", {
    method: "POST",
    body: JSON.stringify({ name, timezone, inviteCode: invite }),
  })).body;

const priya = await join("Priya", "America/Los_Angeles");
const alex = await join("Alex", "Europe/Berlin");
const priyaHdr = { "x-device-secret": priya.deviceSecret };
const alexHdr = { "x-device-secret": alex.deviceSecret };

check("teammates join the same team",
  priya.teamId === founder.teamId && alex.teamId === founder.teamId);

const bogus = await json("/api/devices", {
  method: "POST",
  body: JSON.stringify({ name: "Nobody", inviteCode: "ZZZZZZZZ" }),
});
check("unknown invite code is rejected", bogus.status === 404);

const grown = await json(`/api/devices/${founder.deviceId}`, { headers: samHdr });
check("team now has three members", grown.body.team.size === 3, `${grown.body.team.size}`);

/* --- 3. Expertise and working hours --- */
const profile = (device, hdr, body) =>
  json(`/api/devices/${device.deviceId}/profile`, {
    method: "PATCH",
    headers: hdr,
    body: JSON.stringify(body),
  });

// Sam and Priya both own security; Alex owns tech.
await profile(founder, samHdr, { hoursStart: 9, hoursEnd: 22, tags: ["security"] });
await profile(priya, priyaHdr, { hoursStart: 9, hoursEnd: 18, tags: ["security"] });
await profile(alex, alexHdr, { hoursStart: 9, hoursEnd: 18, tags: ["tech"] });

const samProfile = await json(`/api/devices/${founder.deviceId}`, { headers: samHdr });
check("tags persist", JSON.stringify(samProfile.body.user.tags) === '["security"]');

/* --- 4. Pair an agent to the team --- */
const { body: codeBody } = await json(`/api/devices/${founder.deviceId}/pairing-code`, {
  method: "POST",
  headers: samHdr,
});
const { body: paired } = await json("/api/pair", {
  method: "POST",
  body: JSON.stringify({ code: codeBody.code }),
});
check("pairing yields a team token", !!paired.token && paired.teamId === founder.teamId);
const agent = { authorization: `Bearer ${paired.token}` };

/* --- 5. Route preview reflects expertise and availability --- */
const preview = await json("/api/teams/route-preview?tag=security", { headers: agent });
const order = preview.body.route.map((c) => `${c.name}:${c.tier}`);
check("security route puts a tagged person first",
  preview.body.route[0].hasTag === true, order.join(" > "));
check("route covers the whole team", preview.body.route.length === 3);

/* --- 6. A tagged question reaches one person, not everyone --- */
const asked = await json("/api/questions", {
  method: "POST",
  headers: agent,
  body: JSON.stringify({
    question: "Rotate the leaked API key now?",
    options: ["Rotate now", "Wait for me"],
    tag: "security",
    agent: "secbot",
    timeoutSeconds: 120,
  }),
});
check("question is created and routed", asked.status === 201 && !!asked.body.routedTo,
  `routed to ${asked.body.routedTo}`);
const qid = asked.body.id;
const firstHolder = asked.body.routedTo;

const inboxes = {
  Sam: (await json(`/api/devices/${founder.deviceId}/questions`, { headers: samHdr })).body.questions,
  Priya: (await json(`/api/devices/${priya.deviceId}/questions`, { headers: priyaHdr })).body.questions,
  Alex: (await json(`/api/devices/${alex.deviceId}/questions`, { headers: alexHdr })).body.questions,
};
const holding = Object.entries(inboxes).filter(([, qs]) => qs.some((q) => q.id === qid));
check("exactly one inbox holds it", holding.length === 1,
  holding.map(([n]) => n).join(","));
check("the holder is who routing chose", holding[0]?.[0] === firstHolder);

/* --- 7. Routing is enforced, not advisory --- */
const notMine = firstHolder === "Alex" ? [alex, alexHdr] : [alex, alexHdr];
const wrongPerson = await json(
  `/api/devices/${notMine[0].deviceId}/questions/${qid}/answer`,
  { method: "POST", headers: notMine[1], body: JSON.stringify({ answer: "Rotate now" }) },
);
check("someone it isn't assigned to cannot answer", wrongPerson.status === 403,
  `${wrongPerson.status}`);

/* --- 8. Escalation moves it along when nobody answers --- */
const before = holding[0][0];
await sleep(4000); // server runs escalateDue every 15s; PAGER_MIN_STEP_MS is short in tests
let moved = null;
for (let i = 0; i < 14 && !moved; i++) {
  await sleep(2000);
  const state = await json(`/api/questions/${qid}/wait`, { headers: agent });
  if (state.body?.assignedTo && state.body.assignedTo !== before) moved = state.body.assignedTo;
}
check("unanswered question escalates to the next person", !!moved,
  moved ? `${before} → ${moved}` : `still with ${before}`);

/* --- 9. The new holder can answer, and we record who --- */
const holderDevice = { Sam: [founder, samHdr], Priya: [priya, priyaHdr], Alex: [alex, alexHdr] }[moved];
if (holderDevice) {
  const answered = await json(
    `/api/devices/${holderDevice[0].deviceId}/questions/${qid}/answer`,
    { method: "POST", headers: holderDevice[1], body: JSON.stringify({ answer: "Rotate now" }) },
  );
  check("the current holder can answer", answered.status === 200);

  const final = await json(`/api/questions/${qid}/wait`, { headers: agent });
  check("agent receives the answer", final.body.answer === "Rotate now");
  check("audit records who answered", final.body.answeredBy === moved,
    `answeredBy=${final.body.answeredBy}`);
}

/* --- 10. A tech question routes somewhere else entirely --- */
const techQ = await json("/api/questions", {
  method: "POST",
  headers: agent,
  body: JSON.stringify({ question: "Bump Node to 24?", tag: "tech", timeoutSeconds: 120 }),
});
check("a different tag picks a different expert", techQ.body.routedTo === "Alex",
  `routed to ${techQ.body.routedTo}`);

console.log(failures === 0 ? "\nAll team checks passed." : `\n${failures} failed.`);
process.exit(failures === 0 ? 0 : 1);
