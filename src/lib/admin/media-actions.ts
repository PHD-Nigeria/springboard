"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { getAdminSession } from "@/lib/auth/session";
import { getPublicUrl, STORAGE_BUCKETS } from "@/lib/storage/buckets";
import { listMedia, type AdminMediaRow } from "@/lib/admin/queries";
import { logAuditEvent } from "@/lib/admin/audit";
import {
  MAX_FILE_SIZE_BYTES,
  bucketForUpload,
  canReplaceMedia,
  extensionForMimeType,
  isAllowedMimeType,
  isMediaUploaderRole,
  MEDIA_UPLOAD_ERRORS,
  pathMatchesMimeType,
  removalConfirmed,
  replaceRefusalMessage,
  UPLOADED_COPY_REMAINS_NOTE,
  withFileRemains,
} from "@/lib/admin/media-constants";

const MEDIA_ROW_SELECT = "id, bucket, storage_path, original_filename, alt_text, caption, mime_type, width, height, file_size_bytes, created_at";

export interface MediaActionResult {
  error: string | null;
  media?: AdminMediaRow;
}

/** Postgres/PostgREST errors are technical; RLS denials in particular should read as a permissions message. */
function describeError(message: string): string {
  if (message.includes("row-level security") || message.includes("permission denied")) {
    return "You don't have permission to do that with your current role.";
  }
  return message;
}

/**
 * Stricter than describeError above: used only by the two direct-upload
 * actions below, whose Storage-side errors are more likely to echo internal
 * details (bucket ids, storage paths, provider-specific wording) that
 * shouldn't reach an editor's screen even indirectly. The one recognizable,
 * safe-to-show case is a permissions denial; everything else collapses to
 * whichever MEDIA_UPLOAD_ERRORS message the caller passes as `fallback` —
 * specific to what step failed, never the raw error. The real text always
 * still goes to the server log the caller already writes via console.error
 * before calling this.
 */
function describeUploadError(message: string, fallback: string): string {
  if (message.includes("row-level security") || message.includes("permission denied")) {
    return MEDIA_UPLOAD_ERRORS.PERMISSION_DENIED;
  }
  return fallback;
}

export interface CreateMediaUploadUrlInput {
  filename: string;
  mimeType: string;
  fileSize: number;
  /**
   * A preference, honoured ONLY for administrators (who may upload straight to public). For contributors and editors the
   * server ignores it and always uses the private bucket (see bucketForUpload).
   */
  bucket?: "public" | "private";
}

export interface CreateMediaUploadUrlResult {
  error: string | null;
  signedUrl?: string;
  token?: string;
  path?: string;
  bucket?: "public" | "private";
}

/**
 * Step 1 of the direct-to-Storage upload flow (see docs/architecture.md-
 * adjacent design discussion): issues a short-lived, path-scoped Storage
 * upload authorization instead of accepting the file itself, so the actual
 * binary never has to pass through a Server Action (and therefore never
 * hits Vercel's ~4.5MB function payload limit, which is what made the old
 * single-request uploadMediaAction unable to reach this app's real 25MB
 * limit in production).
 *
 * `createSignedUploadUrl` requires exactly the `insert` permission on
 * `storage.objects` per the Supabase SDK's own documented contract — i.e.
 * this call is gated by the media_private_write/media_public_write Storage
 * policies (20260812011200_storage_buckets.sql; admin-only public INSERT and
 * the private path contract arrive with M8). A viewer or signed-out caller is
 * refused here and never receives a token. Independently of those policies,
 * this action refuses any caller who is not signed-in staff, and decides the
 * bucket from the caller's ROLE: contributors and editors get a private
 * path only; only an administrator may be issued a public one. The object
 * path is `uploads/<lowercase-uuid>.<jpg|png|webp>`, the extension derived
 * from the validated MIME type, never from the filename.
 *
 * The size/MIME checks here are defense-in-depth against a client that
 * skipped its own pre-check or is lying — the real, unbypassable ceiling is
 * the bucket's own file_size_limit/allowed_mime_types
 * (20260812020100_harden_storage_buckets.sql), enforced by Storage itself
 * at upload time regardless of what this action believes.
 */
