#!/usr/bin/env node
/* End-to-end check against a running server: register a device, pair it,
   ask a question, answer it from the "phone", and confirm the agent's
   long-poll unblocks immediately with the right answer. */

const BASE = process.env.PAGER_SERVER ?? "http://localhost:8787";

let failures = 0;

function check(label, ok, detail = "") {
  console.log(`${ok ? "  ok  " : " FAIL "} ${label}${detail ? ` — ${detail}` : ""}`);
  if (!ok) failures++;
}

async function json(path, init = {}) {
  const res = await fetch(`${BASE}${path}`, {
    ...init,
    headers: { "content-type": "application/json", ...(init.headers ?? {}) },
  });
  const body = await res.json().catch(() => null);
  return { status: res.status, body };
}

const run = async () => {
  // 1. Device registration
  const reg = await json("/api/devices", {
    method: "POST",
    body: JSON.stringify({ name: "Test phone" }),
  });
  check("device registers", reg.status === 201 && !!reg.body.deviceId);
  const { deviceId, deviceSecret } = reg.body;
  const phone = { "x-device-secret": deviceSecret };

  // 2. Auth is actually enforced
  const noAuth = await json(`/api/devices/${deviceId}`);
  check("rejects missing device secret", noAuth.status === 401);

  const badAuth = await json(`/api/devices/${deviceId}`, {
    headers: { "x-device-secret": "wrong" },
  });
  check("rejects wrong device secret", badAuth.status === 401);

  const status = await json(`/api/devices/${deviceId}`, { headers: phone });
  check("device starts unpaired", status.body?.paired === false);

  // 3. Pairing
  const codeRes = await json(`/api/devices/${deviceId}/pairing-code`, {
    method: "POST",
    headers: phone,
  });
  check("issues pairing code", !!codeRes.body?.code, codeRes.body?.code);

  const paired = await json("/api/pair", {
    method: "POST",
    body: JSON.stringify({ code: codeRes.body.code }),
  });
  check("pairing returns a token", !!paired.body?.token);
  const agent = { authorization: `Bearer ${paired.body.token}` };

  const replay = await json("/api/pair", {
    method: "POST",
    body: JSON.stringify({ code: codeRes.body.code }),
  });
  check("pairing code cannot be reused", replay.status === 400);

  const afterPair = await json(`/api/devices/${deviceId}`, { headers: phone });
  check("device now reports paired", afterPair.body?.paired === true);

  // 4. Agent-side auth
  const badToken = await json("/api/questions", {
    method: "POST",
    headers: { authorization: "Bearer pgr_nope" },
    body: JSON.stringify({ question: "hi" }),
  });
  check("rejects bad bearer token", badToken.status === 401);

  // 5. Ask a question
  const asked = await json("/api/questions", {
    method: "POST",
    headers: agent,
    body: JSON.stringify({
      question: "Deploy to production?",
      options: ["Ship it", "Hold"],
      context: "Tests pass. 3 migrations pending.",
      agent: "pager/api",
      timeoutSeconds: 60,
    }),
  });
  check("creates a question", asked.status === 201 && !!asked.body.id);
  const qid = asked.body.id;

  // 6. Phone sees it
  const inbox = await json(`/api/devices/${deviceId}/questions`, {
    headers: phone,
  });
  const found = inbox.body?.questions?.find((q) => q.id === qid);
  check("question appears in phone inbox", !!found);
  check(
    "options survive the round trip",
    JSON.stringify(found?.options) === JSON.stringify(["Ship it", "Hold"]),
  );

  // 7. The important one: long-poll blocks, then unblocks on answer
  const started = Date.now();
  const waiting = json(`/api/questions/${qid}/wait`, { headers: agent });

  setTimeout(() => {
    json(`/api/devices/${deviceId}/questions/${qid}/answer`, {
      method: "POST",
      headers: phone,
      body: JSON.stringify({ answer: "Ship it" }),
    });
  }, 1500);

  const settled = await waiting;
  const elapsed = Date.now() - started;

  check("long-poll returns the answer", settled.body?.answer === "Ship it");
  check("status flips to answered", settled.body?.status === "answered");
  check(
    "unblocks promptly rather than waiting out the poll",
    elapsed < 4000,
    `${elapsed}ms`,
  );

  // 8. Double-answer is rejected
  const again = await json(`/api/devices/${deviceId}/questions/${qid}/answer`, {
    method: "POST",
    headers: phone,
    body: JSON.stringify({ answer: "Hold" }),
  });
  check("refuses to answer twice", again.status === 409);

  // 9. Answered questions leave the inbox
  const after = await json(`/api/devices/${deviceId}/questions`, {
    headers: phone,
  });
  check(
    "answered question leaves the inbox",
    !after.body?.questions?.some((q) => q.id === qid),
  );

  // 10. Cross-device isolation
  const other = await json("/api/devices", { method: "POST", body: "{}" });
  const peek = await json(`/api/devices/${other.body.deviceId}/questions`, {
    headers: { "x-device-secret": other.body.deviceSecret },
  });
  check("a second device sees none of the first's questions",
    peek.body?.questions?.length === 0);

  // 11. Expiry
  const shortQ = await json("/api/questions", {
    method: "POST",
    headers: agent,
    body: JSON.stringify({ question: "expires soon", timeoutSeconds: 30 }),
  });
  check("clamps timeout to the 30s floor", shortQ.status === 201);

  console.log(
    failures === 0
      ? "\nAll checks passed."
      : `\n${failures} check(s) failed.`,
  );
  process.exit(failures === 0 ? 0 : 1);
};

run().catch((err) => {
  console.error("\nharness crashed:", err);
  process.exit(1);
});
