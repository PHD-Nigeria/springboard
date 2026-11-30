"use client";

import { useState, useTransition, useRef } from "react";
import Image from "next/image";
import { searchMediaAction, promoteMediaAction } from "@/lib/admin/media-actions";
import { uploadMediaDirect, isRetryableMediaUploadError, type MediaUploadStage } from "@/lib/admin/media-upload-client";
import type { AdminMediaRow } from "@/lib/admin/queries";
import { AdminButton, AdminInput } from "@/components/admin/ui";

const STAGE_LABEL: Record<MediaUploadStage, string> = {
  preparing: "Preparing…",
  uploading: "Uploading…",
  saving: "Saving…",
};

interface MediaPickerProps {
  /** Currently selected media, if any — shown as a preview even before the panel opens. */
  selected: { id: string; url: string | null; alt_text: string | null } | null;
  onSelect: (media: AdminMediaRow) => void;
  onClear?: () => void;
}

/**
 * One reusable picker for every "choose an image" spot in the admin (cover
 * image, image blocks, gallery blocks, contributor portraits) — search the
 * existing media table or upload a new file, both against the same
 * media/Storage architecture the public site reads from. Never lists or
 * selects private-bucket media as if it were public: AdminMediaRow.url is
 * already null for those (see lib/admin/queries.ts), and this component
 * just reflects that rather than re-deriving bucket logic itself.
 */