export async function createMediaUploadUrlAction(input: CreateMediaUploadUrlInput): Promise<CreateMediaUploadUrlResult> {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return { error: MEDIA_UPLOAD_ERRORS.SESSION_EXPIRED_BEFORE_UPLOAD };

  const session = await getAdminSession();
  if (!session || !isMediaUploaderRole(session.role)) return { error: MEDIA_UPLOAD_ERRORS.PERMISSION_DENIED };

  if (!input.filename || input.fileSize <= 0) {
    return { error: MEDIA_UPLOAD_ERRORS.NO_FILE };
  }
  if (!isAllowedMimeType(input.mimeType)) {
    return { error: MEDIA_UPLOAD_ERRORS.UNSUPPORTED_TYPE };
  }
  if (input.fileSize > MAX_FILE_SIZE_BYTES) {
    return { error: MEDIA_UPLOAD_ERRORS.FILE_TOO_LARGE };
  }

  const bucket = bucketForUpload(session.role, input.bucket);
  const bucketId = bucket === "public" ? "media-public" : "media-private";
  // crypto.randomUUID() is always canonical lowercase; the extension comes from the validated MIME type (no "bin" fallback).
  const storagePath = `uploads/${crypto.randomUUID()}.${extensionForMimeType(input.mimeType)}`;

  const { data, error } = await supabase.storage.from(bucketId).createSignedUploadUrl(storagePath);
  if (error) {
    console.error("createMediaUploadUrlAction: createSignedUploadUrl failed:", error.message);
    return { error: describeUploadError(error.message, MEDIA_UPLOAD_ERRORS.SIGNED_URL_FAILED) };
  }

  return { error: null, signedUrl: data.signedUrl, token: data.token, path: storagePath, bucket };
}

export interface CompleteMediaUploadInput {
  path: string;
  /** A preference honoured only for administrators (see CreateMediaUploadUrlInput.bucket); for everyone else the server uses private. */
  bucket?: "public" | "private";
  originalFilename: string;
  mimeType: string;
  fileSize: number;
  altText: string | null;
  caption: string | null;
  /** Measured in the browser before upload (optional). Accepted only as whole numbers in a sane range; anything else is stored as unknown. */
  width?: number | null;
  height?: number | null;
}

function sanePixelSize(value: unknown): number | null {
  return typeof value === "number" && Number.isInteger(value) && value >= 1 && value <= 30000 ? value : null;
}

/**
 * Step 3 (after the browser has PUT the file straight to Storage using the
 * signed URL from createMediaUploadUrlAction, step 2) — records the
 * public.media row, exactly the way uploadMediaAction used to after its own
 * (server-mediated) upload, and keeps the same rollback behavior: an insert
 * failure deletes the just-uploaded Storage object rather than leaving an
 * unreferenced file behind.
 *
 * Two checks exist here that the old single-request flow never needed,
 * because the file now arrives via a step this action didn't witness:
 *  - `list()` confirms an object genuinely exists at `path` before trusting
 *    it — closes "insert a row pointing at nothing."
 *  - a pre-existing `media` row for the same `path` is refused — closes a
 *    second/duplicate claim of the same upload.
 * See the design discussion's "arbitrary public.media record" section for
 * the reasoning and its accepted residual risk.
 */
