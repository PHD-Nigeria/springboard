import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/supabase/types";

/**
 * D-19 (owner decision): when content is published, scheduled, or saved while already live, and it references media
 * that is still PRIVATE, warn and require an explicit acknowledgement. Publication is never blocked.
 *
 * Why a warning and not a block: a private image on a published story is not exposed (public pages hide private media
 * and anonymous visitors cannot read private rows), it simply does not appear until an administrator promotes it.
 * This is an editorial convenience, not a security boundary: the real controls are the media policies/triggers
 * (M7R/M8), and a scheduled story becomes visible at publish_at with no human action, which no application check can cover.
 *
 * Deliberately NOT implemented here (open owner decisions): warning contributor draft saves (D-21), tying the
 * acknowledgement to a content version (D-22), and recording it in the audit log (D-23). The acknowledgement is tied
 * only to the exact set of private media referenced right now (see privateMediaAckToken).
 *
 * No "server-only" import on purpose: the pure helpers are unit-tested offline (scripts/test-private-media-warning.mjs)
 * and the result types are shared with Client Components.
 */

export interface PrivateMediaReference {
  id: string;
  filename: string | null;
  /** Where the image is used, in editor words: "cover image", "image block", "gallery", "video", "video thumbnail". */
  label: string;
}

export interface PrivateMediaWarning {
  items: PrivateMediaReference[];
  /** What the caller must send back to acknowledge exactly this set (see privateMediaAckToken). */
  token: string;
}

const UUID = /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/;

const BLOCK_LABELS: Record<string, string> = { image: "image block", gallery: "gallery", video: "video" };

/** Every media id a story references in its cover and its body blocks (image, gallery, video media and video thumbnail), with where it is used. First use of an id wins. */
export function collectMediaReferences(coverMediaId: string | null | undefined, body: unknown): Array<{ id: string; label: string }> {
  const found = new Map<string, string>();
  const add = (id: unknown, label: string) => {
    if (typeof id === "string" && UUID.test(id) && !found.has(id)) found.set(id, label);
  };
  add(coverMediaId, "cover image");
  const blocks = (body as { blocks?: unknown } | null | undefined)?.blocks;
  if (Array.isArray(blocks)) {
    for (const block of blocks) {
      if (!block || typeof block !== "object") continue;
      const b = block as { type?: unknown; mediaId?: unknown; mediaIds?: unknown; thumbnailMediaId?: unknown };
      const label = (typeof b.type === "string" && BLOCK_LABELS[b.type]) || "block";
      add(b.mediaId, label);
      if (Array.isArray(b.mediaIds)) for (const id of b.mediaIds) add(id, label);
      add(b.thumbnailMediaId, "video thumbnail");
    }
  }
  return [...found].map(([id, label]) => ({ id, label }));
}

/** The stable acknowledgement value for a set of private references: the sorted, de-duplicated ids joined by commas. */
export function privateMediaAckToken(items: ReadonlyArray<{ id: string }>): string {
  return [...new Set(items.map((item) => item.id))].sort().join(",");
}

/** True when this action is one D-19 covers: publishing, scheduling, or saving content that is already published or scheduled. */
export function needsPrivateMediaAcknowledgement(intent: string, currentStatus: string | null | undefined): boolean {
  if (intent === "publish" || intent === "schedule") return true;
  return intent === "save-draft" && (currentStatus === "published" || currentStatus === "scheduled");
}

/** Whether the caller has acknowledged exactly the private media that is referenced right now. */
export function isAcknowledged(items: ReadonlyArray<{ id: string }>, acknowledgedToken: string | null | undefined): boolean {
  return items.length === 0 || acknowledgedToken === privateMediaAckToken(items);
}

/** Shown when the private-media check itself could not be completed. Nothing is saved or published in that case. */
export const PRIVATE_MEDIA_CHECK_FAILED_MESSAGE =
  "We couldn't check whether this story uses private images, so nothing was saved or published. Please try again in a moment. If it keeps happening, contact the technical team.";

/** Largest number of ids sent in one `.in(...)` filter, so a long story cannot exceed URL limits. */
export const PRIVATE_MEDIA_LOOKUP_CHUNK = 100;

/** Either the check completed (`warning` is null when no private media is referenced) or it could not be completed. */
export type PrivateMediaCheck = { ok: true; warning: PrivateMediaWarning | null } | { ok: false };

/**
 * Looks up which of the referenced media rows are in the private bucket. Runs through the caller's RLS-scoped client, so a
 * row the caller cannot see is simply not reported. A lookup error is NEVER treated as "nothing private": it returns null
 * so the caller can refuse to save or publish (it must not fail open, and must never accept an acknowledgement it could
 * not verify). When every lookup succeeds, publication is still never blocked (D-19).
 */
export async function findPrivateMediaReferences(
  supabase: SupabaseClient<Database>,
  references: Array<{ id: string; label: string }>
): Promise<PrivateMediaReference[] | null> {
  if (references.length === 0) return [];
  const labelById = new Map(references.map((reference) => [reference.id, reference.label]));
  const ids = references.map((reference) => reference.id);
  const found: PrivateMediaReference[] = [];
  for (let i = 0; i < ids.length; i += PRIVATE_MEDIA_LOOKUP_CHUNK) {
    const { data, error } = await supabase
      .from("media")
      .select("id, original_filename, bucket")
      .in("id", ids.slice(i, i + PRIVATE_MEDIA_LOOKUP_CHUNK))
      .eq("bucket", "private");
    if (error) {
      console.error("findPrivateMediaReferences: lookup failed (caller must refuse to proceed):", error.message);
      return null;
    }
    for (const row of data ?? []) {
      found.push({ id: row.id, filename: row.original_filename, label: labelById.get(row.id) ?? "block" });
    }
  }
  return found;
}

export async function buildPrivateMediaWarning(
  supabase: SupabaseClient<Database>,
  coverMediaId: string | null | undefined,
  body: unknown
): Promise<PrivateMediaCheck> {
  const items = await findPrivateMediaReferences(supabase, collectMediaReferences(coverMediaId, body));
  if (items === null) return { ok: false };
  return { ok: true, warning: items.length === 0 ? null : { items, token: privateMediaAckToken(items) } };
}