export function MediaPicker({ selected, onSelect, onClear }: MediaPickerProps) {
  const [open, setOpen] = useState(false);
  const [results, setResults] = useState<AdminMediaRow[]>([]);
  const [query, setQuery] = useState("");
  const [uploadError, setUploadError] = useState<string | null>(null);
  const [uploadStage, setUploadStage] = useState<MediaUploadStage | null>(null);
  const [promoteError, setPromoteError] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();
  const fileInputRef = useRef<HTMLInputElement>(null);
  const altTextRef = useRef<HTMLInputElement>(null);

  function promoteSelected() {
    if (!selected) return;
    setPromoteError(null);
    startTransition(async () => {
      const result = await promoteMediaAction(selected.id);
      if (result.error) {
        setPromoteError(result.error);
        return;
      }
      if (result.media) onSelect(result.media);
    });
  }

  function openPanel() {
    setOpen(true);
    startTransition(async () => {
      const rows = await searchMediaAction();
      setResults(rows);
    });
  }

  function runSearch(next: string) {
    setQuery(next);
    startTransition(async () => {
      const rows = await searchMediaAction(next || undefined);
      setResults(rows);
    });
  }

  // Deliberately not a <form> — MediaPicker is always embedded inside
  // another form (ContentForm's cover field, BlockEditor's image/gallery
  // blocks, AuthorForm's portrait, PublicationManager's cover), and nested
  // <form> elements are invalid HTML: the browser silently collapses the
  // inner one, so a submit button here would actually submit the OUTER
  // form instead of running this upload (confirmed empirically — the
  // portrait/cover upload path was silently submitting AuthorForm itself).
  // A plain button + manually-built FormData avoids the nesting entirely.
  function handleUpload() {
    const file = fileInputRef.current?.files?.[0];
    if (!file) {
      setUploadError("Choose a file to upload.");
      return;
    }
    setUploadError(null);
    const altText = altTextRef.current?.value ?? "";
    startTransition(async () => {
      const result = await uploadMediaDirect(file, {
        altText,
        // Only an administrator's preference: the server uses the private bucket for contributors and editors (D-3 open).
        bucket: "public",
        onStageChange: setUploadStage,
      });
      setUploadStage(null);
      if (result.error) {
        setUploadError(result.error);
        return;
      }
      if (result.media) {
        onSelect(result.media);
        setOpen(false);
        if (fileInputRef.current) fileInputRef.current.value = "";
        if (altTextRef.current) altTextRef.current.value = "";
      }
    });
  }

  return (
    <div>
      <div className="flex items-center gap-3">
        <div className="relative h-20 w-20 shrink-0 overflow-hidden border border-border bg-background">
          {selected?.url ? (
            <Image src={selected.url} alt={selected.alt_text ?? ""} fill sizes="80px" className="object-cover" />
          ) : (
            <div className="flex h-full w-full items-center justify-center font-body text-[10px] text-foreground-muted">
              {selected ? "private" : "none"}
            </div>
          )}
        </div>
        <div className="flex flex-col gap-2">
          <AdminButton type="button" variant="secondary" onClick={openPanel}>
            {selected ? "Change image" : "Choose image"}
          </AdminButton>
          {selected && onClear && (
            <AdminButton type="button" variant="ghost" onClick={onClear}>
              Remove
            </AdminButton>
          )}
        </div>
      </div>

      {selected && !selected.url && (
        <div className="mt-2 flex items-center gap-3 border border-border bg-background px-3 py-2">
          <p className="font-body text-xs text-foreground-muted">
            This image is private and won&apos;t appear on the public site until it&apos;s promoted.
          </p>
          <AdminButton type="button" variant="secondary" disabled={pending} onClick={promoteSelected}>
            {pending ? "Promoting…" : "Promote to Public"}
          </AdminButton>
        </div>
      )}
      {promoteError && <p className="mt-2 font-body text-sm text-danger">{promoteError}</p>}

      {open && (
        <div className="mt-4 border border-border bg-background p-4">
          <div className="mb-4 flex items-center justify-between gap-4">
            <AdminInput
              aria-label="Search the media library"
              type="search"
              placeholder="Search by filename, alt text or caption"
              value={query}
              onChange={(event) => runSearch(event.target.value)}
              className="max-w-xs"
            />
            <AdminButton type="button" variant="ghost" onClick={() => setOpen(false)}>
              Close
            </AdminButton>
          </div>

          <ul className="mb-4 grid grid-cols-3 gap-2 sm:grid-cols-4 md:grid-cols-6">
            {results.map((item) => {
              const name = item.original_filename ?? item.storage_path.split("/").pop() ?? "image";
              return (
                <li key={item.id}>
                  <button
                    type="button"
                    onClick={() => {
                      onSelect(item);
                      setOpen(false);
                    }}
                    aria-label={`Choose ${name} (${item.bucket})${item.alt_text ? `. ${item.alt_text}` : ""}`}
                    className="block w-full border border-border bg-surface text-left hover:border-primary-500"
                  >
                    <span className="relative block aspect-square overflow-hidden bg-surface-raised">
                      {item.url ? (
                        <Image src={item.url} alt="" fill sizes="120px" className="object-cover" />
                      ) : (
                        <span className="flex h-full w-full items-center justify-center font-body text-[11px] text-foreground-muted">Private</span>
                      )}
                    </span>
                    <span className="block truncate px-1.5 py-1 font-body text-[11px] text-foreground" title={name}>
                      {name}
                    </span>
                    <span className="block px-1.5 pb-1 font-body text-[10px] font-semibold text-foreground-muted uppercase">{item.bucket}</span>
                  </button>
                </li>
              );
            })}
            {results.length === 0 && !pending && (
              <li className="col-span-full font-body text-sm text-foreground-muted">No images found. Try another search or upload one below.</li>
            )}
          </ul>

          <div className="border-t border-border pt-4">
            <p className="mb-2 font-body text-xs font-medium tracking-wide text-foreground-muted uppercase">
              Upload new (joins the public Gallery)
            </p>
            <div className="flex flex-wrap items-center gap-3">
              <input
                ref={fileInputRef}
                type="file"
                accept="image/jpeg,image/png,image/webp"
                className="font-body text-sm text-foreground-muted"
              />
              <AdminInput ref={altTextRef} placeholder="Alt text" className="max-w-[220px]" />
              <AdminButton type="button" disabled={pending} onClick={handleUpload}>
                {uploadStage ? STAGE_LABEL[uploadStage] : uploadError && isRetryableMediaUploadError(uploadError) ? "Try again" : "Upload"}
              </AdminButton>
            </div>
            {uploadError && (
              <p role="alert" className="mt-2 font-body text-sm text-danger">
                {uploadError}
              </p>
            )}
          </div>
        </div>
      )}
    </div>
  );
}