export async function completeMediaUploadAction(input: CompleteMediaUploadInput): Promise<MediaActionResult> {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) {
    return { error: MEDIA_UPLOAD_ERRORS.SESSION_EXPIRED_BEFORE_SAVE };
  }

  const session = await getAdminSession();
  if (!session || !isMediaUploaderRole(session.role)) return { error: MEDIA_UPLOAD_ERRORS.PERMISSION_DENIED };

  if (!isAllowedMimeType(input.mimeType)) {
    return { error: MEDIA_UPLOAD_ERRORS.UNSUPPORTED_TYPE };
  }
  if (input.fileSize > MAX_FILE_SIZE_BYTES) {
    return { error: MEDIA_UPLOAD_ERRORS.FILE_TOO_LARGE };
  }
  // Storage paths are always this action's/createMediaUploadUrlAction's own
  // `uploads/<lowercase-uuid>.<jpg|png|webp>` convention, and the extension
  // must be the one the (validated) MIME type maps to — anything else was
  // never legitimately issued by this app.
  if (!pathMatchesMimeType(input.path, input.mimeType)) {
    return { error: MEDIA_UPLOAD_ERRORS.INVALID_REFERENCE };
  }

  // The server decides the bucket from the caller's role (contributors and editors: private; administrators: their
  // choice); the client's value is only a preference an administrator may express.
  const bucket = bucketForUpload(session.role, input.bucket);
  const bucketId = bucket === "public" ? "media-public" : "media-private";
  const folder = input.path.includes("/") ? input.path.split("/").slice(0, -1).join("/") : undefined;
  const filenamePart = input.path.split("/").pop() ?? input.path;

  const { data: listing, error: listError } = await supabase.storage.from(bucketId).list(folder, { search: filenamePart });
  if (listError) {
    console.error("completeMediaUploadAction: list() failed:", listError.message);
    return { error: describeUploadError(listError.message, MEDIA_UPLOAD_ERRORS.VERIFY_FAILED) };
  }
  if (!listing.some((entry) => entry.name === filenamePart)) {
    return { error: MEDIA_UPLOAD_ERRORS.OBJECT_NOT_FOUND };
  }

  const { data: alreadyClaimed, error: claimCheckError } = await supabase
    .from("media")
    .select("id")
    // Bucket-aware: the unique index is (bucket, storage_path), so the same path in the OTHER bucket is not a duplicate.
    .eq("bucket", bucket)
    .eq("storage_path", input.path)
    .maybeSingle();
  if (claimCheckError) {
    console.error("completeMediaUploadAction: duplicate-claim check failed:", claimCheckError.message);
    return { error: describeUploadError(claimCheckError.message, MEDIA_UPLOAD_ERRORS.VERIFY_FAILED) };
  }
  if (alreadyClaimed) {
    return { error: MEDIA_UPLOAD_ERRORS.ALREADY_SAVED };
  }

  const { data, error: insertError } = await supabase
    .from("media")
    .insert({
      bucket,
      storage_path: input.path,
      original_filename: input.originalFilename || null,
      mime_type: input.mimeType,
      file_size_bytes: input.fileSize,
      // width/height come from the browser (it can decode the image; this server runtime cannot). They only
      // drive the orientation badge, never any rendering, so an absent or implausible value is simply stored as null.
      width: sanePixelSize(input.width),
      height: sanePixelSize(input.height),
      alt_text: input.altText,
      caption: input.caption,
      uploaded_by: user.id,
    })
    .select(MEDIA_ROW_SELECT)
    .single();

  if (insertError) {
    // Try to roll back the orphaned upload. Contributors have NO Storage delete policy (deliberately), so for them
    // remove() succeeds with an empty list instead of an error; only report cleanup if the object is in the returned
    // list. Otherwise say so honestly: the object may remain until the scheduled cleanup removes unsaved uploads.
    const { data: removed, error: removeError } = await supabase.storage.from(bucketId).remove([input.path]);
    const cleaned = removalConfirmed(removed, removeError, input.path);
    console.error("completeMediaUploadAction: insert failed:", insertError.message, cleaned ? "(upload removed)" : "(upload NOT removed; left for scheduled cleanup)");
    const message = describeUploadError(insertError.message, MEDIA_UPLOAD_ERRORS.SAVE_FAILED);
    return { error: cleaned ? message : withFileRemains(message) };
  }

  await logAuditEvent(supabase, {
    actorUserId: user.id,
    action: "UPLOAD",
    entityType: "MEDIA",
    entityId: data.id,
    metadata: { filename: data.original_filename, bucket: data.bucket },
  });

  revalidatePath("/admin/media");

  return {
    error: null,
    media: { ...data, url: data.bucket === "public" ? getPublicUrl(supabase, data.storage_path) : null },
  };
}

export async function searchMediaAction(query?: string, bucket?: "public" | "private"): Promise<AdminMediaRow[]> {
  return listMedia(query, bucket);
}

export interface MediaDuplicateMatch {
  id: string;
  original_filename: string;
  file_size_bytes: number | null;
  bucket: "public" | "private";
  created_at: string;
  /** Same filename AND same byte size — a probable duplicate. False means only the filename matches. */
  sameSize: boolean;
}

export interface FindMediaDuplicatesResult {
  error: string | null;
  /** One entry per input file, in the same order: the existing Media Library rows that share its filename (case-insensitive). */
  matches: MediaDuplicateMatch[][];
}

const DUPLICATE_LOOKUP_MAX_FILES = 200;
const DUPLICATE_LOOKUP_MAX_ROWS = 5000;

