// Checkpoint 2 follow-up: removalConfirmed assertions and tests.
// Fully offline and non-mutating: reads source text, and runs the REAL completeMediaUploadAction / replaceMediaAction
// against an in-memory fake Supabase client. Their imports are redirected in-process by a loader hook (see section 3), so
// nothing connects to Supabase or any external service and nothing is written to disk.
//
// Assumed Storage response shape (supabase-js / storage-js `remove(paths)`), NOT verifiable here because node_modules is
// not installed: resolves `{ data: FileObject[] | null, error: StorageError | null }`, where each FileObject has a string
// `name` (the object that was actually removed). A removal hidden by Row Level Security yields `{ data: [], error: null }`.
// The helper accepts the full path or the leaf file name, because the exact `name` form is unconfirmed offline.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { register } from "node:module";
import { fileURLToPath, pathToFileURL } from "node:url";

const read = (rel) => readFileSync(new URL(rel, import.meta.url), "utf8").replace(/\r\n/g, "\n");
const actionsSrc = read("../src/lib/admin/media-actions.ts");
const constantsSrc = read("../src/lib/admin/media-constants.ts");

function fn(name) {
  const start = actionsSrc.indexOf(`export async function ${name}`);
  assert.ok(start > 0, `${name} not found`);
  const next = actionsSrc.indexOf("\nexport ", start + 10);
  return actionsSrc.slice(start, next === -1 ? undefined : next);
}
const complete = fn("completeMediaUploadAction");
const replace = fn("replaceMediaAction");

