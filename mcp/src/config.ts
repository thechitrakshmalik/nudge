import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";

export interface NudgeConfig {
  server: string;
  token: string;
  deviceId?: string;
}

/** Kept as an alias so older imports keep compiling. */
export type PagerConfig = NudgeConfig;

const NUDGE_DIR = join(homedir(), ".nudge");
/** Where the tool was called "pager". Read for migration, never written. */
const LEGACY_PATH = join(homedir(), ".pager", "config.json");

export const CONFIG_PATH =
  process.env.NUDGE_CONFIG ??
  process.env.PAGER_CONFIG ??
  join(NUDGE_DIR, "config.json");

export const DEFAULT_SERVER =
  "https://nudge-production-80eca261.up.railway.app";

function readJson(path: string): Partial<NudgeConfig> {
  if (!existsSync(path)) return {};
  try {
    return JSON.parse(readFileSync(path, "utf8"));
  } catch {
    console.error(`[nudge] ${path} is not valid JSON — ignoring it.`);
    return {};
  }
}

/** Env wins over the config file, so CI and one-off runs don't need pairing. */
export function loadConfig(): NudgeConfig | null {
  const envToken = process.env.NUDGE_TOKEN ?? process.env.PAGER_TOKEN;
  const envServer = process.env.NUDGE_SERVER ?? process.env.PAGER_SERVER;

  // Fall back to the old location so an existing pairing survives the rename.
  const fileConfig = existsSync(CONFIG_PATH)
    ? readJson(CONFIG_PATH)
    : readJson(LEGACY_PATH);

  const token = envToken ?? fileConfig.token;
  if (!token) return null;

  return {
    token,
    server: stripSlash(envServer ?? fileConfig.server ?? DEFAULT_SERVER),
    deviceId: fileConfig.deviceId,
  };
}

export function saveConfig(config: NudgeConfig): void {
  mkdirSync(dirname(CONFIG_PATH), { recursive: true });
  writeFileSync(CONFIG_PATH, `${JSON.stringify(config, null, 2)}\n`, {
    mode: 0o600,
  });
}

export function stripSlash(url: string): string {
  return url.replace(/\/+$/, "");
}