/**
 * Read-only lookup behind the batch importer's duplicate warnings. It never
 * writes, never deletes, and never touches Storage. Matching is done here in
 * application code rather than by interpolating filenames into a PostgREST
 * filter — filenames can contain commas and parentheses, which that syntax
 * treats as structure. Runs through the signed-in user's RLS-scoped client,
 * so it can only ever see rows that user can already see in the Library.
 */
export async function findMediaDuplicatesAction(files: { name: string; size: number }[]): Promise<FindMediaDuplicatesResult> {
  const session = await getAdminSession();
  if (!session) return { error: "Your session has expired — sign in again.", matches: [] };
  if (!Array.isArray(files) || files.length > DUPLICATE_LOOKUP_MAX_FILES) {
    return { error: "Too many files to check at once.", matches: [] };
  }
  if (!files.every((file) => typeof file?.name === "string" && file.name.length <= 255 && Number.isFinite(file.size))) {
    return { error: "Invalid file list.", matches: [] };
  }

  const supabase = await createClient();
  const { data, error } = await supabase
    .from("media")
    .select("id, original_filename, file_size_bytes, bucket, created_at")
    .not("original_filename", "is", null)
    .limit(DUPLICATE_LOOKUP_MAX_ROWS);
  if (error) {
    console.error("findMediaDuplicatesAction: lookup failed:", error.message);
    return { error: "Couldn't check the Media Library for duplicates.", matches: [] };
  }
  if ((data?.length ?? 0) >= DUPLICATE_LOOKUP_MAX_ROWS) {
    return { error: "The Media Library is too large to check for duplicates here.", matches: [] };
  }

  const byName = new Map<string, NonNullable<typeof data>>();
  for (const row of data ?? []) {
    const key = (row.original_filename ?? "").toLowerCase();
    byName.set(key, [...(byName.get(key) ?? []), row]);
  }

  return {
    error: null,
    matches: files.map((file) =>
      (byName.get(file.name.toLowerCase()) ?? []).map((row) => ({
        id: row.id,
        original_filename: row.original_filename ?? "",
        file_size_bytes: row.file_size_bytes,
        bucket: row.bucket,
        created_at: row.created_at,
        sameSize: row.file_size_bytes === file.size,
      }))
    ),
  };
}

const PREVIEW_MAX_IDS = 100;
const PREVIEW_TTL_SECONDS = 600;
const UUID_PATTERN = /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/;

/**
 * Short-lived signed URLs so editors can see private images in the admin
 * Media Library before anything is promoted. Authorisation happens twice,
 * before any URL exists: the caller must be a signed-in staff member
 * (contributor and above — the same rule that already lets them read the
 * private bucket), and both the `media` lookup and Storage's own
 * `createSignedUrls` run through that user's RLS-scoped client, so the
 * `media_private_read` policy has the final say. Only rows whose bucket is
 * actually 'private' are signed. The URLs live ten minutes, are returned
 * only to this admin call, and are never written to a database, a page's
 * server-rendered data, or anything a public route reads.
 */
export async function getPrivateMediaPreviewUrlsAction(ids: string[]): Promise<{ error: string | null; urls: Record<string, string> }> {
  const session = await getAdminSession();
  if (!session) return { error: "Your session has expired — sign in again.", urls: {} };
  if (!Array.isArray(ids) || ids.length === 0) return { error: null, urls: {} };
  if (ids.length > PREVIEW_MAX_IDS || !ids.every((id) => typeof id === "string" && UUID_PATTERN.test(id))) {
    return { error: "Invalid preview request.", urls: {} };
  }

  const supabase = await createClient();
  const { data: rows, error } = await supabase.from("media").select("id, storage_path").eq("bucket", "private").in("id", ids);
  if (error) {
    console.error("getPrivateMediaPreviewUrlsAction: lookup failed:", error.message);
    return { error: "Couldn't load previews.", urls: {} };
  }
  if (!rows || rows.length === 0) return { error: null, urls: {} };

  const { data: signed, error: signError } = await supabase.storage
    .from(STORAGE_BUCKETS.private)
    .createSignedUrls(
      rows.map((row) => row.storage_path),
      PREVIEW_TTL_SECONDS
    );
  if (signError) {
    console.error("getPrivateMediaPreviewUrlsAction: signing failed:", signError.message);
    return { error: "Couldn't load previews.", urls: {} };
  }

  const idByPath = new Map(rows.map((row) => [row.storage_path, row.id]));
  const urls: Record<string, string> = {};
  for (const entry of signed ?? []) {
    const id = entry.path ? idByPath.get(entry.path) : undefined;
    if (id && entry.signedUrl && !entry.error) urls[id] = entry.signedUrl;
  }
  return { error: null, urls };
}

