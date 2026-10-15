#!/usr/bin/env node
/**
 * Generates a VAPID keypair and writes it to .env at the repo root.
 * Existing keys are left alone — rotating them invalidates every
 * push subscription already stored.
 */
import webpush from "web-push";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const envPath = resolve(root, ".env");

const existing = existsSync(envPath) ? readFileSync(envPath, "utf8") : "";
if (existing.includes("VAPID_PRIVATE_KEY=")) {
  console.log("VAPID keys already present in .env — leaving them alone.");
  process.exit(0);
}

const { publicKey, privateKey } = webpush.generateVAPIDKeys();

const block = [
  existing.trimEnd(),
  "",
  "# Web Push (VAPID). Rotating these invalidates all existing subscriptions.",
  `VAPID_PUBLIC_KEY=${publicKey}`,
  `VAPID_PRIVATE_KEY=${privateKey}`,
  "VAPID_SUBJECT=mailto:hello@pager.dev",
  "",
].join("\n");

writeFileSync(envPath, block.replace(/^\n+/, ""));
console.log(`Wrote VAPID keys to ${envPath}`);