// ============================================================== 1. static assertions
assert.ok(/export function removalConfirmed\(/.test(constantsSrc), "removalConfirmed is exported from media-constants");
assert.ok(/export function withFileRemains\(/.test(constantsSrc) && /export const UPLOADED_COPY_REMAINS_NOTE/.test(constantsSrc), "message helpers are exported");
assert.ok(/\bremovalConfirmed,/.test(actionsSrc.slice(0, actionsSrc.indexOf("const MEDIA_ROW_SELECT"))), "media-actions imports removalConfirmed");
assert.ok(complete.includes("removalConfirmed(removed, removeError, input.path)"), "completeMediaUploadAction uses the helper");
assert.ok(replace.includes("removalConfirmed(removedNew, removeNewError, newStoragePath)"), "replaceMediaAction uses the helper");

// The helper body: an error always wins, and success needs the object in the returned list. No error-only shortcut.
const helperStart = constantsSrc.indexOf("export function removalConfirmed(");
const helper = constantsSrc.slice(helperStart, constantsSrc.indexOf("\n}\n", helperStart) + 3);
assert.ok(/if \(error\) return false;/.test(helper), "helper: any error means not confirmed");
assert.ok(/Array\.isArray\(data\) && data\.some\(/.test(helper), "helper: success requires the object in the returned list");

// Neither action may decide cleanup from the error alone, or ignore the removal result.
for (const [name, body] of [["completeMediaUploadAction", complete], ["replaceMediaAction", replace]]) {
  assert.equal([...body.matchAll(/\.remove\(\[(input\.path|newStoragePath)\]\)/g)].length, 1, `${name}: exactly one removal of the fresh upload`);
  assert.ok(/const \{ data: \w+, error: \w+ \} = await supabase\.storage\.from\(bucketId\)\.remove\(\[(input\.path|newStoragePath)\]\)/.test(body), `${name}: both data and error of the removal are read`);
  assert.ok(!/(removeError|removeNewError)\s*(===|==|!==|!=)\s*null/.test(body), `${name}: error === null is never used as proof of removal`);
  assert.ok(!/cleaned(New)?\s*=\s*!?\s*(removeError|removeNewError)\b/.test(body), `${name}: the cleanup flag is not derived from the error alone`);
}
assert.ok(/const cleaned = removalConfirmed\(/.test(complete) && /const cleanedNew = removalConfirmed\(/.test(replace), "cleanup flag comes straight from the helper");
// Unconfirmed removal changes the user-facing message.
assert.ok(complete.includes("cleaned ? message : withFileRemains(message)"), "completion: unconfirmed removal returns the 'file remains' variant");
assert.ok(replace.includes('(cleanedNew ? "" : UPLOADED_COPY_REMAINS_NOTE)'), "replace: unconfirmed removal appends the 'copy remains' note");
// No weakening of permissions / no service-role access in the upload actions.
assert.ok(!/service[-_ ]?role|createServiceClient|createAdminClient|supabaseAdmin/i.test(actionsSrc + constantsSrc), "no service-role access in the media actions or helpers");
assert.ok(!/\.rpc\(|storage\.objects/i.test(complete + replace), "no direct Storage-policy or objects-table manipulation in the cleanup paths");
const m8 = read("../supabase/migrations/20261126040000_media_storage_policy_hardening.sql");
assert.ok(!/create policy \w+\s+on storage\.objects for delete[^;]*contributor/i.test(m8), "M8 grants no contributor delete policy");
assert.ok(/create policy media_public_delete\s+on storage\.objects for delete\s+using \(bucket_id = 'media-public' and public\.is_admin\(\)\)/.test(m8), "M8: public delete stays admin-only");
// The scheduled orphan cleanup is unchanged in the properties this work relies on.
const cron = read("../src/app/api/cron/cleanup-orphaned-media/route.ts");
assert.ok(cron.includes("const GRACE_PERIOD_MS = 24 * 60 * 60 * 1000;"), "cron: 24-hour grace period intact");
assert.ok(cron.includes('const BUCKETS = ["media-public", "media-private"] as const;'), "cron: both media buckets");
assert.ok(cron.includes('.list("uploads"'), "cron: flat uploads/ listing");
assert.ok(cron.includes('.eq("bucket", bucket === "media-public" ? "public" : "private")'), "cron: bucket-aware referenced check");
assert.ok(/storage\.from\(bucket\)\.remove\(orphaned\)/.test(cron), "cron: removes the orphaned list");
assert.ok(JSON.parse(read("../vercel.json")).crons.some((c) => c.path === "/api/cron/cleanup-orphaned-media" && c.schedule === "30 6 * * *"), "cron schedule unchanged (daily 06:30)");

// ============================================================== 2. runtime: removalConfirmed table
const { removalConfirmed, withFileRemains, MEDIA_UPLOAD_ERRORS, UPLOADED_COPY_REMAINS_NOTE } = await import("../src/lib/admin/media-constants.ts");
const P = "uploads/11111111-1111-4111-8111-111111111111.jpg";
const LEAF = "11111111-1111-4111-8111-111111111111.jpg";
const OTHER = "uploads/22222222-2222-4222-8222-222222222222.jpg";
const ERR = { message: "storage failure" };
const table = [
  ["full path returned, no error", [{ name: P }], null, true],
  ["leaf name returned, no error (documented matching)", [{ name: LEAF }], null, true],
  ["empty array, no error (RLS-hidden removal)", [], null, false],
  ["null data, no error", null, null, false],
  ["undefined data, no error", undefined, null, false],
  ["error, no data", null, ERR, false],
  ["different object's path", [{ name: OTHER }], null, false],
  ["empty array with an error", [], ERR, false],
  ["requested object alongside an error", [{ name: P }], ERR, false],
  ["requested object among several", [{ name: OTHER }, { name: P }], null, true],
  ["entry without a name", [{}], null, false],
];
for (const [label, data, error, expected] of table) {
  assert.equal(removalConfirmed(data, error, P), expected, `removalConfirmed: ${label}`);
}

// ---- malformed / unexpected response data: must return false safely, never throw, never report deletion
{
  const throwingGetter = { get name() { throw new Error("hostile getter"); } };
  const malformed = [
    ["data is an object, not an array", { name: P }],
    ["data is an array-like object", { 0: { name: P }, length: 1 }],
    ["data is an object wrapping an array", { data: [{ name: P }] }],
    ["data is a string equal to the path", P],
    ["data is a number", 1],
    ["data is true", true],
    ["entry is null", [null]],
    ["entry is undefined", [undefined]],
    ["entry is a string equal to the path", [P]],
    ["entry is a number", [42]],
    ["entry is an array containing the path", [[P]]],
    ["entry has no name", [{ id: "x" }]],
    ["entry has a null name", [{ name: null }]],
    ["entry has a numeric name", [{ name: 123 }]],
    ["entry has an array name that looks like the path", [{ name: [P] }]],
    ["entry has an object name that stringifies to the path", [{ name: { toString: () => P } }]],
    ["entry has a String object name equal to the path", [{ name: new String(P) }]],
    ["entry has the path under a different key", [{ path: P, Name: P, fullPath: P }]],
    ["entry has a boolean name", [{ name: true }]],
    ["malformed entries only, mixed", [null, 7, {}, { name: 5 }, "x"]],
  ];
  for (const [label, data] of malformed) {
    let result;
    assert.doesNotThrow(() => { result = removalConfirmed(data, null, P); }, `malformed (${label}): must not throw`);
    assert.equal(result, false, `malformed (${label}): must not report successful deletion`);
  }
  // malformed error values: any truthy error still means "not confirmed"; the data is never consulted to override it
  for (const error of [{}, "failed", 1, true, [], { message: 5 }]) {
    assert.equal(removalConfirmed([{ name: P }], error, P), false, `a truthy error (${JSON.stringify(error)}) always wins`);
  }
  // a hostile entry cannot turn into a false positive; it either throws nothing or is skipped. Documented current behaviour:
  // a throwing getter propagates (it cannot come from a JSON Storage response), so it is exercised only to pin that it is never "true".
  let hostile;
  try { hostile = removalConfirmed([throwingGetter], null, P); } catch { hostile = "threw"; }
  assert.notEqual(hostile, true, "a hostile entry never reports deletion");
  // a good entry after malformed ones is still found; a malformed entry never hides a genuine confirmation
  assert.equal(removalConfirmed([null, 7, {}, { name: 5 }, { name: P }], null, P), true, "a genuine match among malformed entries is still confirmed");
  // an unusable requested path never confirms anything
  for (const bad of [undefined, null, 5]) {
    let r;
    try { r = removalConfirmed([{ name: P }], null, bad); } catch { r = "threw"; }
    assert.notEqual(r, true, `an invalid requested path (${String(bad)}) never confirms deletion`);
  }
}

// ============================================================== 3. integration: the REAL actions against a fake client
// An in-process loader redirects the actions' imports: "@/..." to src/, and the modules that would reach Next.js,
// Supabase, sessions or the audit log to tiny in-memory stubs. media-constants.ts is the real file.
const srcRoot = pathToFileURL(fileURLToPath(new URL("../src/", import.meta.url))).href;
const stubs = {
  "next/cache": "export function revalidatePath() {}",
  "@/lib/supabase/server": "export async function createClient() { return globalThis.__fakeSupabase(); }",
  "@/lib/auth/session": "export async function getAdminSession() { return globalThis.__fakeSession; }",
  "@/lib/storage/buckets": 'export const STORAGE_BUCKETS = { public: "media-public", private: "media-private" }; export function getPublicUrl() { return "https://example.invalid/x"; }',
  "@/lib/admin/queries": "export async function listMedia() { return []; }",
  "@/lib/admin/audit": "export async function logAuditEvent() {}",
};
const hooks =
  "const stubs = " + JSON.stringify(stubs) + ";\n" +
  "const srcRoot = " + JSON.stringify(srcRoot) + ";\n" +
  "export async function resolve(specifier, context, next) {\n" +
  "  if (specifier in stubs) return { url: 'stub:' + encodeURIComponent(specifier), shortCircuit: true };\n" +
  "  if (specifier.startsWith('@/')) return { url: srcRoot + specifier.slice(2) + '.ts', shortCircuit: true };\n" +
  "  return next(specifier, context);\n" +
  "}\n" +
  "export async function load(url, context, next) {\n" +
  "  if (url.startsWith('stub:')) return { format: 'module', source: stubs[decodeURIComponent(url.slice(5))], shortCircuit: true };\n" +
  "  return next(url, context);\n" +
  "}\n";
register("data:text/javascript," + encodeURIComponent(hooks));

const { completeMediaUploadAction, replaceMediaAction } = await import("../src/lib/admin/media-actions.ts");

/**
 * A fake Supabase client. `removal(uploadedPath)` returns exactly what Storage remove() resolves with, so a "confirmed"
 * scenario names the object that was really uploaded. `rowResults` drive the media table per operation.
 */
function makeClient({ removal, rowResults, uploadedPath = null }) {
  const log = { removeCalls: [], uploadCalls: [] };
  let uploaded = uploadedPath;
  const client = {
    auth: { async getUser() { return { data: { user: { id: "user-1" } } }; } },
    storage: {
      from(bucketId) {
        return {
          async list(_folder, opts) { return { data: [{ name: opts.search }], error: null }; },
          async upload(path) { uploaded = path; log.uploadCalls.push([bucketId, path]); return { data: { path }, error: null }; },
          async remove(paths) { log.removeCalls.push([bucketId, paths]); return removal(uploaded); },
        };
      },
    },
    from(table) {
      assert.equal(table, "media");
      const q = { op: null };
      q.select = () => { q.op ??= "select"; return q; };
      q.insert = () => { q.op = "insert"; return q; };
      q.update = () => { q.op = "update"; return q; };
      q.eq = () => q;
      q.maybeSingle = () => Promise.resolve(rowResults[q.op]);
      q.single = () => Promise.resolve(rowResults[q.op]);
      return q;
    },
  };
  return { client, log };
}

const quiet = console.error;
console.error = () => {};
const removalScenarios = [
  { label: "removal confirmed", removal: (p) => ({ data: [{ name: p }], error: null }), confirmed: true },
  { label: "removal not confirmed (RLS: empty list, no error)", removal: () => ({ data: [], error: null }), confirmed: false },
  { label: "removal returns an error", removal: () => ({ data: null, error: ERR }), confirmed: false },
  { label: "removal returns the object AND an error", removal: (p) => ({ data: [{ name: p }], error: ERR }), confirmed: false },
  { label: "removal returns a different object", removal: () => ({ data: [{ name: OTHER }], error: null }), confirmed: false },
];

// ---- upload completion failure (insert fails after the object was uploaded)
const COMPLETE_INPUT = { path: P, originalFilename: "a.jpg", mimeType: "image/jpeg", fileSize: 1000, altText: null, caption: null };
for (const insertMessage of ["boom", "new row violates row-level security policy"]) {
  const base = insertMessage === "boom" ? MEDIA_UPLOAD_ERRORS.SAVE_FAILED : MEDIA_UPLOAD_ERRORS.PERMISSION_DENIED;
  for (const s of removalScenarios) {
    globalThis.__fakeSession = { role: "contributor", userId: "user-1" };
    const { client, log } = makeClient({
      removal: s.removal,
      uploadedPath: P, // the browser uploaded this object before completion runs
      rowResults: { select: { data: null, error: null }, insert: { data: null, error: { message: insertMessage } } },
    });
    globalThis.__fakeSupabase = () => client;
    const result = await completeMediaUploadAction({ ...COMPLETE_INPUT });
    const label = `completion [${insertMessage === "boom" ? "save failed" : "permission denied"}] / ${s.label}`;
    assert.deepEqual(log.removeCalls, [["media-private", [P]]], `${label}: one removal attempt, in the contributor's private bucket`);
    assert.equal(result.error, s.confirmed ? base : withFileRemains(base), `${label}: message reflects whether deletion was confirmed`);
    if (s.confirmed) {
      assert.ok(result.error !== MEDIA_UPLOAD_ERRORS.SAVE_FAILED_FILE_REMAINS && result.error !== MEDIA_UPLOAD_ERRORS.PERMISSION_DENIED_FILE_REMAINS, `${label}: no 'remains' wording when deleted`);
    } else {
      assert.ok(/could not be removed automatically/.test(result.error) && /not added to the Media Library/.test(result.error), `${label}: says the copy remains and was not saved`);
    }
  }
}

// ---- media replacement failure (row update fails after the new object was uploaded)
const REPLACE_BASE = "You don't have permission to replace this — it may not be editable in your role.";
const existing = { id: "m1", bucket: "private", storage_path: "uploads/33333333-3333-4333-8333-333333333333.jpg", original_filename: "old.jpg", uploaded_by: "user-1" };
for (const s of removalScenarios) {
  globalThis.__fakeSession = { role: "contributor", userId: "user-1" };
  const { client, log } = makeClient({
    removal: s.removal,
    rowResults: { select: { data: existing, error: null }, update: { data: null, error: { message: "row-level security" } } },
  });
  globalThis.__fakeSupabase = () => client;
  const form = new FormData();
  form.set("file", new File(["x"], "new.jpg", { type: "image/jpeg" }));
  const result = await replaceMediaAction("m1", form);
  const label = `replace / ${s.label}`;
  assert.equal(log.uploadCalls.length, 1, `${label}: the new object was uploaded`);
  const newPath = log.uploadCalls[0][1];
  assert.match(newPath, /^uploads\/[0-9a-f-]{36}\.jpg$/, `${label}: contract path`);
  assert.deepEqual(log.removeCalls, [["media-private", [newPath]]], `${label}: removal targets the NEW object only, in the same bucket`);
  assert.notEqual(newPath, existing.storage_path);
  assert.equal(result.error, s.confirmed ? REPLACE_BASE : REPLACE_BASE + UPLOADED_COPY_REMAINS_NOTE, `${label}: message reflects whether deletion was confirmed`);
  if (!s.confirmed) assert.ok(/could not be removed automatically/.test(result.error) && /not linked to this item/.test(result.error), `${label}: says the copy remains and is not linked`);
}
console.error = quiet;

console.log("media removal honesty tests passed");