export async function updateMediaAction(
  id: string,
  fields: { alt_text?: string | null; caption?: string | null }
): Promise<MediaActionResult> {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return { error: "Your session has expired — sign in again." };

  // media_write requires contributor+ for both USING and WITH CHECK — a
  // rejected update filters the row out silently (0 rows, no thrown error)
  // rather than throwing, same as every other admin mutation. `.select("id")`
  // is what makes that detectable — see content-actions.ts's applyStatusTransition
  // for the fuller explanation of why this matters.
  const { data, error } = await supabase.from("media").update(fields).eq("id", id).select("id");
  if (error) return { error: describeError(error.message) };
  if (!data || data.length === 0) {
    return { error: "You don't have permission to do that with your current role." };
  }

  await logAuditEvent(supabase, { actorUserId: user.id, action: "UPDATE", entityType: "MEDIA", entityId: id, metadata: fields });

  revalidatePath("/admin/media");
  return { error: null };
}

export interface MediaUsageRow {
  type: "cover image" | "contributor portrait" | "publication cover" | "inline image";
  title: string;
  href: string;
}

/**
 * Determines what currently references a media row before a delete is
 * allowed to proceed, so the UI can warn instead of silently breaking a
 * live reference. Cover/avatar/publication-cover references are simple
 * foreign-key columns; inline image/gallery blocks live inside content's
 * JSON body, which PostgREST can't filter on directly, so those rows are
 * scanned in application code — acceptable at this CMS's scale, and far
 * simpler than a fragile jsonb-containment query.
 */
export async function getMediaUsageAction(id: string): Promise<MediaUsageRow[]> {
  const supabase = await createClient();
  const usage: MediaUsageRow[] = [];

  const [coverResult, avatarResult, pubCoverResult, bodyResult] = await Promise.all([
    supabase.from("content").select("id, title, slug").eq("cover_media_id", id),
    supabase.from("authors").select("id, name, slug").eq("avatar_media_id", id),
    supabase.from("publications").select("id, title, slug").eq("cover_media_id", id),
    supabase.from("content").select("id, title, slug, body"),
  ]);

  for (const row of coverResult.data ?? []) {
    usage.push({ type: "cover image", title: row.title, href: `/admin/content/${row.id}` });
  }
  for (const row of avatarResult.data ?? []) {
    usage.push({ type: "contributor portrait", title: row.name, href: `/admin/contributors/${row.id}` });
  }
  for (const row of pubCoverResult.data ?? []) {
    usage.push({ type: "publication cover", title: row.title, href: `/admin/publications` });
  }
  for (const row of bodyResult.data ?? []) {
    const body = row.body as { blocks?: Array<{ type: string; mediaId?: string; mediaIds?: string[] }> } | null;
    const referenced = (body?.blocks ?? []).some(
      (block) => block.mediaId === id || (Array.isArray(block.mediaIds) && block.mediaIds.includes(id))
    );
    if (referenced) usage.push({ type: "inline image", title: row.title, href: `/admin/content/${row.id}` });
  }

  return usage;
}

/**
 * Deletes the DB row before the Storage object (not after) — if the row
 * delete fails, nothing changes; if the Storage delete then fails, the
 * result is an orphaned file with no reference anywhere, which is inert
 * rather than a broken image reference still pointing at a missing file.
 * Callers are expected to have already surfaced getMediaUsageAction's
 * results and gotten explicit confirmation — this action itself doesn't
 * re-check usage, matching the brief's "Delete anyway" override.
 *
 * Admin-only, matching the brief's security section verbatim ("only admins
 * delete media") — checked here at the application layer, and also the
 * real boundary via media_delete (20260814010000_media_admin_only_delete_and_promote.sql),
 * which replaced the previous contributor+ media_write policy's DELETE grant.
 */
