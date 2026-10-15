import { randomBytes, randomUUID, timingSafeEqual } from "node:crypto";

/** Unambiguous alphabet — no O/0, I/1, so codes survive being read off a screen. */
const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

export function uuid(): string {
  return randomUUID();
}

export function secret(bytes = 32): string {
  return randomBytes(bytes).toString("base64url");
}

export function apiToken(): string {
  return `pgr_${randomBytes(24).toString("base64url")}`;
}

export function pairingCode(length = 6): string {
  const buf = randomBytes(length);
  let out = "";
  for (let i = 0; i < length; i++) {
    out += CODE_ALPHABET[buf[i]! % CODE_ALPHABET.length];
  }
  return out;
}

/** Constant-time string compare that tolerates length mismatch. */
export function safeEqual(a: string, b: string): boolean {
  const bufA = Buffer.from(a);
  const bufB = Buffer.from(b);
  if (bufA.length !== bufB.length) return false;
  return timingSafeEqual(bufA, bufB);
}
