#!/usr/bin/env node
/* Build a believable team on a running server, so the app can be used the
   way it will actually be used instead of against an empty inbox.
   
   Creates three teammates in three timezones with different expertise,
   pairs an agent, and prints the invite code to join from your phone and
   the token to ask questions with.
   
     node server/scripts/seed-demo-team.js
     PAGER_SERVER=https://your-server node server/scripts/seed-demo-team.js --ask
   
   --ask also files a few questions so the inbox has something in it. */

const BASE = (process.env.PAGER_SERVER ?? "http://localhost:8787").replace(/\/$/, "");
const alsoAsk = process.argv.includes("--ask");

const json = async (path, init = {}) => {
  const res = await fetch(`${BASE}${path}`, {
    ...init,
    headers: { "content-type": "application/json", ...(init.headers ?? {}) },
  });
  const body = await res.json().catch(() => null);
  if (!res.ok) {
    throw new Error(`${init.method ?? "GET"} ${path} → ${res.status} ${JSON.stringify(body)}`);
  }
  return body;
};

const PEOPLE = [
  {
    name: "Priya Raman",
    timezone: "America/Los_Angeles",
    hoursStart: 9,
    hoursEnd: 18,
    tags: ["security", "billing"],
  },
  {
    name: "Alex Weber",
    timezone: "Europe/Berlin",
    hoursStart: 8,
    hoursEnd: 17,
    tags: ["infra", "backend", "db"],
  },
  {
    name: "Jordan Tan",
    timezone: "Asia/Singapore",
    hoursStart: 10,
    hoursEnd: 19,
    tags: ["security", "data"],
  },
];

const hourIn = (timezone) =>
  Number(
    new Intl.DateTimeFormat("en-US", {
      timeZone: timezone,
      hour: "numeric",
      hourCycle: "h23",
    }).format(new Date()),
  );

const awake = (p) => {
  const h = hourIn(p.timezone);
  return p.hoursStart < p.hoursEnd
    ? h >= p.hoursStart && h < p.hoursEnd
    : h >= p.hoursStart || h < p.hoursEnd;
};

/* --- the team ----------------------------------------------------------- */

let inviteCode = null;
const devices = [];

for (const person of PEOPLE) {
  const device = await json("/api/devices", {
    method: "POST",
    body: JSON.stringify({
      name: person.name,
      timezone: person.timezone,
      ...(inviteCode ? { inviteCode } : {}),
    }),
  });

  await json(`/api/devices/${device.deviceId}/profile`, {
    method: "PATCH",
    headers: { "x-device-secret": device.deviceSecret },
    body: JSON.stringify({
      name: person.name,
      timezone: person.timezone,
      hoursStart: person.hoursStart,
      hoursEnd: person.hoursEnd,
      tags: person.tags,
    }),
  });

  devices.push({ ...device, person });

  if (!inviteCode) {
    const status = await json(`/api/devices/${device.deviceId}`, {
      headers: { "x-device-secret": device.deviceSecret },
    });
    inviteCode = status.team.inviteCode;
  }
}

/* --- an agent ----------------------------------------------------------- */

const founder = devices[0];
const code = await json(`/api/devices/${founder.deviceId}/pairing-code`, {
  method: "POST",
  headers: { "x-device-secret": founder.deviceSecret },
});
const paired = await json("/api/pair", {
  method: "POST",
  body: JSON.stringify({ code: code.code }),
});

const ask = (body) =>
  json("/api/questions", {
    method: "POST",
    headers: { authorization: `Bearer ${paired.token}` },
    body: JSON.stringify(body),
  });

if (alsoAsk) {
  await ask({
    agent: "deploy-bot",
    tag: "infra",
    question: "Roll back the 14:02 deploy?",
    context: "Error rate is 4.1% against a 0.3% baseline. Rollback takes 90 seconds.",
    options: ["Roll back", "Hold, I'm looking"],
    timeoutSeconds: 1800,
  });
  await ask({
    agent: "claude-code",
    tag: "security",
    question: "This migration drops the sessions table. Run it?",
    context: "Every signed-in user would be logged out. 11,402 rows.",
    options: ["Run it", "Stop"],
    timeoutSeconds: 1800,
  });
  await ask({
    agent: "support-triage",
    question: "Refund the duplicate charge on invoice 8831?",
    context: "£240, charged twice on 11 Dec. The customer has asked twice.",
    options: ["Refund", "Ask them first"],
    timeoutSeconds: 1800,
  });
}

/* --- what you need ------------------------------------------------------ */

console.log(`\nserver        ${BASE}`);
console.log(`invite code   ${inviteCode}        ← join from the app with this`);
console.log(`agent token   ${paired.token}`);
console.log(`\nteam`);
for (const person of PEOPLE) {
  const state = awake(person) ? "awake" : "asleep";
  const local = String(hourIn(person.timezone)).padStart(2, "0");
  console.log(
    `  ${person.name.padEnd(13)} ${person.tags.join(", ").padEnd(22)} ${state.padEnd(6)} ${local}:00 ${person.timezone}`,
  );
}
if (alsoAsk) console.log(`\n3 questions filed.`);
console.log();
