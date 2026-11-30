import assert from "node:assert/strict";
import {
  ALLOWED_MIME_TYPES,
  MIME_TO_EXTENSION,
  MEDIA_PATH_PATTERN,
  bucketForUpload,
  extensionForMimeType,
  isAllowedMimeType,
  isContractMediaPath,
  isMediaUploaderRole,
  pathMatchesMimeType,
} from "../src/lib/admin/media-constants.ts";

// Server-decided bucket (owner decisions Option A / C4): contributors and editors are ALWAYS private; admins choose.
for (const role of ["contributor", "editor"]) {
  for (const requested of ["public", "private", undefined, null, "anything", 1]) {
    assert.equal(bucketForUpload(role, requested), "private", `${role} requesting ${String(requested)} must land in the private bucket`);
  }
}
assert.equal(bucketForUpload("admin", "public"), "public", "an administrator may upload straight to public (counts as publication approval)");
assert.equal(bucketForUpload("admin", "private"), "private");
// An unrecognised preference from an administrator falls back to private. The administrator's DEFAULT is open owner decision D-3.
assert.equal(bucketForUpload("admin", undefined), "private");
assert.equal(bucketForUpload("admin", "weird"), "private");
for (const role of ["viewer", "", "owner", "anon"]) assert.equal(bucketForUpload(role, "public"), "private", `${role || "(empty)"} never gets public`);

assert.equal(isMediaUploaderRole("contributor"), true);
assert.equal(isMediaUploaderRole("editor"), true);
assert.equal(isMediaUploaderRole("admin"), true);
assert.equal(isMediaUploaderRole("viewer"), false);
assert.equal(isMediaUploaderRole(""), false);

// MIME -> extension mapping (C3): exactly these three, nothing else, no "bin".
assert.deepEqual({ ...MIME_TO_EXTENSION }, { "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp" });
assert.deepEqual([...ALLOWED_MIME_TYPES].sort(), ["image/jpeg", "image/png", "image/webp"]);
assert.equal(extensionForMimeType("image/jpeg"), "jpg");
assert.equal(extensionForMimeType("image/png"), "png");
assert.equal(extensionForMimeType("image/webp"), "webp");
for (const mime of ALLOWED_MIME_TYPES) assert.notEqual(extensionForMimeType(mime), "bin");

// MIME validation: only the three image types. PDFs and video are not media uploads (PDFs stay in the edition-pdfs bucket).
for (const mime of ["video/mp4", "application/pdf", "image/svg+xml", "image/gif", "", "IMAGE/JPEG"]) {
  assert.equal(isAllowedMimeType(mime), false, `${mime || "(empty)"} must be rejected`);
}

// Path contract: uploads/<canonical-lowercase-uuid>.(jpg|png|webp)
const U = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d";
for (const ext of ["jpg", "png", "webp"]) assert.equal(isContractMediaPath(`uploads/${U}.${ext}`), true, `.${ext} accepted`);
const bad = [
  `uploads/${U.toUpperCase()}.jpg`, // uppercase uuid
  `uploads/${U}.JPG`, // uppercase extension
  `uploads/${U}.jpeg`, // not the contract extension
  `uploads/${U}.bin`, // no bin fallback
  `uploads/${U}`, // no extension
  `uploads/${U}.jpg/extra`,
  `uploads/${U}.a/b`, // slash in the extension (old filename.split pop() behaviour)
  `uploads/x/${U}.jpg`, // nested
  `elsewhere/${U}.jpg`,
  `uploads/../${U}.jpg`,
  `/uploads/${U}.jpg`,
  `uploads/${U.slice(0, 35)}.jpg`, // short uuid
  `uploads/${U.replace(/-/g, "")}.jpg`, // no hyphens
  `uploads/${U.replace("a", "g")}.jpg`, // non-hex
  `editions/${U}.pdf`, // PDFs are not media paths
  `uploads/${U}.jpg\n`, // trailing newline must not slip through $
  "",
];
for (const path of bad) assert.equal(isContractMediaPath(path), false, `must be rejected: ${JSON.stringify(path)}`);
assert.equal(MEDIA_PATH_PATTERN.source.includes("A-F"), false, "the contract pattern is lowercase only");

// The extension must be the one the MIME type maps to
assert.equal(pathMatchesMimeType(`uploads/${U}.jpg`, "image/jpeg"), true);
assert.equal(pathMatchesMimeType(`uploads/${U}.png`, "image/png"), true);
assert.equal(pathMatchesMimeType(`uploads/${U}.webp`, "image/webp"), true);
assert.equal(pathMatchesMimeType(`uploads/${U}.jpg`, "image/png"), false, "extension/MIME mismatch");
assert.equal(pathMatchesMimeType(`uploads/${U}.png`, "image/jpeg"), false);
assert.equal(pathMatchesMimeType(`uploads/${U}.png`, "video/mp4"), false, "a disallowed MIME type never matches");
assert.equal(pathMatchesMimeType(`uploads/${U}.bin`, "image/jpeg"), false);

// A server-generated path (crypto.randomUUID) always satisfies the contract
for (let i = 0; i < 50; i++) {
  for (const mime of ALLOWED_MIME_TYPES) assert.equal(pathMatchesMimeType(`uploads/${crypto.randomUUID()}.${extensionForMimeType(mime)}`, mime), true);
}
console.log("media bucket / path contract tests passed");
