/**
 * Single source of truth for media-upload limits, shared between server
 * code (createMediaUploadUrlAction/completeMediaUploadAction) and client
 * code (the upload orchestrator's pre-check, MediaLibrary/MediaPicker's
 * `accept` attributes) — previously these lived only inside
 * media-actions.ts, duplicated nowhere, but the direct-upload architecture
 * needs the exact same values on both sides of the network boundary, so
 * they're pulled out here rather than copied. No "use server"/"server-only"
 * here deliberately: this file must be importable from Client Components.
 */

export const ALLOWED_MIME_TYPES = ["image/jpeg", "image/png", "image/webp"] as const;

export type AllowedMimeType = (typeof ALLOWED_MIME_TYPES)[number];

// Matches the media-public/media-private Storage buckets' own file_size_limit
// (see supabase/migrations/20260812020100_harden_storage_buckets.sql) — kept
// in sync manually since Storage bucket config isn't introspectable at build
// time; the bucket's own limit is still the real, unbypassable enforcement
// point (see completeMediaUploadAction's doc comment).
export const MAX_FILE_SIZE_BYTES = 25 * 1024 * 1024;

/**
 * The one extension each allowed MIME type may carry. The extension of a stored object is ALWAYS derived from the
 * validated MIME type through this map — never from the uploaded filename (the old `filename.split(".").pop() || "bin"`
 * could yield "bin", an uppercase extension, or text containing "/" that built a nested path).
 */
export const MIME_TO_EXTENSION = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
} as const satisfies Record<AllowedMimeType, string>;

export type MediaExtension = (typeof MIME_TO_EXTENSION)[AllowedMimeType];

export function extensionForMimeType(mimeType: AllowedMimeType): MediaExtension {
  return MIME_TO_EXTENSION[mimeType];
}

/**
 * The media object-path contract (owner decision C3): `uploads/<canonical-lowercase-uuid>.(jpg|png|webp)`.
 * Applies to every role. The same pattern is enforced in four places that must stay identical:
 * createMediaUploadUrlAction, completeMediaUploadAction, replaceMediaAction (all via this module),
 * the media_enforce_contributor_scope trigger (M7R) and the media-private INSERT policy (M8).
 * PDFs are not media: they stay `editions/<uuid>.pdf` in the separate edition-pdfs bucket.
 */
export const MEDIA_PATH_PATTERN = /^uploads\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$/;

export function isContractMediaPath(path: string): boolean {
  return MEDIA_PATH_PATTERN.test(path);
}

/** True when the path's extension is the one this MIME type maps to (e.g. `.png` for image/png). */
export function pathMatchesMimeType(path: string, mimeType: string): boolean {
  if (!isAllowedMimeType(mimeType) || !isContractMediaPath(path)) return false;
  return path.endsWith(`.${MIME_TO_EXTENSION[mimeType]}`);
}

/** Roles that may sign in to the admin area and upload media. Anything else (viewer, unknown) never uploads. */
export function isMediaUploaderRole(role: string): role is "contributor" | "editor" | "admin" {
  return role === "contributor" || role === "editor" || role === "admin";
}

/**
 * Where a NEW upload lands, decided by the SERVER from the caller's role (owner decisions: Option A, C4):
 *  - contributors and editors always upload to the private bucket, whatever the client asks for;
 *  - an administrator may upload straight to the public bucket (an intentional admin upload counts as publication
 *    approval) or to the private bucket. Which one is the administrator's DEFAULT when the client expresses no
 *    preference is open owner decision D-3 and is deliberately NOT decided here: this function honours the bucket the
 *    caller asked for, and the admin upload screens keep the value they already send.
 * Everything else (viewer, unknown role) is refused by the caller before this is reached; if it is reached anyway the
 * answer is private.
 */
export function bucketForUpload(role: string, requested: unknown): "public" | "private" {
  if (role === "admin" && (requested === "public" || requested === "private")) return requested;
  return "private";
}

export function isAllowedMimeType(mimeType: string): mimeType is AllowedMimeType {
  return (ALLOWED_MIME_TYPES as readonly string[]).includes(mimeType);
}

