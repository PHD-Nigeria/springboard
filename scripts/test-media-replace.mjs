// Contributor media replacement: ownership rule (unit) and the order of operations inside replaceMediaAction (static source checks).
// The database rule itself is tested in supabase/tests/gallery_media_replacement.test.sql (npm run test:gallery-media-policy).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { canReplaceMedia, REPLACE_NOT_OWNER_MESSAGE, REPLACE_PUBLIC_ADMIN_ONLY_MESSAGE, replaceRefusalMessage } from "../src/lib/admin/media-constants.ts";

const ME = "11111111-1111-1111-1111-111111111111";
const OTHER = "22222222-2222-2222-2222-222222222222";

// who may replace what (owner decisions Option A / D1): public files admin only; private files admin, editor, or the contributor who uploaded them
const PRIV = "private";
const PUB = "public";
assert.equal(canReplaceMedia("contributor", ME, ME, PRIV), true, "contributor replaces own PRIVATE upload");
assert.equal(canReplaceMedia("contributor", ME, OTHER, PRIV), false, "contributor must not replace another user's upload");
assert.equal(canReplaceMedia("contributor", ME, null, PRIV), false, "no recorded uploader: editors/admins only");
assert.equal(canReplaceMedia("contributor", ME, undefined, PRIV), false);
assert.equal(canReplaceMedia("contributor", "", "", PRIV), false, "empty ids never match");
assert.equal(canReplaceMedia("contributor", ME, ME, PUB), false, "contributor must NOT replace even their own PUBLIC file");
assert.equal(canReplaceMedia("contributor", ME, OTHER, PUB), false);
assert.equal(canReplaceMedia("editor", ME, OTHER, PRIV), true, "editor replaces private media");
assert.equal(canReplaceMedia("editor", ME, null, PRIV), true);
assert.equal(canReplaceMedia("editor", ME, ME, PUB), false, "editor must NOT replace public media, even their own");
assert.equal(canReplaceMedia("editor", ME, OTHER, PUB), false);
assert.equal(canReplaceMedia("admin", ME, OTHER, PRIV), true);
assert.equal(canReplaceMedia("admin", ME, OTHER, PUB), true, "only administrators replace public media");
assert.equal(canReplaceMedia("admin", ME, null, PUB), true);
assert.equal(canReplaceMedia("viewer", ME, ME, PRIV), false, "non-staff roles never replace");
assert.equal(canReplaceMedia("viewer", ME, ME, PUB), false);
assert.equal(canReplaceMedia("", ME, ME, PRIV), false);
assert.match(REPLACE_NOT_OWNER_MESSAGE, /only files you uploaded/);
assert.match(REPLACE_PUBLIC_ADMIN_ONLY_MESSAGE, /administrator/i);
assert.equal(replaceRefusalMessage("public"), REPLACE_PUBLIC_ADMIN_ONLY_MESSAGE);
assert.equal(replaceRefusalMessage("private"), REPLACE_NOT_OWNER_MESSAGE);

// replaceMediaAction structure
const src = readFileSync(new URL("../src/lib/admin/media-actions.ts", import.meta.url), "utf8");
const start = src.indexOf("export async function replaceMediaAction");
assert.ok(start > 0, "replaceMediaAction not found");
const body = src.slice(start);
const guard = body.indexOf("canReplaceMedia(");
assert.ok(/canReplaceMedia\(session\.role, user\.id, existing\.uploaded_by, existing\.bucket\)/.test(body), "the guard must pass the row's bucket (public rows are admin-only)");
assert.ok(/replaceRefusalMessage\(existing\.bucket\)/.test(body), "the refusal message depends on the row's bucket");
const upload = body.indexOf(".upload(");
const update = body.indexOf('.from("media")', body.indexOf(".upload("));
assert.ok(guard > 0 && upload > 0, "ownership guard and upload both present");
assert.ok(guard < upload, "the ownership check must run BEFORE the file is uploaded (a contributor cannot delete an orphaned upload)");
assert.ok(body.indexOf("isAllowedMimeType(file.type)") < upload && body.indexOf("MAX_FILE_SIZE_BYTES") < upload, "file validation must run before the upload");

// the row update sends only the six file fields (never ownership, placement, bucket or curation)
const updateCall = body.slice(update, body.indexOf(".select(MEDIA_ROW_SELECT)", update));
const keys = [...updateCall.matchAll(/^\s{6}([a-z_]+):/gm)].map((m) => m[1]).sort();
assert.deepEqual(keys, ["file_size_bytes", "height", "mime_type", "original_filename", "storage_path", "width"], `unexpected update fields: ${keys}`);
assert.ok(!/uploaded_by|content_id|bucket:|display_order|gallery_/.test(updateCall), "replacement must not touch protected fields");

// failure path: the freshly uploaded object is removed again, in the same bucket, before returning the error
const failure = body.slice(body.indexOf("if (updateError || !updated)"), body.indexOf("// Best-effort"));
assert.ok(/storage\.from\(bucketId\)\.remove\(\[newStoragePath\]\)/.test(failure), "failed replacement must remove the new object");
assert.ok(failure.indexOf("remove([newStoragePath])") < failure.indexOf("return {"), "cleanup happens before returning");
assert.ok(failure.includes("removalConfirmed(removedNew, removeNewError, newStoragePath)"), "cleanup result is inspected, not assumed (contributors cannot delete)");
// success path: only then is the old object removed; the bucket is never changed
assert.ok(body.indexOf("remove([existing.storage_path])") > body.indexOf("if (updateError || !updated)"), "old object removed only after the row was updated");
assert.ok(/const bucketId = existing\.bucket === "public"/.test(body), "replacement stays in the row's current bucket");
// the new object gets a contract path whose extension comes from the validated MIME type: never the filename, never "bin"
assert.ok(/uploads\/\$\{crypto\.randomUUID\(\)\}\.\$\{extensionForMimeType\(file\.type\)\}/.test(body), "replacement path must be uploads/<uuid>.<extension from MIME>");
assert.ok(!/split\("\."\)\.pop\(\)/.test(body) && !/"bin"/.test(body), "no filename-derived extension and no bin fallback");
console.log("media replacement tests passed");
