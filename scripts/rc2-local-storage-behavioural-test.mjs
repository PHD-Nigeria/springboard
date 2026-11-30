#!/usr/bin/env node
/**
 * RC2 local Storage behavioural test (DR-00 evidence). PREPARED, NOT YET AUTHORISED TO RUN against a database.
 *
 * Talks to the genuine LOCAL Supabase HTTP API only (http://127.0.0.1:20321: Auth, PostgREST and Storage) through
 * @supabase/supabase-js, the same client calls the baseline application makes. It never uses SQL, never resets or
 * migrates anything, never changes a policy, and refuses any other host. See docs/release/rc2-local-storage-behavioural-test-plan.md.
 *
 *   node scripts/rc2-local-storage-behavioural-test.mjs --dry-run              (no network; checks guards, lists the plan)
 *   node scripts/rc2-local-storage-behavioural-test.mjs                        (runs; needs the environment below)
 *   node scripts/rc2-local-storage-behavioural-test.mjs --cleanup-only <manifest.json>
 *
 * Environment (never printed): RC2_LOCAL_CONFIRM=yes, RC2_LOCAL_ANON_KEY, RC2_LOCAL_SERVICE_KEY (from `npx supabase status -o env`).
 * Everything it creates is recorded in a manifest in the OS temp folder BEFORE it is created. Cleanup deletes only manifest entries
 * whose object name carries the diagnostic marker, removes objects through the Storage API (never SQL DELETE), checks each removal
 * response, and verifies absence afterwards.
 */
import { createClient } from "@supabase/supabase-js";
import { randomBytes } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

export const API_URL = "http://127.0.0.1:20321";
export const MARKER = "d1a60000"; // first UUID group of every object this test creates
export const OBJECT_NAME_RE = /^uploads\/d1a60000-[0-9a-f]{4}-4[0-9a-f]{3}-8[0-9a-f]{3}-[0-9a-f]{12}\.[A-Za-z0-9]{1,5}$/;
export const BUCKET_IDS = { public: "media-public", private: "media-private" };
export const TEST_EMAIL_RE = /^rc2-diag-[0-9a-f]{8}-(admin|editor|contributor|viewer|demotee|cleaner)@invalid\.example$/;

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const hex = (n) => randomBytes(Math.ceil(n / 2)).toString("hex").slice(0, n);
const RUN = hex(8);

// Tiny payloads. Storage does not inspect content; the declared content type is what its bucket rules see.
const BYTES = {
  png: Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==", "base64"),
  jpeg: Buffer.from("/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=", "base64"),
  webp: Buffer.from("UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA==", "base64"),
  bin: Buffer.from("rc2-diagnostic", "utf8"),
};

export function newObjectName(ext) {
  return `uploads/${MARKER}-${hex(4)}-4${hex(3)}-8${hex(3)}-${hex(12)}.${ext}`;
}
export function isDiagnosticObject(name) {
  return typeof name === "string" && OBJECT_NAME_RE.test(name);
}

/** The refusal rules. Returns a list of problems (empty = proceed). Never includes a key value. */
export function guardProblems(env, requireKeys = true) {
  const problems = [];
  if (env.RC2_LOCAL_CONFIRM !== "yes") problems.push("RC2_LOCAL_CONFIRM=yes is required.");
  for (const name of ["SUPABASE_URL", "NEXT_PUBLIC_SUPABASE_URL"]) {
    if (env[name] && env[name] !== API_URL) problems.push(`${name} is set to something other than the local API; it is ignored, but unset it to be safe.`);
  }
  if (env.NODE_USE_ENV_PROXY || /use-env-proxy/.test(env.NODE_OPTIONS ?? "")) problems.push("Node is set to route fetch through proxy environment variables; unset NODE_USE_ENV_PROXY and --use-env-proxy so requests cannot leave 127.0.0.1.");
  if (requireKeys) {
    for (const [name, role] of [["RC2_LOCAL_ANON_KEY", "anon"], ["RC2_LOCAL_SERVICE_KEY", "service_role"]]) {
      const key = env[name];
      if (!key) { problems.push(`${name} is not set.`); continue; }
      if (!key.startsWith("eyJ")) { problems.push(`${name} is not a JWT-shaped local key; refusing (this script accepts only the local stack's keys).`); continue; }
      try {
        const payload = JSON.parse(Buffer.from(key.split(".")[1], "base64url").toString("utf8"));
        if (payload.iss !== "supabase-demo") problems.push(`${name} was not issued by the local development stack (iss is not supabase-demo); refusing.`);
        if (payload.role !== role) problems.push(`${name} does not carry the '${role}' role (keys swapped?); refusing.`);
      } catch { problems.push(`${name} could not be decoded; refusing.`); }
    }
  }
  return problems;
}

