// Offline tests for the safety checks of scripts/test-gallery-media-policy.mjs. No database is contacted: the child-process cases
// below only use inputs that make the runner refuse BEFORE psql would be spawned, and the rest call the pure functions.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { databaseTargetProblem, diagnosticLine, findMissingTests, optionsPrecedeUrl, resolvePsqlExecutable, WINDOWS_PSQL_PATH } from "./gallery-media-policy-guard.mjs";

const GOOD = "postgresql://postgres:postgres@127.0.0.1:20322/postgres";
const noEnv = {};

// ---- acceptance: exactly 127.0.0.1:20322/postgres
assert.equal(databaseTargetProblem(GOOD, noEnv), null, "the exact local Supabase endpoint is accepted");
assert.equal(databaseTargetProblem("postgres://postgres:postgres@127.0.0.1:20322/postgres", noEnv), null, "postgres:// scheme is accepted too");

// ---- rejection: other ports, hosts, database names, schemes, junk
const rejected = {
  "other local port (5432)": "postgresql://postgres:x@127.0.0.1:5432/postgres",
  "other local port (20321, the API)": "postgresql://postgres:x@127.0.0.1:20321/postgres",
  "no port": "postgresql://postgres:x@127.0.0.1/postgres",
  "localhost host": "postgresql://postgres:x@localhost:20322/postgres",
  "IPv6 loopback": "postgresql://postgres:x@[::1]:20322/postgres",
  "other loopback address": "postgresql://postgres:x@127.0.0.2:20322/postgres",
  "remote host": "postgresql://postgres:x@db.example.com:20322/postgres",
  "hosted Supabase host": "postgresql://postgres:x@db.abcdefgh.supabase.co:5432/postgres",
  "Supabase pooler host": "postgresql://postgres:x@aws-0-eu.pooler.supabase.com:6543/postgres",
  "other database name": "postgresql://postgres:x@127.0.0.1:20322/other",
  "database name with suffix": "postgresql://postgres:x@127.0.0.1:20322/postgres2",
  "no database": "postgresql://postgres:x@127.0.0.1:20322",
  "trailing slash path": "postgresql://postgres:x@127.0.0.1:20322/postgres/",
  "not a postgres scheme": "http://127.0.0.1:20322/postgres",
  "unparseable": "not a url",
  "empty": "",
};
for (const [label, url] of Object.entries(rejected)) {
  assert.notEqual(databaseTargetProblem(url, noEnv), null, `rejected: ${label}`);
}
assert.notEqual(databaseTargetProblem(undefined, noEnv), null, "rejected: undefined");
assert.match(databaseTargetProblem(rejected["hosted Supabase host"], noEnv), /hosted Supabase/);
assert.match(databaseTargetProblem(rejected["other local port (5432)"], noEnv), /20322/);
assert.match(databaseTargetProblem(rejected["other database name"], noEnv), /postgres/);

// ---- rejection: connection overrides in the URL query string
for (const param of ["host", "hostaddr", "service", "servicefile", "port", "dbname"]) {
  const url = `${GOOD}?${param}=elsewhere`;
  assert.match(databaseTargetProblem(url, noEnv) ?? "", new RegExp(`"${param}"`), `URL override rejected: ${param}`);
}
assert.notEqual(databaseTargetProblem(`${GOOD}?host=db.abc.supabase.co`, noEnv), null);
assert.notEqual(databaseTargetProblem(`${GOOD}?port=5432`, noEnv), null);

// ---- rejection: connection-redirection environment variables (the URL itself is fine)
for (const name of ["PGHOST", "PGHOSTADDR", "PGPORT", "PGSERVICE", "PGSERVICEFILE"]) {
  assert.match(databaseTargetProblem(GOOD, { [name]: "x" }) ?? "", new RegExp(name), `environment override rejected: ${name}`);
}
assert.equal(databaseTargetProblem(GOOD, { PGHOST: "" }), null, "an empty variable is not an override");