/**
 * Every user-facing message the direct upload flow can show, in one place —
 * used by both the client pre-check (media-upload-client.ts) and every
 * server-side check that mirrors it (media-actions.ts's
 * createMediaUploadUrlAction/completeMediaUploadAction), so the same failure
 * always reads the same way regardless of which side of the network
 * boundary caught it first.
 *
 * Each one is deliberately self-contained: what happened, whether the file
 * ended up in the Media Library, and what to do next — never a raw
 * Supabase/Postgres message, a stack trace, or anything else that belongs
 * only in a server log. Where the underlying cause is genuinely one this
 * app can't distinguish safely (a name collision with "unexpected" below),
 * UNEXPECTED is the deliberately generic fallback — never a raw error string.
 */
export const MEDIA_UPLOAD_ERRORS = {
  NO_FILE: "Choose a file to upload.",
  FILE_TOO_LARGE: "This file is too large. Springboard accepts files up to 25MB — please choose a smaller file.",
  UNSUPPORTED_TYPE: "This file type isn't supported. Springboard accepts JPEG, PNG, or WebP images — please choose one of those.",
  SESSION_EXPIRED_BEFORE_UPLOAD: "Your session has expired. Sign in again, then try uploading your file.",
  SESSION_EXPIRED_BEFORE_SAVE:
    "Your session expired before this upload could be saved. The file wasn't added to the Media Library — sign in again, then try uploading it once more.",
  PERMISSION_DENIED: "You don't have permission to upload media. Contact an Editor or Administrator if you believe you should have access.",
  SIGNED_URL_FAILED: "We couldn't prepare this upload. The file wasn't added to the Media Library — please try again. If the problem continues, contact the technical team.",
  STORAGE_NETWORK_FAILURE:
    "We couldn't upload this file because the connection was interrupted. The file wasn't added to the Media Library — check your connection and try again.",
  STORAGE_UPLOAD_FAILED:
    "We couldn't upload this file to storage. The file wasn't added to the Media Library — please try again. If the problem continues, contact the technical team.",
  VERIFY_FAILED:
    "We couldn't confirm this upload finished. The file wasn't added to the Media Library — please try again. If the problem continues, contact the technical team.",
  OBJECT_NOT_FOUND: "We couldn't find the uploaded file — it may not have finished uploading. Please try uploading it again.",
  ALREADY_SAVED: "This file has already been saved to the Media Library — no need to upload it again.",
  SAVE_FAILED:
    "The file was uploaded, but Springboard couldn't finish saving it to the Media Library. Please try again. If the problem continues, contact the technical team.",
  INVALID_REFERENCE: "That upload reference isn't valid. The file wasn't added to the Media Library — please try uploading it again.",
  UNEXPECTED: "Something went wrong while uploading this file. Please try again. If the problem continues, contact the technical team.",
  // Used only when the compensating Storage removal could NOT be confirmed (see removalConfirmed): the message must not claim
  // the uploaded file is gone. It is not in the Media Library; Springboard's daily cleanup job removes unsaved uploads.
  SAVE_FAILED_FILE_REMAINS:
    "The file was uploaded, but Springboard couldn't finish saving it to the Media Library, and the uploaded copy could not be removed automatically. It was not added to the Media Library; Springboard's scheduled cleanup removes unsaved uploads within about two days. Please try again. If the problem continues, contact the technical team.",
  PERMISSION_DENIED_FILE_REMAINS:
    "You don't have permission to upload media. The uploaded copy could not be removed automatically and was not added to the Media Library; Springboard's scheduled cleanup removes unsaved uploads within about two days. Contact an Editor or Administrator if you believe you should have access.",
} as const;

/**
 * Supabase Storage `remove()` resolves with the list of objects it ACTUALLY removed. A removal that Row Level Security
 * refuses (a contributor has no delete policy on either media bucket, deliberately) removes nothing and returns an empty
 * list WITHOUT an error. So "no error" is never proof of cleanup: the object is gone only if it appears in the list.
 */
export function removalConfirmed(data: ReadonlyArray<{ name: string }> | null | undefined, error: unknown, path: string): boolean {
  if (error) return false;
  const leaf = path.slice(path.lastIndexOf("/") + 1);
  return Array.isArray(data) && data.some((entry) => entry?.name === path || entry?.name === leaf);
}

