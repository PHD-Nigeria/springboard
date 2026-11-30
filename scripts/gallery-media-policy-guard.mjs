// Safety checks for scripts/test-gallery-media-policy.mjs, kept in their own module so they can be unit-tested offline.
// Nothing here connects to a database.
import { existsSync } from "node:fs";
import path from "node:path";

/** The only database the Gallery/media SQL tests may run against: the disposable local Supabase stack from supabase/config.toml. */
export const ALLOWED_HOST = "127.0.0.1";
export const ALLOWED_PORT = "20322";
export const ALLOWED_DATABASE_PATH = "/postgres";

/** libpq lets these URL query parameters override the host, port or database written in the URL. */
export const FORBIDDEN_QUERY_PARAMS = ["host", "hostaddr", "port", "dbname", "service", "servicefile"];
/** libpq reads these from the environment; any of them could redirect psql even when the URL looks right. */
export const FORBIDDEN_ENV_VARS = ["PGHOST", "PGHOSTADDR", "PGPORT", "PGSERVICE", "PGSERVICEFILE"];

/** Returns null when the URL and environment are acceptable, otherwise a human-readable reason to refuse. */
export function databaseTargetProblem(url, env = process.env) {
  if (typeof url !== "string" || url.trim() === "") return "no database URL was given";
  let parsed;
  try {
    parsed = new URL(url);
  } catch {
    return "the database URL could not be parsed";
  }
  if (parsed.protocol !== "postgres:" && parsed.protocol !== "postgresql:") return "the URL is not a postgres:// or postgresql:// URL";
  if (/supabase/i.test(parsed.hostname) || /pooler/i.test(parsed.hostname)) return "hosted Supabase host";
  for (const key of FORBIDDEN_QUERY_PARAMS) {
    if (parsed.searchParams.has(key)) return `the URL sets "${key}", which can redirect the connection away from the checked target`;
  }
  if (parsed.hostname !== ALLOWED_HOST) return `host must be exactly ${ALLOWED_HOST}`;
  if (parsed.port !== ALLOWED_PORT) return `port must be exactly ${ALLOWED_PORT}`;
  if (parsed.pathname !== ALLOWED_DATABASE_PATH) return `database must be exactly ${ALLOWED_DATABASE_PATH.slice(1)}`;
  for (const name of FORBIDDEN_ENV_VARS) {
    if (env[name]) return `environment variable ${name} is set and could redirect psql`;
  }
  return null;
}

/** The standalone PostgreSQL 15 client on this Windows machine. Used only when it exists; otherwise psql is looked up on PATH. */
export const WINDOWS_PSQL_PATH = "C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe";

export function resolvePsqlExecutable(exists = existsSync) {
  return exists(WINDOWS_PSQL_PATH) ? WINDOWS_PSQL_PATH : "psql";
}

/** Names of required SQL test files that are not present in `dir`. */
export function findMissingTests(dir, requiredFiles, exists = existsSync) {
  return requiredFiles.filter((file) => !exists(path.join(dir, file)));
}

/** True when every psql option comes before the connection URL and the URL is the final argument (Windows psql ignores options placed after it). */
export function optionsPrecedeUrl(args, url) {
  return args.length >= 2 && args[args.length - 1] === url && args.slice(0, -1).every((a) => a !== url);
}

/** The one diagnostic line printed before each SQL file runs. By construction it never contains the URL, credentials or environment values. */
export function diagnosticLine(psql, file, optionsFirst) {
  return `psql: ${psql} | sql file: ${file} | options precede the connection URL: ${optionsFirst ? "yes" : "NO"}`;
}
