/* Loads .env before any other module reads process.env.
   Must be the first import in index.ts — ES modules evaluate in import order,
   so anything importing this transitively gets the values already populated. */
import { existsSync } from "node:fs";
import { resolve } from "node:path";

for (const candidate of [
  process.env.PAGER_ENV_FILE,
  resolve(process.cwd(), ".env"),
  resolve(process.cwd(), "../.env"),
]) {
  if (candidate && existsSync(candidate)) {
    process.loadEnvFile(candidate);
    break;
  }
}