const results = [];
const layerOf = (step = "") => step.startsWith("create URL") ? "policy decision at signed-URL creation"
  : step.startsWith("upload") ? "token or Storage rule at upload"
  : step.startsWith("complete") ? "database completion (media row: trigger or RLS)"
  : step.startsWith("baseline rollback") ? "removal (delete policy)" : "n/a";
function record(r) {
  r = { ...r, layer: layerOf(r.step) };
  results.push({ ...r });
  const line = `${(r.id || "").padEnd(8)} ${(r.actor || "").padEnd(12)} ${(r.step || "").padEnd(22)} ${r.outcome || ""}`;
  console.log(line.trimEnd());
}
const errInfo = (e) => (e ? { status: String(e.statusCode ?? e.status ?? e.code ?? ""), message: String(e.message ?? e) } : null);
const removalConfirmed = (data, error, p) => !error && Array.isArray(data) && data.some((x) => x?.name === p || x?.name === p.slice(p.lastIndexOf("/") + 1));

export const PLAN = [
  { id: "A1-A8", what: "Admin, baseline flow on media-public: .jpg .png .webp (matching MIME); .JPG .jpeg .PNG (matching MIME); .jpg/image/png and .png/image/jpeg mismatches. Steps: signed URL, upload, object exists, media row insert (baseline fields), baseline rollback remove on failure." },
  { id: "A9-A10", what: "Admin, Storage layer only: video/mp4 .mp4 and text/plain .jpg on media-public (bucket MIME rules)." },
  { id: "N1-N9", what: "Contributor, editor, viewer: signed URL on media-public (baseline), on media-private with a contract name, and on media-private with an old-style .JPG name; if a token is issued, try the upload." },
  { id: "C1-C3", what: "Tokens: a token issued while admin, used after the user is demoted (C1, inference test only, see plan); an admin token used with no session (C2); the same token a second time (C3)." },
  { id: "D1-D6", what: "Existing media (service-seeded): anon public URL and row visibility for a public and a private object; contributor and viewer createSignedUrl on the private object." },
  { id: "CLEAN", what: "Remove media rows, then objects (Storage API, response checked), then users; verify absence." },
];

// ---------------------------------------------------------------- run state
let manifest = { run: RUN, users: [], objects: [], mediaIds: [] };
let manifestPath = path.join(os.tmpdir(), `rc2-diag-${RUN}.manifest.json`);
const saveManifest = () => fs.writeFileSync(manifestPath, JSON.stringify(manifest, null, 2));
const mk = (key) => createClient(API_URL, key, { auth: { persistSession: false, autoRefreshToken: false } });
const bodyFor = (ext) => ({ png: BYTES.png, webp: BYTES.webp, jpg: BYTES.jpeg, jpeg: BYTES.jpeg }[ext.toLowerCase()] ?? BYTES.bin);

async function objectExists(svc, bucket, p) {
  const leaf = p.slice(p.lastIndexOf("/") + 1);
  const { data, error } = await svc.storage.from(bucket).list("uploads", { search: leaf, limit: 100 });
  if (error) throw new Error(`existence check failed: ${error.message}`);
  return data.some((e) => e.name === leaf);
}