export async function deleteMediaAction(id: string, bucket: "public" | "private", storagePath: string) {
  const session = await getAdminSession();
  if (!session || session.role !== "admin") {
    return { error: "Only admins can delete media." };
  }

  const supabase = await createClient();

  const { data, error: deleteRowError } = await supabase.from("media").delete().eq("id", id).select("id, original_filename");
  if (deleteRowError) return { error: describeError(deleteRowError.message) };
  if (!data || data.length === 0) {
    return { error: "You don't have permission to delete this — only admins can." };
  }

  const bucketId = bucket === "public" ? "media-public" : "media-private";
  await supabase.storage.from(bucketId).remove([storagePath]);

  await logAuditEvent(supabase, {
    actorUserId: session.userId,
    action: "DELETE",
    entityType: "MEDIA",
    entityId: id,
    metadata: { filename: data[0]?.original_filename, bucket },
  });

  revalidatePath("/admin/media");
  return { error: null };
}

/**
 * The Private -> Public promotion contract: download the private object,
 * upload it into the public bucket, confirm that succeeded, THEN flip the
 * media row's bucket — never the other way around, so a failure partway
 * through never leaves the database pointing at an object that doesn't
 * actually exist in the bucket it claims. The row's id and storage_path
 * stay the same (only `bucket` changes), so every existing reference
 * (cover_media_id, avatar_media_id, block mediaId) keeps working with no
 * further changes needed anywhere else. Deleting the old private copy is
 * attempted last and its failure is tolerated — a leftover private object
 * is an inert orphan, not a correctness problem.
 *
 * Explicitly admin-only at the application layer, matching the brief's
 * security section verbatim ("only admins promote private media") — this
 * is also enforced at the real boundary by prevent_media_bucket_change
 * (20260814010000_media_admin_only_delete_and_promote.sql), a trigger that
 * blocks any non-admin from changing `bucket` on public.media directly, so
 * this action is the only path that can ever move something into 'public'.
 */
export async function promoteMediaAction(id: string): Promise<MediaActionResult> {
  const session = await getAdminSession();
  if (!session || session.role !== "admin") {
    return { error: "Only admins can promote media to public." };
  }

  const supabase = await createClient();
  const { data: existing, error: fetchError } = await supabase
    .from("media")
    .select(MEDIA_ROW_SELECT)
    .eq("id", id)
    .maybeSingle();
  if (fetchError) return { error: describeError(fetchError.message) };
  if (!existing) return { error: "That media item no longer exists." };
  if (existing.bucket === "public") return { error: "This item is already public." };

  const { data: fileData, error: downloadError } = await supabase.storage
    .from(STORAGE_BUCKETS.private)
    .download(existing.storage_path);
  if (downloadError || !fileData) {
    return { error: `Couldn't read the private file to promote it: ${downloadError?.message ?? "unknown error"}` };
  }

  const { error: uploadError } = await supabase.storage
    .from(STORAGE_BUCKETS.public)
    .upload(existing.storage_path, fileData, {
      contentType: existing.mime_type ?? undefined,
      upsert: false,
    });
  if (uploadError) {
    return { error: `Couldn't write the public copy: ${uploadError.message}` };
  }

  // Confirm the public object is actually readable before touching the
  // database — this is the step that keeps a failed promotion from ever
  // leaving the row claiming 'public' for an object that isn't really there.
  const { data: verifyData, error: verifyError } = await supabase.storage
    .from(STORAGE_BUCKETS.public)
    .list(existing.storage_path.split("/").slice(0, -1).join("/") || undefined, {
      search: existing.storage_path.split("/").pop(),
    });
  if (verifyError || !verifyData || verifyData.length === 0) {
    await supabase.storage.from(STORAGE_BUCKETS.public).remove([existing.storage_path]);
    return { error: "Promotion failed verification — the public copy could not be confirmed. Nothing was changed." };
  }

  const { data: updated, error: updateError } = await supabase
    .from("media")
    .update({ bucket: "public" })
    .eq("id", id)
    .select(MEDIA_ROW_SELECT)
    .single();
  if (updateError || !updated) {
    // Roll back the public copy so we don't leave an orphaned public object
    // for a row that's still marked private.
    await supabase.storage.from(STORAGE_BUCKETS.public).remove([existing.storage_path]);
    return { error: "Couldn't update the media record after promoting the file. Nothing is public yet." };
  }

  // Best-effort cleanup of the now-superseded private copy — a leftover
  // private object is harmless, so its failure isn't reported as an error.
  await supabase.storage.from(STORAGE_BUCKETS.private).remove([existing.storage_path]);

  await logAuditEvent(supabase, {
    actorUserId: session.userId,
    action: "PROMOTE",
    entityType: "MEDIA",
    entityId: id,
    metadata: { filename: existing.original_filename, bucket_before: "private", bucket_after: "public" },
  });

  revalidatePath("/admin/media");
  return { error: null, media: { ...updated, url: getPublicUrl(supabase, updated.storage_path) } };
}

