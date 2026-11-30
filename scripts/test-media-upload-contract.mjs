// Static source checks for the upload / completion / promotion server actions (owner decisions Option A, C3, C4, D-18).
// Reads source text only: no database, no network, no writes. Behaviour of the database layers is covered by
// supabase/tests/*.sql (run on a disposable database via npm run test:gallery-media-policy).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const src = readFileSync(new URL("../src/lib/admin/media-actions.ts", import.meta.url), "utf8");
const constants = readFileSync(new URL("../src/lib/admin/media-constants.ts", import.meta.url), "utf8");

function fn(name) {
  const start = src.indexOf(`export async function ${name}`);
  assert.ok(start > 0, `${name} not found`);
  const next = src.indexOf("\nexport ", start + 10);
  return src.slice(start, next === -1 ? undefined : next);
}

// ---- no remnant of the old image->public routing or the filename-derived extension anywhere in the actions
assert.ok(!src.includes("bucketForMimeType"), "bucketForMimeType (images always public) must be gone");
assert.ok(!constants.includes("bucketForMimeType"), "bucketForMimeType must be gone from the constants");
assert.ok(!/split\("\."\)\.pop\(\)/.test(src), "extension must never come from the filename");
assert.ok(!/\|\|\s*"bin"/.test(src), "no bin fallback");
assert.ok(!/\[0-9a-fA-F-\]\{36\}/.test(src), "the loose uuid pattern must be gone from the actions");

// ---- createMediaUploadUrlAction
const create = fn("createMediaUploadUrlAction");
assert.ok(create.includes("getAdminSession()") && create.includes("isMediaUploaderRole(session.role)"), "upload URL: explicit staff-role gate");
assert.ok(create.indexOf("isMediaUploaderRole(") < create.indexOf("createSignedUploadUrl"), "role gate runs before a token is issued");
assert.ok(create.includes("bucketForUpload(session.role, input.bucket)"), "bucket decided from the caller's role");
assert.ok(/uploads\/\$\{crypto\.randomUUID\(\)\}\.\$\{extensionForMimeType\(input\.mimeType\)\}/.test(create), "path: uploads/<uuid>.<extension from MIME>");
assert.ok(create.indexOf("isAllowedMimeType(input.mimeType)") < create.indexOf("extensionForMimeType("), "MIME validated before the extension is derived");

// ---- completeMediaUploadAction
const complete = fn("completeMediaUploadAction");
assert.ok(complete.includes("getAdminSession()") && complete.includes("isMediaUploaderRole(session.role)"), "completion: explicit staff-role gate");
assert.ok(complete.includes("pathMatchesMimeType(input.path, input.mimeType)"), "completion validates the full contract (path shape AND extension/MIME agreement)");
assert.ok(complete.indexOf("pathMatchesMimeType(") < complete.indexOf(".list("), "path validated before Storage is consulted");
assert.ok(complete.includes("bucketForUpload(session.role, input.bucket)"), "completion decides the bucket from the role too");
assert.ok(complete.indexOf("bucketForUpload(") < complete.indexOf(".from(\"media\")"), "bucket decided before the row is written");

// ---- replaceMediaAction (further structure is checked in test-media-replace.mjs)
const replace = fn("replaceMediaAction");
assert.ok(replace.includes("extensionForMimeType(file.type)"), "replacement extension derived from the MIME type");

// ---- promotion stays admin-only and never changes the path (D-1 / D-18: legacy media must remain promotable)
const promote = fn("promoteMediaAction");
assert.ok(/session\.role !== "admin"/.test(promote), "promotion is admin-only at the application layer");
assert.ok(/\.update\(\{ bucket: "public" \}\)/.test(promote), "promotion updates only the bucket");
assert.ok(!/storage_path:/.test(promote.slice(promote.indexOf(".update("))), "promotion must not change the path");
assert.ok(/\.upload\(existing\.storage_path/.test(promote), "promotion copies the object to the SAME path (so legacy paths keep working)");

// ---- deletion stays admin-only
assert.ok(/session\.role !== "admin"/.test(fn("deleteMediaAction")), "deletion is admin-only");

// ---- the usage checker is deliberately NOT extended in RC2 (D-20): it still checks only the documented reference types
const usage = fn("getMediaUsageAction");
for (const forbidden of ["photo_media_id", "thumbnailMediaId", "site_settings", "logo_phd_media_id", "content_revisions"]) {
  assert.ok(!usage.includes(forbidden), `D-20: getMediaUsageAction must not be extended in RC2 (found ${forbidden})`);
}

// ---- Checkpoint 2: bucket-aware duplicate detection (unique index is (bucket, storage_path))
{
  const claim = complete.slice(complete.indexOf("const { data: alreadyClaimed"), complete.indexOf("if (alreadyClaimed)"));
  assert.ok(claim.includes('.eq("bucket", bucket)'), "duplicate-claim check must filter by the decided bucket");
  assert.ok(claim.includes('.eq("storage_path", input.path)'), "duplicate-claim check must filter by path");
  assert.ok(complete.includes("MEDIA_UPLOAD_ERRORS.ALREADY_SAVED") && complete.includes("MEDIA_UPLOAD_ERRORS.VERIFY_FAILED"), "existing duplicate / verify-failure handling kept");
}

// ---- Checkpoint 2: honest cleanup (Storage remove() under RLS returns [] without an error)
{
  assert.ok(/const \{ data: removed, error: removeError \} = await supabase\.storage\.from\(bucketId\)\.remove\(\[input\.path\]\)/.test(complete), "completion must inspect the removal result");
  assert.ok(complete.includes("removalConfirmed(removed, removeError, input.path)") && complete.includes("withFileRemains("), "completion reports 'file remains' unless removal is confirmed");
  const replace = fn("replaceMediaAction");
  assert.ok(replace.includes("removalConfirmed(removedNew, removeNewError, newStoragePath)") && replace.includes("UPLOADED_COPY_REMAINS_NOTE"), "replace failure path reports honestly");
  assert.ok(!/^\s*await supabase\.storage\.from\(bucketId\)\.remove\(\[(input\.path|newStoragePath)\]\);/m.test(complete + replace), "no ignored-result removal of a freshly uploaded object");

  const { removalConfirmed, withFileRemains, MEDIA_UPLOAD_ERRORS } = await import("../src/lib/admin/media-constants.ts");
  const p = "uploads/11111111-1111-4111-8111-111111111111.jpg";
  assert.equal(removalConfirmed([], null, p), false, "RLS-hidden removal ([] / no error) is NOT a confirmed cleanup");
  assert.equal(removalConfirmed(null, null, p), false);
  assert.equal(removalConfirmed([{ name: p }], { message: "x" }, p), false, "an error is never confirmed");
  assert.equal(removalConfirmed([{ name: p }], null, p), true);
  assert.equal(removalConfirmed([{ name: p.slice(8) }], null, p), true, "leaf-name form accepted");
  assert.equal(removalConfirmed([{ name: "uploads/other.jpg" }], null, p), false);
  assert.equal(withFileRemains(MEDIA_UPLOAD_ERRORS.PERMISSION_DENIED), MEDIA_UPLOAD_ERRORS.PERMISSION_DENIED_FILE_REMAINS);
  assert.equal(withFileRemains(MEDIA_UPLOAD_ERRORS.SAVE_FAILED), MEDIA_UPLOAD_ERRORS.SAVE_FAILED_FILE_REMAINS);
  assert.ok(!/has been removed|was removed|deleted/i.test(MEDIA_UPLOAD_ERRORS.SAVE_FAILED_FILE_REMAINS), "remains-message must not claim removal");
}

console.log("media upload contract tests passed");