/** Swaps an upload-failure message for its honest "the uploaded copy may remain" variant. */
export function withFileRemains(message: string): string {
  return message === MEDIA_UPLOAD_ERRORS.PERMISSION_DENIED ? MEDIA_UPLOAD_ERRORS.PERMISSION_DENIED_FILE_REMAINS : MEDIA_UPLOAD_ERRORS.SAVE_FAILED_FILE_REMAINS;
}

/** Appended to a replace/promote failure message when the freshly written object could not be removed again. */
export const UPLOADED_COPY_REMAINS_NOTE =
  " The uploaded copy could not be removed automatically; it is not linked to this item and Springboard's scheduled cleanup removes unsaved uploads within about two days.";

/** Every one of these is safe to retry — a fresh attempt always gets a brand-new Storage path, so retrying never risks a collision or a duplicate upload. */
export const RETRYABLE_MEDIA_UPLOAD_ERRORS: readonly string[] = [
  MEDIA_UPLOAD_ERRORS.FILE_TOO_LARGE,
  MEDIA_UPLOAD_ERRORS.UNSUPPORTED_TYPE,
  MEDIA_UPLOAD_ERRORS.SESSION_EXPIRED_BEFORE_UPLOAD,
  MEDIA_UPLOAD_ERRORS.SESSION_EXPIRED_BEFORE_SAVE,
  MEDIA_UPLOAD_ERRORS.PERMISSION_DENIED,
  MEDIA_UPLOAD_ERRORS.SIGNED_URL_FAILED,
  MEDIA_UPLOAD_ERRORS.STORAGE_NETWORK_FAILURE,
  MEDIA_UPLOAD_ERRORS.STORAGE_UPLOAD_FAILED,
  MEDIA_UPLOAD_ERRORS.VERIFY_FAILED,
  MEDIA_UPLOAD_ERRORS.OBJECT_NOT_FOUND,
  MEDIA_UPLOAD_ERRORS.SAVE_FAILED,
  MEDIA_UPLOAD_ERRORS.SAVE_FAILED_FILE_REMAINS,
  MEDIA_UPLOAD_ERRORS.PERMISSION_DENIED_FILE_REMAINS,
  MEDIA_UPLOAD_ERRORS.INVALID_REFERENCE,
  MEDIA_UPLOAD_ERRORS.UNEXPECTED,
];

/** Token used in the media edition-usage map for content that has no edition. Client-safe, so it lives here rather than in the server-only queries module. */
export const NO_EDITION_TOKEN = "none";

/** Shown to a contributor who tries to replace a file someone else uploaded (the database enforces the same rule). */
export const REPLACE_NOT_OWNER_MESSAGE = "You can replace only files you uploaded. Ask an editor or administrator to replace this one.";

/** Shown to a contributor or editor who tries to replace a published (public) file. */
export const REPLACE_PUBLIC_ADMIN_ONLY_MESSAGE = "Only an administrator can replace a published (public) image. Upload the new version as a private image and ask an administrator to publish it.";

/**
 * Who may replace a media file (owner decisions Option A, D1):
 *  - a PUBLIC file: administrators only — contributors and editors never;
 *  - a PRIVATE file: administrators and editors always; a contributor only on a row they uploaded.
 * A row with no recorded uploader is replaceable by editors/admins only. Mirrors media_enforce_contributor_scope
 * (M7R, supabase/migrations/20261126030000) and the admin-only Storage UPDATE/INSERT policies (M8). Checked BEFORE
 * any upload so a refusal never leaves an uploaded object behind (a contributor has no Storage delete permission to
 * clean one up).
 */
export function canReplaceMedia(role: string, userId: string, uploadedBy: string | null | undefined, bucket: "public" | "private"): boolean {
  if (role === "admin") return true;
  if (bucket === "public") return false;
  if (role === "editor") return true;
  return role === "contributor" && Boolean(uploadedBy) && uploadedBy === userId;
}

/** The message to show when canReplaceMedia refuses. */
export function replaceRefusalMessage(bucket: "public" | "private"): string {
  return bucket === "public" ? REPLACE_PUBLIC_ADMIN_ONLY_MESSAGE : REPLACE_NOT_OWNER_MESSAGE;
}