async function makeUser(svc, anonKey, label, role) {
  const email = `rc2-diag-${RUN}-${label}@invalid.example`;
  const password = randomBytes(18).toString("base64url"); // never printed or stored
  const entry = { id: null, email };
  manifest.users.push(entry); saveManifest();
  const created = await svc.auth.admin.createUser({ email, password, email_confirm: true });
  if (created.error) throw new Error(`createUser ${label}: ${created.error.message}`);
  entry.id = created.data.user.id; saveManifest();
  const upd = await svc.from("profiles").update({ role }).eq("id", entry.id).select("id, role").single();
  if (upd.error || upd.data?.role !== role) throw new Error(`LIMITATION: the API could not establish role '${role}' for ${label} (${upd.error?.message ?? "profile row missing or role unchanged"}). This script has no SQL fallback; stopping and cleaning up.`);
  const client = mk(anonKey);
  const s = await client.auth.signInWithPassword({ email, password });
  if (s.error) throw new Error(`sign-in ${label}: ${s.error.message}`);
  return { label, role, id: entry.id, email, client };
}

// ---------------------------------------------------------------- A: baseline admin upload flow
async function baselineFlow(svc, user, id, ext, contentType, completion) {
  const bucket = BUCKET_IDS.public;
  const p = newObjectName(ext);
  manifest.objects.push({ bucket, path: p }); saveManifest();
  const u = await user.client.storage.from(bucket).createSignedUploadUrl(p);
  if (!u.data?.token) { record({ id, actor: user.label, step: "create URL", outcome: `denied ${JSON.stringify(errInfo(u.error))}`, tokenIssued: false, objectCreated: false }); return; }
  const up = await user.client.storage.from(bucket).uploadToSignedUrl(p, u.data.token, bodyFor(ext), { contentType });
  const created = await objectExists(svc, bucket, p);
  record({ id, actor: user.label, step: "upload", outcome: up.error ? `rejected ${JSON.stringify(errInfo(up.error))}` : "accepted", tokenIssued: true, objectCreated: created, ext, contentType });
  if (!created || !completion) return;
  const dup = await user.client.from("media").select("id").eq("storage_path", p).maybeSingle();
  const ins = await user.client.from("media").insert({ bucket: "public", storage_path: p, original_filename: `rc2-diag.${ext}`, mime_type: contentType,
    file_size_bytes: bodyFor(ext).length, width: 1, height: 1, alt_text: null, caption: null, uploaded_by: user.id }).select("id").single();
  if (!ins.error) { manifest.mediaIds.push(ins.data.id); saveManifest(); record({ id, actor: user.label, step: "complete (media row)", outcome: "row inserted", duplicateClaimSeen: !!dup.data }); return; }
  const remainsBefore = await objectExists(svc, bucket, p);
  record({ id, actor: user.label, step: "complete (media row)", outcome: `row rejected ${JSON.stringify(errInfo(ins.error))}`, objectRemainsAfterFailedCompletion: remainsBefore });
  const rem = await user.client.storage.from(bucket).remove([p]); // the baseline's own rollback
  const remainsAfter = await objectExists(svc, bucket, p);
  record({ id, actor: user.label, step: "baseline rollback remove", outcome: `removalConfirmed=${removalConfirmed(rem.data, rem.error, p)}`, objectRemainsAfterRollback: remainsAfter });
}

// ---------------------------------------------------------------- N: non-admin URL creation
async function nonAdminFlow(svc, users) {
  const variants = [["public", "jpg", "image/jpeg", "baseline"], ["private", "jpg", "image/jpeg", "contract name"], ["private", "JPG", "image/jpeg", "old-style name"]];
  let n = 0;
  for (const u of users) for (const [bk, ext, ct, label] of variants) {
    n += 1; const id = `N${n}`; const bucket = BUCKET_IDS[bk]; const p = newObjectName(ext);
    manifest.objects.push({ bucket, path: p }); saveManifest();
    const r = await u.client.storage.from(bucket).createSignedUploadUrl(p);
    const issued = !!r.data?.token;
    record({ id, actor: u.label, step: `create URL ${bk} (${label})`, outcome: issued ? "token issued" : `denied ${JSON.stringify(errInfo(r.error))}`, tokenIssued: issued });
    if (!issued) continue;
    const up = await u.client.storage.from(bucket).uploadToSignedUrl(p, r.data.token, bodyFor(ext), { contentType: ct });
    record({ id, actor: u.label, step: "upload with that token", outcome: up.error ? `rejected ${JSON.stringify(errInfo(up.error))}` : "accepted", objectCreated: await objectExists(svc, bucket, p) });
  }
}

