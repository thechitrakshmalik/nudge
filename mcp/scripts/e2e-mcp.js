#!/usr/bin/env node
/* Drives the MCP server the way a real agent would: spawn it over stdio,
   do the JSON-RPC handshake, call ask_human, answer from the "phone",
   and confirm the answer comes back as tool output. */

import { spawn } from "node:child_process";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const BASE = process.env.PAGER_SERVER ?? "http://localhost:8787";
const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");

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

/* ---- set up a paired device without touching ~/.pager ---- */

const reg = await json("/api/devices", { method: "POST", body: "{}" });
const { deviceId, deviceSecret } = reg.body;
const phone = { "x-device-secret": deviceSecret };

const { body: codeBody } = await json(`/api/devices/${deviceId}/pairing-code`, {
  method: "POST",
  headers: phone,
});
const { body: pairBody } = await json("/api/pair", {
  method: "POST",
  body: JSON.stringify({ code: codeBody.code }),
});

const configDir = mkdtempSync(join(tmpdir(), "pager-test-"));
const configPath = join(configDir, "config.json");
writeFileSync(
  configPath,
  JSON.stringify({ server: BASE, token: pairBody.token, deviceId }),
);

/* ---- spawn the MCP server ---- */

const child = spawn("node", [join(root, "dist", "cli.js")], {
  env: {
    ...process.env,
    PAGER_CONFIG: configPath,
    PAGER_SERVER: BASE,
    PAGER_AGENT: "test-agent",
  },
  stdio: ["pipe", "pipe", "pipe"],
});

child.stderr.on("data", (d) => process.stderr.write(`  [mcp] ${d}`));

const pending = new Map();
let buffer = "";

child.stdout.on("data", (chunk) => {
  buffer += chunk.toString();
  let idx;
  while ((idx = buffer.indexOf("\n")) >= 0) {
    const line = buffer.slice(0, idx).trim();
    buffer = buffer.slice(idx + 1);
    if (!line) continue;
    let msg;
    try {
      msg = JSON.parse(line);
    } catch {
      continue;
    }
    if (msg.id != null && pending.has(msg.id)) {
      pending.get(msg.id)(msg);
      pending.delete(msg.id);
    }
  }
});

let nextId = 1;
const rpc = (method, params) =>
  new Promise((res) => {
    const id = nextId++;
    pending.set(id, res);
    child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id, method, params })}\n`);
  });

const notify = (method, params) =>
  child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", method, params })}\n`);

/* ---- the actual test ---- */

try {
  const init = await rpc("initialize", {
    protocolVersion: "2024-11-05",
    capabilities: {},
    clientInfo: { name: "e2e", version: "0" },
  });
  check("MCP handshake succeeds", init.result?.serverInfo?.name === "pager");
  notify("notifications/initialized", {});

  const tools = await rpc("tools/list", {});
  const names = (tools.result?.tools ?? []).map((t) => t.name).sort();
  check("exposes ask_human and notify_human",
    JSON.stringify(names) === JSON.stringify(["ask_human", "notify_human"]),
    names.join(", "));

  const askSchema = tools.result.tools.find((t) => t.name === "ask_human");
  check("ask_human declares its params",
    !!askSchema?.inputSchema?.properties?.question &&
    !!askSchema?.inputSchema?.properties?.options);

  // Fire ask_human; answer it from the phone a moment later.
  const started = Date.now();
  const call = rpc("tools/call", {
    name: "ask_human",
    arguments: {
      question: "Drop the staging database?",
      options: ["Yes, drop it", "No, stop"],
      context: "It has 2 days of seed data.",
      timeout_seconds: 60,
    },
  });

  await new Promise((r) => setTimeout(r, 1200));

  const inbox = await json(`/api/devices/${deviceId}/questions`, { headers: phone });
  const q = inbox.body.questions[0];
  check("question reaches the phone inbox", !!q, q?.question);
  check("agent label is applied", q?.agent === "test-agent", q?.agent);
  check("context is carried through", q?.context === "It has 2 days of seed data.");

  await json(`/api/devices/${deviceId}/questions/${q.id}/answer`, {
    method: "POST",
    headers: phone,
    body: JSON.stringify({ answer: "No, stop" }),
  });

  const result = await call;
  const elapsed = Date.now() - started;
  const text = result.result?.content?.[0]?.text;

  check("ask_human returns the human's answer", text === "No, stop", text);
  check("not flagged as an error", result.result?.isError !== true);
  check("returns soon after the tap", elapsed < 5000, `${elapsed}ms`);

  // notify_human should return without blocking.
  const notifyStart = Date.now();
  const noti = await rpc("tools/call", {
    name: "notify_human",
    arguments: { message: "Build finished." },
  });
  check("notify_human returns immediately",
    Date.now() - notifyStart < 2000 && !!noti.result?.content?.[0]?.text);

  // Timeout path.
  const timeoutCall = await rpc("tools/call", {
    name: "ask_human",
    arguments: { question: "ignored on purpose", timeout_seconds: 30 },
  });
  check("unanswered question reports an error to the agent",
    timeoutCall.result?.isError === true,
    timeoutCall.result?.content?.[0]?.text?.slice(0, 40));
} finally {
  child.kill();
}

console.log(failures === 0 ? "\nAll MCP checks passed." : `\n${failures} check(s) failed.`);
process.exit(failures === 0 ? 0 : 1);