// ---- missing SQL test files
{
  const dir = mkdtempSync(path.join(tmpdir(), "gm-guard-"));
  try {
    const required = ["a.test.sql", "b.test.sql"];
    assert.deepEqual(findMissingTests(dir, required), required, "both missing in an empty directory");
    writeFileSync(path.join(dir, "a.test.sql"), "select 1;");
    assert.deepEqual(findMissingTests(dir, required), ["b.test.sql"], "one missing is reported");
    writeFileSync(path.join(dir, "b.test.sql"), "select 1;");
    assert.deepEqual(findMissingTests(dir, required), [], "none missing when both exist");
    mkdirSync(path.join(dir, "c.test.sql"));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

// ---- psql executable resolution
assert.equal(resolvePsqlExecutable(() => true), WINDOWS_PSQL_PATH, "the PostgreSQL 15 client is preferred when it exists");
assert.equal(WINDOWS_PSQL_PATH, "C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe");
assert.equal(resolvePsqlExecutable(() => false), "psql", "otherwise the PATH lookup is used");
const seen = [];
resolvePsqlExecutable((p) => { seen.push(p); return false; });
assert.deepEqual(seen, [WINDOWS_PSQL_PATH], "only that one path is probed; nothing is installed or searched");

// ---- the runner itself: refuses before psql, and its guarantees are still in the source
const here = path.dirname(fileURLToPath(import.meta.url));
const runner = path.join(here, "test-gallery-media-policy.mjs");
function runRunner(env) {
  return spawnSync(process.execPath, [runner], { env: { PATH: process.env.PATH ?? "" , ...env }, encoding: "utf8" });
}
{
  const noConfirm = runRunner({ GALLERY_TEST_DATABASE_URL: GOOD });
  assert.equal(noConfirm.status, 2, "missing confirmation: refuses");
  assert.match(noConfirm.stderr, /Nothing was run/);
  const wrongConfirm = runRunner({ GALLERY_TEST_DATABASE_URL: GOOD, GALLERY_TEST_CONFIRM_DISPOSABLE: "true" });
  assert.equal(wrongConfirm.status, 2, "confirmation must be exactly 'yes'");
  const noUrl = runRunner({ GALLERY_TEST_CONFIRM_DISPOSABLE: "yes" });
  assert.equal(noUrl.status, 2, "missing URL: refuses");
  for (const bad of [rejected["other local port (5432)"], rejected["localhost host"], rejected["other database name"], `${GOOD}?host=x`]) {
    const r = runRunner({ GALLERY_TEST_DATABASE_URL: bad, GALLERY_TEST_CONFIRM_DISPOSABLE: "yes" });
    assert.equal(r.status, 2, `runner refuses ${bad.replace(/:\/\/.*@/, "://***@")}`);
    assert.match(r.stderr, /Refusing to run/);
    assert.ok(!/RUNNING:/.test(r.stdout), "no SQL file was started");
  }
  const withOverride = runRunner({ GALLERY_TEST_DATABASE_URL: GOOD, GALLERY_TEST_CONFIRM_DISPOSABLE: "yes", PGHOSTADDR: "10.0.0.1" });
  assert.equal(withOverride.status, 2, "runner refuses a connection-redirection environment variable");
  assert.match(withOverride.stderr, /PGHOSTADDR/);
}
{
  const src = readFileSync(runner, "utf8");
  assert.ok(src.includes('process.env.GALLERY_TEST_CONFIRM_DISPOSABLE !== "yes"'), "explicit confirmation is still required");
  assert.ok(src.includes('"ON_ERROR_STOP=1"'), "ON_ERROR_STOP=1 is still passed to psql");
  assert.ok(src.includes('["gallery_media_security.test.sql", "gallery_media_replacement.test.sql"]'), "both SQL files are mandatory");
  assert.ok(/if \(r\.status !== 0\) \{.*process\.exit\(r\.status \|\| 1\)/.test(src), "the first failing file stops the run");
  assert.ok(src.includes("findMissingTests(dir, REQUIRED_TESTS)") && src.includes("process.exit(2)"), "a missing SQL file refuses to run");
  assert.ok(!/--single-transaction|["']-1["']/.test(src), "no single-transaction flag: the SQL files own their begin/rollback");
  assert.ok(src.includes("resolvePsqlExecutable()"), "psql is resolved through the guard module");
  // psql option order: every option precedes the connection URL (Windows psql ignores options placed after it and goes interactive)
  assert.ok(src.includes('const args = ["-X", "-v", "ON_ERROR_STOP=1", "-q", "-f", full, url];'), "exact psql argument array: -X -v ON_ERROR_STOP=1 -q -f <file> <url>");
  assert.ok(src.includes("spawnSync(psql, args,"), "that array is what is spawned");
  assert.equal([...src.matchAll(/spawnSync\(/g)].length, 1, "exactly one psql invocation");
  assert.ok(!src.includes("[url,"), "the URL is never the first argument");
  // non-interactive: no shell, stdin closed, immediate failure on a spawn error or non-zero exit
  assert.ok(src.includes('stdio: ["ignore", "inherit", "inherit"]'), "stdin is closed, so psql can never wait at a prompt");
  assert.ok(src.includes("shell: false") && !/shell:\s*true/.test(src) && !/\bexec(Sync)?\(/.test(src), "no shell invocation");
  assert.ok(/if \(r\.error\) \{.*process\.exit\(2\)/.test(src), "a psql that cannot be executed fails immediately");
  assert.ok(/if \(r\.status !== 0\) \{.*process\.exit\(r\.status \|\| 1\)/.test(src), "a non-zero exit stops the run at once");
  assert.ok(src.indexOf("if (!optionsFirst)") < src.indexOf("spawnSync(psql"), "option order is verified before anything is spawned");
  // diagnostics: executable, file name and the option-order confirmation only; never the URL or environment
  const logLines = src.split("\n").filter((l) => /console\.(log|error)\(/.test(l));
  for (const l of logLines) {
    assert.ok(!/\burl\b/.test(l.replace(/GALLERY_TEST_DATABASE_URL/g, "")), `a log line must not mention the URL variable: ${l.trim()}`);
    assert.ok(!/process\.env|\benv\b/.test(l), `a log line must not print the environment: ${l.trim()}`);
  }
}

// ---- helpers: option order and diagnostic line
{
  const url = GOOD;
  assert.equal(optionsPrecedeUrl(["-X", "-v", "ON_ERROR_STOP=1", "-q", "-f", "x.sql", url], url), true);
  assert.equal(optionsPrecedeUrl([url, "-X", "-f", "x.sql"], url), false, "URL first is rejected");
  assert.equal(optionsPrecedeUrl(["-X", url, "-f", "x.sql"], url), false, "options after the URL are rejected");
  assert.equal(optionsPrecedeUrl([url], url), false);
  const line = diagnosticLine(WINDOWS_PSQL_PATH, "gallery_media_security.test.sql", true);
  assert.equal(line, `psql: ${WINDOWS_PSQL_PATH} | sql file: gallery_media_security.test.sql | options precede the connection URL: yes`);
  assert.ok(!/postgres(ql)?:\/\/|20322|127\.0\.0\.1|password/i.test(line), "the diagnostic never contains the URL or credentials");
  assert.match(diagnosticLine("psql", "f.sql", false), /: NO$/);
  // resolution at the exact verified Windows path
  assert.equal(resolvePsqlExecutable((p) => p === "C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe"), "C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe");
}
console.log("gallery media policy guard tests passed");