// ---------------------------------------------------------------- C: token behaviour (post-M8 only)
async function tokenFlow(svc, anonKey, demotee, admin) {
  const bucket = BUCKET_IDS.public;
  const p1 = newObjectName("jpg"); manifest.objects.push({ bucket, path: p1 }); saveManifest();
  const t1 = await demotee.client.storage.from(bucket).createSignedUploadUrl(p1);
  if (!t1.data?.token) { record({ id: "C1", actor: "demotee(admin)", step: "create URL", outcome: `denied ${JSON.stringify(errInfo(t1.error))}`, tokenIssued: false }); return; }
  const dem = await svc.from("profiles").update({ role: "viewer" }).eq("id", demotee.id).select("id, role").single();
  if (dem.error || dem.data?.role !== "viewer") throw new Error("could not demote the disposable test identity");
  const up1 = await demotee.client.storage.from(bucket).uploadToSignedUrl(p1, t1.data.token, BYTES.jpeg, { contentType: "image/jpeg" });
  record({ id: "C1", actor: "demotee(viewer)", step: "upload, token issued while admin", outcome: up1.error ? `rejected ${JSON.stringify(errInfo(up1.error))}` : "accepted", tokenIssued: true, objectCreated: await objectExists(svc, bucket, p1) });
  const p2 = newObjectName("jpg"); manifest.objects.push({ bucket, path: p2 }); saveManifest();
  const t2 = await admin.client.storage.from(bucket).createSignedUploadUrl(p2);
  if (!t2.data?.token) { record({ id: "C2", actor: "admin", step: "create URL", outcome: `denied ${JSON.stringify(errInfo(t2.error))}`, tokenIssued: false }); return; }
  const anon = mk(anonKey);
  const up2 = await anon.storage.from(bucket).uploadToSignedUrl(p2, t2.data.token, BYTES.jpeg, { contentType: "image/jpeg" });
  record({ id: "C2", actor: "no session", step: "upload with admin's token", outcome: up2.error ? `rejected ${JSON.stringify(errInfo(up2.error))}` : "accepted", tokenIssued: true, objectCreated: await objectExists(svc, bucket, p2) });
  const up3 = await anon.storage.from(bucket).uploadToSignedUrl(p2, t2.data.token, BYTES.jpeg, { contentType: "image/jpeg" });
  record({ id: "C3", actor: "no session", step: "same token a second time", outcome: up3.error ? `rejected ${JSON.stringify(errInfo(up3.error))}` : "accepted" });
}

