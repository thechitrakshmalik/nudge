import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";

export interface PagerConfig {
  server: string;
  token: string;
  deviceId?: string;
}

export const CONFIG_PATH =
  process.env.PAGER_CONFIG ?? join(homedir(), ".pager", "config.json");
export const DEFAULT_SERVER = "http://localhost:8787";

/** Env wins over the config file, so CI and one-off runs don't need pairing. */
export function loadConfig(): PagerConfig | null {
  const envToken = process.env.PAGER_TOKEN;
  const envServer = process.env.PAGER_SERVER;

  let fileConfig: Partial<PagerConfig> = {};
  if (existsSync(CONFIG_PATH)) {
    try {
      fileConfig = JSON.parse(readFileSync(CONFIG_PATH, "utf8"));
    } catch {
      console.error(`[pager] ${CONFIG_PATH} is not valid JSON — ignoring it.`);
    }
  }

  const token = envToken ?? fileConfig.token;
  if (!token) return null;

  return {
    token,
    server: stripSlash(envServer ?? fileConfig.server ?? DEFAULT_SERVER),
    deviceId: fileConfig.deviceId,
  };
}

export function saveConfig(config: PagerConfig): void {
  mkdirSync(dirname(CONFIG_PATH), { recursive: true });
  writeFileSync(CONFIG_PATH, `${JSON.stringify(config, null, 2)}\n`, {
    mode: 0o600,
  });
}

export function stripSlash(url: string): string {
  return url.replace(/\/+$/, "");
}
