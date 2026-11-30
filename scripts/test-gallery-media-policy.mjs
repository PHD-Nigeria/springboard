// Runs supabase/tests/gallery_media_security.test.sql and gallery_media_replacement.test.sql against the DISPOSABLE local
// Supabase stack only. Required env:
//   GALLERY_TEST_DATABASE_URL            exactly postgresql://<user>:<password>@127.0.0.1:20322/postgres (checks: gallery-media-policy-guard.mjs)
//   GALLERY_TEST_CONFIRM_DISPOSABLE=yes
// The SQL rolls back, but it writes fixtures inside its transaction, so it must never reach a hosted project.
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { databaseTargetProblem, diagnosticLine, findMissingTests, optionsPrecedeUrl, resolvePsqlExecutable } from "./gallery-media-policy-guard.mjs";

const url = process.env.GALLERY_TEST_DATABASE_URL;
if (!url || process.env.GALLERY_TEST_CONFIRM_DISPOSABLE !== "yes") {
  console.error("Set GALLERY_TEST_DATABASE_URL (local disposable database) and GALLERY_TEST_CONFIRM_DISPOSABLE=yes. Nothing was run.");
  process.exit(2);
}
const problem = databaseTargetProblem(url);
if (problem) {
  console.error(`Refusing to run: ${problem}. This test only runs against the disposable local Supabase database (127.0.0.1:20322/postgres).`);
  process.exit(2);
}
const dir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../supabase/tests");
// Every file listed here is mandatory. The G5 grants proposal test is intentionally NOT part of this list.
const REQUIRED_TESTS = ["gallery_media_security.test.sql", "gallery_media_replacement.test.sql"];
const missing = findMissingTests(dir, REQUIRED_TESTS);
if (missing.length > 0) {
  for (const file of missing) console.error(`MISSING required test file: supabase/tests/${file}`);
  console.error("Refusing to run: a required test file is missing, so a pass would be meaningless. Nothing was run.");
  process.exit(2);
}
for (const file of REQUIRED_TESTS) {
  const full = path.join(dir, file);
  const psql = resolvePsqlExecutable();
  const args = ["-X", "-v", "ON_ERROR_STOP=1", "-q", "-f", full, url];
  const optionsFirst = optionsPrecedeUrl(args, url);
  console.log(diagnosticLine(psql, file, optionsFirst));
  if (!optionsFirst) { console.error("Refusing to run: psql options must precede the connection URL. Nothing was run."); process.exit(2); }
  // Non-interactive by construction: no shell, and stdin is closed, so psql can never wait at a prompt (it also never reads psqlrc: -X).
  const r = spawnSync(psql, args, { stdio: ["ignore", "inherit", "inherit"], shell: false, cwd: path.resolve(dir, "../..") });
  if (r.error) { console.error(`psql could not be executed (${psql}): ${r.error.message}`); process.exit(2); }
  if (r.status !== 0) { console.error(`FAILED: ${file} (exit ${r.status === null ? `signal ${r.signal}` : r.status})`); process.exit(r.status || 1); }
  console.log(`PASSED: ${file}`);
}
console.log(`All ${REQUIRED_TESTS.length} required gallery/media test files passed.`);