// ---------------------------------------------------------------- D: existing media
async function seed(svc, admin, bk) {
  const bucket = BUCKET_IDS[bk]; const p = newObjectName("jpg");
  manifest.objects.push({ bucket, path: p }); saveManifest();
  const up = await svc.storage.from(bucket).upload(p, BYTES.jpeg, { contentType: "image/jpeg" });
  if (up.error) throw new Error(`seed upload (${bk}): ${up.error.message}`);
  const ins = await svc.from("media").insert({ bucket: bk, storage_path: p, original_filename: "rc2-diag.jpg", mime_type: "image/jpeg", file_size_bytes: BYTES.jpeg.length, uploaded_by: admin.id }).select("id").single();
  if (ins.error) throw new Error(`seed media row (${bk}): ${ins.error.message}`);
  manifest.mediaIds.push(ins.data.id); saveManifest();
  return { bucket, p, rowId: ins.data.id };
}
async function existingMediaFlow(svc, anonKey, admin, contributor, viewer) {
  const anon = mk(anonKey);
  const pub = await seed(svc, admin, "public");
  const r1 = await fetch(`${API_URL}/storage/v1/object/public/${pub.bucket}/${pub.p}`);
  record({ id: "D1", actor: "anon", step: "GET public object URL", outcome: `HTTP ${r1.status}` });
  const r2 = await anon.from("media").select("id").eq("id", pub.rowId);
  record({ id: "D2", actor: "anon", step: "see public media row", outcome: r2.error ? `error ${JSON.stringify(errInfo(r2.error))}` : `${r2.data.length} row(s)` });
  const priv = await seed(svc, admin, "private");
  const r3 = await fetch(`${API_URL}/storage/v1/object/public/${priv.bucket}/${priv.p}`);
  record({ id: "D3", actor: "anon", step: "GET private object via public URL", outcome: `HTTP ${r3.status}` });
  const r4 = await anon.from("media").select("id").eq("id", priv.rowId);
  record({ id: "D4", actor: "anon", step: "see private media row", outcome: r4.error ? `error ${JSON.stringify(errInfo(r4.error))}` : `${r4.data.length} row(s)` });
  for (const [id, u] of [["D5", contributor], ["D6", viewer]]) {
    const s = await u.client.storage.from(priv.bucket).createSignedUrl(priv.p, 60);
    record({ id, actor: u.label, step: "createSignedUrl on private object", outcome: s.data?.signedUrl ? "signed URL issued" : `denied ${JSON.stringify(errInfo(s.error))}` });
  }
}

// ---------------------------------------------------------------- cleanup (test-created entries only)
const MEDIA_MARK = "uploads/d1a60000-%";
async function resolveUserIds(svc) {
  // An id can be missing if the process died between creating a user and saving the manifest: find it by the exact test email only.
  const missing = manifest.users.filter((u) => !u.id && TEST_EMAIL_RE.test(u.email));
  if (!missing.length) return;
  for (let page = 1; page <= 20; page++) {
    const { data, error } = await svc.auth.admin.listUsers({ page, perPage: 1000 });
    if (error || !data?.users?.length) break;
    for (const u of missing) { const hit = data.users.find((x) => x.email === u.email); if (hit) u.id = hit.id; }
    if (data.users.length < 1000) break;
  }
  saveManifest();
}
async function cleanup(svc, anonKey, cleaner) {
  const left = [];
  const phase = async (name, fn) => { try { await fn(); } catch (e) { left.push(`${name} failed: ${e.message}`); } };
  await phase("identity lookup", () => resolveUserIds(svc));
  await phase("media rows", async () => {
    const ids = new Set(manifest.mediaIds);
    const paths = [...new Set(manifest.objects.map((o) => o.path).filter(isDiagnosticObject))];
    if (paths.length) for (const r of (await svc.from("media").select("id").in("storage_path", paths)).data ?? []) ids.add(r.id); // rows whose id was never captured
    const list = [...ids];
    if (!list.length) return;
    if (cleaner) await cleaner.client.from("media").delete().in("id", list).like("storage_path", MEDIA_MARK).select("id");
    let still = (await svc.from("media").select("id").in("id", list)).data ?? [];
    if (still.length) await svc.from("media").delete().in("id", still.map((x) => x.id)).like("storage_path", MEDIA_MARK).select("id");
    still = (await svc.from("media").select("id").in("id", list)).data ?? [];
    for (const r of still) left.push(`media row ${r.id}`);
  });
  for (const bucket of Object.values(BUCKET_IDS)) {
    const names = [...new Set(manifest.objects.filter((o) => o.bucket === bucket && isDiagnosticObject(o.path)).map((o) => o.path))];
    const before = left.length;
    await phase(`objects in ${bucket}`, async () => {
      const present = [];
      for (const n of names) if (await objectExists(svc, bucket, n)) present.push(n);
      if (!present.length) return;
      const rem = cleaner ? await cleaner.client.storage.from(bucket).remove(present) : { data: [], error: new Error("no cleaner identity") };
      const notConfirmed = present.filter((n) => !removalConfirmed(rem.data, rem.error, n));
      record({ id: "CLEAN", actor: "admin", step: `remove ${present.length} object(s) in ${bucket}`, outcome: notConfirmed.length ? `removal NOT confirmed for ${notConfirmed.length}` : "removal confirmed for all" });
      for (const n of present) if (await objectExists(svc, bucket, n)) left.push(`${bucket}/${n}`);
    });
    if (left.length > before && left.slice(before).some((x) => x.includes(" failed: "))) for (const n of names) left.push(`unverified: ${bucket}/${n}`);
  }
  await phase("identities", async () => {
    for (const u of manifest.users) {
      if (!u.id) { left.push(`user ${u.email} (id could not be resolved)`); continue; }
      const got = await svc.auth.admin.getUserById(u.id);
      if (!got.data?.user) continue; // already absent
      if (got.data.user.email !== u.email || !TEST_EMAIL_RE.test(u.email)) { left.push(`user ${u.id}: email does not match this test's pattern, NOT deleted`); continue; }
      await svc.auth.admin.deleteUser(u.id);
      if ((await svc.auth.admin.getUserById(u.id)).data?.user) left.push(`user ${u.email}`);
      if ((await svc.from("profiles").select("id").eq("id", u.id)).data?.length) {
        await svc.from("profiles").delete().eq("id", u.id);
        if ((await svc.from("profiles").select("id").eq("id", u.id)).data?.length) left.push(`profile ${u.id}`);
      }
    }
  });
  return left;
}