/**
 * Replaces the underlying file for an existing media row while preserving
 * its id — every existing reference (cover_media_id, avatar_media_id, block
 * mediaId) keeps pointing at the same row, so nothing else needs updating.
 * The new file is uploaded to a fresh path in the row's CURRENT bucket
 * first (so a failed upload never touches the working object), the row is
 * then repointed at the new path, and only then is the old object removed.
 * Replacement never changes public/private status — a public item replaced
 * stays public, a private item replaced stays private; promotion is a
 * separate, explicit step.
 *
 * Who may replace (owner decisions Option A, D1 — see canReplaceMedia): a PUBLIC
 * item only an administrator; a PRIVATE item an administrator or editor, or the
 * contributor who uploaded it. The new object always gets a contract path
 * (`uploads/<lowercase-uuid>.<jpg|png|webp>`, extension from the MIME type).
 */
export async function replaceMediaAction(id: string, formData: FormData): Promise<MediaActionResult> {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return { error: "Your session has expired — sign in again." };

  const file = formData.get("file");
  if (!(file instanceof File) || file.size === 0) return { error: "Choose a replacement file." };
  if (!isAllowedMimeType(file.type)) return { error: "Only JPEG, PNG, or WebP images are supported here." };
  if (file.size > MAX_FILE_SIZE_BYTES) return { error: "That file is larger than the 25MB limit." };

  const { data: existing, error: fetchError } = await supabase
    .from("media")
    .select(`${MEDIA_ROW_SELECT}, uploaded_by` as const)
    .eq("id", id)
    .maybeSingle();
  if (fetchError) return { error: describeError(fetchError.message) };
  if (!existing) return { error: "That media item no longer exists." };

  // Ownership is checked before anything is uploaded: a contributor may replace only files they uploaded (editors and
  // admins any file). The database enforces the same rule; refusing here means a predictable refusal never leaves an
  // uploaded object behind, which matters because a contributor cannot delete Storage objects to clean one up.
  const session = await getAdminSession();
  if (!session || !canReplaceMedia(session.role, user.id, existing.uploaded_by, existing.bucket)) return { error: replaceRefusalMessage(existing.bucket) };

  const bucketId = existing.bucket === "public" ? STORAGE_BUCKETS.public : STORAGE_BUCKETS.private;
  const newStoragePath = `uploads/${crypto.randomUUID()}.${extensionForMimeType(file.type)}`;

  const { error: uploadError } = await supabase.storage.from(bucketId).upload(newStoragePath, file, {
    contentType: file.type,
    upsert: false,
  });
  if (uploadError) return { error: `Upload failed: ${uploadError.message}` };

  const { data: updated, error: updateError } = await supabase
    .from("media")
    .update({
      storage_path: newStoragePath,
      original_filename: file.name || null,
      mime_type: file.type,
      file_size_bytes: file.size,
      width: null,
      height: null,
    })
    .eq("id", id)
    .select(MEDIA_ROW_SELECT)
    .single();
  if (updateError || !updated) {
    const { data: removedNew, error: removeNewError } = await supabase.storage.from(bucketId).remove([newStoragePath]);
    const cleanedNew = removalConfirmed(removedNew, removeNewError, newStoragePath);
    if (!cleanedNew) console.error("replaceMediaAction: update failed and the new upload was NOT removed:", newStoragePath);
    return {
      error: "You don't have permission to replace this — it may not be editable in your role." + (cleanedNew ? "" : UPLOADED_COPY_REMAINS_NOTE),
    };
  }

  // Best-effort: the new object is already live and referenced, so a failure
  // here just leaves a harmless orphaned copy of the old file.
  await supabase.storage.from(bucketId).remove([existing.storage_path]);

  await logAuditEvent(supabase, {
    actorUserId: user.id,
    action: "REPLACE",
    entityType: "MEDIA",
    entityId: id,
    metadata: { filename_before: existing.original_filename, filename_after: file.name },
  });

  revalidatePath("/admin/media");
  return {
    error: null,
    media: { ...updated, url: updated.bucket === "public" ? getPublicUrl(supabase, updated.storage_path) : null },
  };
}
