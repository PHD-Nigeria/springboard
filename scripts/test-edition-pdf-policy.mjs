// Runs supabase/tests/edition_pdfs_storage_policy.test.sql and publications_pdf_path_unique.test.sql against a DISPOSABLE local PostgreSQL only.
// Required env: EDITION_PDF_TEST_DATABASE_URL (postgres URL, host must be local) and
//               EDITION_PDF_TEST_CONFIRM_DISPOSABLE=yes
// The SQL rolls back, but it writes fixtures inside its transaction, so it must never reach a hosted project.
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import path from "node:path";

const url = process.env.EDITION_PDF_TEST_DATABASE_URL;
if (!url || process.env.EDITION_PDF_TEST_CONFIRM_DISPOSABLE !== "yes") {
  console.error("Set EDITION_PDF_TEST_DATABASE_URL (local disposable database) and EDITION_PDF_TEST_CONFIRM_DISPOSABLE=yes. Nothing was run.");
  process.exit(2);
}
let host = "";
try {
  const u = new URL(url);
  host = u.hostname;
  if (/supabase\.(co|com|net)$/i.test(host) || /pooler/i.test(host) || /supabase/i.test(host)) throw new Error("hosted Supabase host");
  const local = host === "localhost" || host === "127.0.0.1" || host === "::1" || host === "[::1]" || host === "" ;
  if (!local && !(u.searchParams.get("host") || "").startsWith("/")) throw new Error("host is not local");
} catch (e) {
  // a unix-socket style URL (postgresql:///db?host=/path) has an empty hostname and is accepted above
  console.error(`Refusing to run: ${e.message}. This test only runs against a disposable local database.`);
  process.exit(2);
}
const dir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../supabase/tests");
for (const file of ["edition_pdfs_storage_policy.test.sql", "publications_pdf_path_unique.test.sql"]) {
  const r = spawnSync("psql", [url, "-v", "ON_ERROR_STOP=1", "-q", "-f", path.join(dir, file)], { stdio: "inherit" });
  if (r.error) { console.error(`psql not available: ${r.error.message}`); process.exit(2); }
  if (r.status !== 0) { console.error(`FAILED: ${file}`); process.exit(r.status ?? 1); }
}