// ---------------------------------------------------------------- main
function selfTest() {
  const fakeJwt = (iss, role = "anon") => `eyJ${Buffer.from("{}").toString("base64url")}.${Buffer.from(JSON.stringify({ iss, role })).toString("base64url")}.sig`;
  const checks = [
    ["marker name accepted", isDiagnosticObject(newObjectName("JPG"))],
    ["existing fixture name rejected", !isDiagnosticObject("rc2/gallery-visible.jpg")],
    ["other uuid rejected", !isDiagnosticObject("uploads/e1000000-0000-4000-8000-000000000001.jpg")],
    ["traversal rejected", !isDiagnosticObject("uploads/../d1a60000-aaaa-4aaa-8aaa-aaaaaaaaaaaa.jpg")],
    ["nested path rejected", !isDiagnosticObject("uploads/x/d1a60000-aaaa-4aaa-8aaa-aaaaaaaaaaaa.jpg")],
    ["confirmation required", guardProblems({}, false).length > 0],
    ["hosted-style key refused", guardProblems({ RC2_LOCAL_CONFIRM: "yes", RC2_LOCAL_ANON_KEY: fakeJwt("supabase"), RC2_LOCAL_SERVICE_KEY: fakeJwt("supabase-demo", "service_role") }).length > 0],
    ["local keys accepted", guardProblems({ RC2_LOCAL_CONFIRM: "yes", RC2_LOCAL_ANON_KEY: fakeJwt("supabase-demo", "anon"), RC2_LOCAL_SERVICE_KEY: fakeJwt("supabase-demo", "service_role") }).length === 0],
    ["service key presented as anon key refused", guardProblems({ RC2_LOCAL_CONFIRM: "yes", RC2_LOCAL_ANON_KEY: fakeJwt("supabase-demo", "service_role"), RC2_LOCAL_SERVICE_KEY: fakeJwt("supabase-demo", "service_role") }).length > 0],
    ["proxy-routed fetch refused", guardProblems({ RC2_LOCAL_CONFIRM: "yes", NODE_USE_ENV_PROXY: "1" }, false).length > 0],
    ["test email pattern accepted", TEST_EMAIL_RE.test(`rc2-diag-${RUN}-admin@invalid.example`)],
    ["foreign email rejected", !TEST_EMAIL_RE.test("someone@example.com") && !TEST_EMAIL_RE.test("rc2-diag-zzzzzzzz-admin@invalid.example")],
    ["removalConfirmed: empty list is not confirmation", !removalConfirmed([], null, "uploads/x.jpg")],
  ];
  let ok = true;
  for (const [name, pass] of checks) { console.log(`${pass ? "ok  " : "FAIL"} ${name}`); ok = ok && pass; }
  return ok;
}

