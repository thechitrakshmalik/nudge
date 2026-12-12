#!/usr/bin/env node
import {
  CONFIG_PATH,
  DEFAULT_SERVER,
  loadConfig,
  saveConfig,
  stripSlash,
} from "./config.js";
import { PagerClient } from "./client.js";
import { runServer } from "./server.js";

const HELP = `
agent-nudge — get nudged on your phone when your agent needs a decision.

  npx agent-nudge pair <CODE> [--server URL]   Pair with the phone app
  npx agent-nudge test                         Send a real nudge and wait for it
  npx agent-nudge status                       Show current pairing
  npx agent-nudge                              Run the MCP server (stdio)

Open the Nudge app on your phone to get a pairing code.
`.trim();

async function main(): Promise<void> {
  const [command, ...rest] = process.argv.slice(2);

  switch (command) {
    case undefined:
      return runServer();
    case "pair":
      return pair(rest);
    case "test":
      return test();
    case "status":
      return status();
    case "-h":
    case "--help":
    case "help":
      console.log(HELP);
      return;
    default:
      console.error(`Unknown command: ${command}\n\n${HELP}`);
      process.exit(1);
  }
}

async function pair(args: string[]): Promise<void> {
  const code = args
    .find((a) => !a.startsWith("-"))
    ?.toUpperCase()
    .replace(/[^A-Z0-9]/g, "");

  if (!code) {
    console.error("Usage: npx agent-nudge pair <CODE> [--server URL]");
    process.exit(1);
  }

  const flagIndex = args.indexOf("--server");
  const server = stripSlash(
    flagIndex >= 0 && args[flagIndex + 1]
      ? args[flagIndex + 1]!
      : (process.env.PAGER_SERVER ?? DEFAULT_SERVER),
  );

  const res = await fetch(`${server}/api/pair`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ code }),
  }).catch((err: Error) => {
    console.error(`Could not reach ${server}: ${err.message}`);
    process.exit(1);
  });

  if (!res.ok) {
    const body = (await res.json().catch(() => ({}))) as { error?: string };
    console.error(
      `Pairing failed: ${body.error ?? res.status}. Codes expire after 10 minutes — generate a fresh one in the app.`,
    );
    process.exit(1);
  }

  const { token, deviceId } = (await res.json()) as {
    token: string;
    deviceId: string;
  };

  saveConfig({ server, token, deviceId });

  console.log(`Paired. Credentials saved to ${CONFIG_PATH}`);
  console.log(`\nAdd Nudge to your agent:\n`);
  console.log(`  claude mcp add nudge -- npx -y agent-nudge\n`);
  console.log(`Or in an MCP config file:\n`);
  console.log(
    JSON.stringify(
      { mcpServers: { nudge: { command: "npx", args: ["-y", "agent-nudge"] } } },
      null,
      2,
    ),
  );
}

async function test(): Promise<void> {
  const config = loadConfig();
  if (!config) {
    console.error("Not paired. Run `npx agent-nudge pair <CODE>` first.");
    process.exit(1);
  }

  const client = new PagerClient(config);
  const started = Date.now();

  console.log(`Paging ${config.server}…`);

  const result = await client.ask({
    question: "Test nudge — did this reach your phone?",
    options: ["Yes, it worked", "Nope"],
    context: "Sent by `agent-nudge test`. Tap either option to finish the check.",
    agent: "agent-nudge test",
    timeoutSeconds: 300,
    onSent: ({ delivered }) => {
      if (delivered > 0) {
        console.log(`Delivered to ${delivered} device(s). Waiting for a tap…`);
        return;
      }
      console.log(
        "\nNo phone is registered for push, so nothing buzzed. Check:\n" +
          "  • Is the Nudge app installed and signed in on your phone?\n" +
          "  • Are notifications allowed for it in Settings → Nudge?\n" +
          "  • Did you pair this machine with a code from that same phone?\n\n" +
          "The question is still in the app inbox — open the app and answer it\n" +
          "there to confirm the rest of the loop works.",
      );
    },
  });

  const elapsed = ((Date.now() - started) / 1000).toFixed(1);

  if (result.status === "answered") {
    console.log(`\nAnswer: "${result.answer}"  (${elapsed}s)`);
    console.log("The full loop works.");
  } else {
    console.error(`\nNo answer (${result.status}) after ${elapsed}s.`);
    process.exit(1);
  }
}

function status(): void {
  const config = loadConfig();
  if (!config) {
    console.log("Not paired. Run `npx agent-nudge pair <CODE>`.");
    return;
  }
  console.log(`Server:  ${config.server}`);
  console.log(`Device:  ${config.deviceId ?? "(unknown)"}`);
  console.log(`Token:   ${config.token.slice(0, 12)}…`);
  console.log(`Config:  ${CONFIG_PATH}`);
}

main().catch((err: Error) => {
  console.error(err.message);
  process.exit(1);
});
