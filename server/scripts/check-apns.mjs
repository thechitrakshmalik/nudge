#!/usr/bin/env node
/* Proves the APNs credentials authenticate with Apple.
   Sends to a deliberately invalid device token: Apple answers
   BadDeviceToken only AFTER accepting the signed JWT, so that reply means
   the team id, key id and .p8 are all correct. InvalidProviderToken means
   they are not. No real device needed. */
import "../dist/env.js";
const { sendApns, apnsConfigured } = await import("../dist/apns.js");

if (!apnsConfigured) {
  console.log("not configured — APNS_TEAM_ID, APNS_KEY_ID or the key is missing");
  process.exit(1);
}

const result = await sendApns("0".repeat(64), {
  title: "credential check",
  body: "never delivered",
});

console.log(`status: ${result.status}   reason: ${result.reason ?? "-"}`);
console.log();

switch (result.reason) {
  case "BadDeviceToken":
  case "DeviceTokenNotForTopic":
    console.log("PASS — Apple accepted the signed token.");
    console.log("Team ID, Key ID and .p8 are all correct; only the fake");
    console.log("device token was rejected, which is the point of the test.");
    break;
  case "InvalidProviderToken":
  case "ExpiredProviderToken":
    console.log("FAIL — Apple rejected the signature.");
    console.log("One of APNS_TEAM_ID, APNS_KEY_ID or the .p8 is wrong.");
    break;
  case "MissingTopic":
  case "TopicDisallowed":
    console.log("FAIL — the topic is wrong. APNS_TOPIC must be the bundle id.");
    break;
  default:
    console.log("Unexpected — see the reason above.");
}

// The client keeps its HTTP/2 session open on purpose, which is right for a
// long-lived server and wrong for a one-shot script.
process.exit(result.reason === "BadDeviceToken" || result.reason === "DeviceTokenNotForTopic" ? 0 : 1);