async function main() {
  const args = process.argv.slice(2);
  if (args.includes("--dry-run")) {
    console.log("DRY RUN: no network, no database, no files other than this console output.");
    console.log(`Target is fixed to ${API_URL}. Planned cases:`);
    for (const c of PLAN) console.log(`  ${c.id.padEnd(8)} ${c.what}`);
    const ok = selfTest();
    console.log(ok ? "Self-test passed." : "Self-test FAILED.");
    process.exit(ok ? 0 : 1);
  }
  const problems = guardProblems(process.env, true);
  if (problems.length) { for (const p of problems) console.error(`Refusing to run: ${p}`); process.exit(2); }
  const anonKey = process.env.RC2_LOCAL_ANON_KEY;
  const svc = mk(process.env.RC2_LOCAL_SERVICE_KEY);
  const health = await fetch(`${API_URL}/auth/v1/health`, { headers: { apikey: anonKey } }).catch(() => null);
  if (!health || health.status !== 200) { console.error("The local API is not reachable at the fixed address. Nothing was run."); process.exit(2); }

  const cleanupOnly = args.indexOf("--cleanup-only");
  if (cleanupOnly >= 0) {
    manifestPath = path.resolve(args[cleanupOnly + 1] ?? "");
    manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
    const cleaner = await makeUser(svc, anonKey, "cleaner", "admin");
    const left = await cleanup(svc, anonKey, cleaner);
    console.log(left.length ? `LEFTOVERS: ${left.join("; ")}` : "Cleanup verified: nothing left.");
    process.exit(left.length ? 3 : 0);
  }

  console.log(`Run ${RUN}. Manifest: ${manifestPath}`);
  saveManifest();
  process.on("SIGINT", () => { console.error(`\nInterrupted: nothing was cleaned up. Recover with: node scripts/rc2-local-storage-behavioural-test.mjs --cleanup-only "${manifestPath}"`); process.exit(130); });
  let cleaner = null, left = ["cleanup did not run"], stopped = false;
  try {
    const admin = await makeUser(svc, anonKey, "admin", "admin");
    const editor = await makeUser(svc, anonKey, "editor", "editor");
    const contributor = await makeUser(svc, anonKey, "contributor", "contributor");
    const viewer = await makeUser(svc, anonKey, "viewer", "viewer");
    const demotee = await makeUser(svc, anonKey, "demotee", "admin");
    cleaner = admin;
    const cases = [["A1", "jpg", "image/jpeg"], ["A2", "png", "image/png"], ["A3", "webp", "image/webp"], ["A4", "JPG", "image/jpeg"], ["A5", "jpeg", "image/jpeg"], ["A6", "PNG", "image/png"], ["A7", "jpg", "image/png"], ["A8", "png", "image/jpeg"]];
    for (const [id, ext, ct] of cases) await baselineFlow(svc, admin, id, ext, ct, true);
    await baselineFlow(svc, admin, "A9", "mp4", "video/mp4", false);
    await baselineFlow(svc, admin, "A10", "jpg", "text/plain", false);
    await nonAdminFlow(svc, [contributor, editor, viewer]);
    await tokenFlow(svc, anonKey, demotee, admin);
    await existingMediaFlow(svc, anonKey, admin, contributor, viewer);
  } catch (e) {
    stopped = true;
    console.error(`Run stopped: ${e.message}`);
  } finally {
    try { left = await cleanup(svc, anonKey, cleaner); } catch (e) { left = [`cleanup error: ${e.message}`]; }
    const dir = path.join(ROOT, "docs", "release", "evidence");
    fs.mkdirSync(dir, { recursive: true });
    const out = path.join(dir, `rc2-local-storage-behavioural-results-${RUN}.json`);
    fs.writeFileSync(out, JSON.stringify({ run: RUN, finished: new Date().toISOString(), leftovers: left, results }, null, 2));
    console.log(`Results written: ${path.relative(ROOT, out)}`);
    console.log(left.length ? `LEFTOVERS (run --cleanup-only ${manifestPath}): ${left.join("; ")}` : "Cleanup verified: no test-created object, row or identity remains.");
    process.exitCode = left.length ? 3 : stopped ? 4 : 0;
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await main();
