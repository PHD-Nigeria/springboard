# RC2: media path contract, Option A permissions, M7R and M8 (implementation traceability)

Status: **implemented locally, nothing executed.** No SQL, migration, test against a database, deployment, Storage change or remote access has been performed. Nothing in this document authorises any of them. Preview Phase B and Production remain NO-GO until the applicable gates pass.

## 1. Approved decisions and where they are implemented

| Decision | Implementation |
|---|---|
| Option A: contributors and editors upload only to `media-private`; only admins insert public media (C4: an intentional admin upload to public counts as publication approval) | `bucketForUpload` and the role gate in `src/lib/admin/media-actions.ts` / `media-constants.ts`; M7R INSERT rule; M8 `media_public_write` (admin only) |
| Only admins promote private media; only admins replace public media; contributors replace only their own private media; editors replace private media | `canReplaceMedia(role, userId, uploadedBy, bucket)` and `replaceRefusalMessage` (checked before any upload); M7R UPDATE rules; M8 UPDATE policies (admin only, both buckets) |
| C3: `uploads/<canonical-lowercase-uuid>.(jpg\|png\|webp)`, extension from the validated MIME type (`image/jpeg`→`.jpg`, `image/png`→`.png`, `image/webp`→`.webp`), no `bin` fallback | `MIME_TO_EXTENSION`, `MEDIA_PATH_PATTERN`, `pathMatchesMimeType` (create, complete, replace); M7R trigger; M8 `media_private_write` |
| D-18 (Option A): the contract binds every non-trusted caller on INSERT or `storage_path`/`mime_type` change, admins on public rows included; trusted contexts exempt; legacy promotion works because it changes only `bucket` | M7R function body (`path_contract`) |
| D-1: `media_public_write` admin-only and not restricted by path | M8 |
| `media_public_delete` admin-only; `media_private_delete` unchanged (editor/admin) | M8 |
| M7 frozen; M7R separate (trigger only); M8 separate (five policies); independent rollback and verification; neither touches `edition-pdfs` | files below |
| D-19: warn and require acknowledgement when publishing, scheduling or saving already-live content that references private media; never block | `src/lib/admin/private-media-warning.ts`; checks in `saveContentAction` and `setContentStatusAction`; UI in `ContentForm.tsx` and `ContentRowActions.tsx` |
| D-20: the media usage checker is NOT extended in RC2 | `getMediaUsageAction` unchanged; asserted by `scripts/test-media-upload-contract.mjs` |
| D-14 / D-9: new files LF, existing files keep their line endings | CRLF files edited in place with CRLF preserved; new files LF |

## 2. Files

New: `supabase/migrations/20261126030000_media_trigger_path_contract.sql` (M7R), `supabase/migrations/20261126040000_media_storage_policy_hardening.sql` (M8), their two rollbacks in `supabase/rollbacks/`, read-only verification scripts `supabase/verification/20261126030000_m7r_verification.sql` and `20261126040000_m8_verification.sql`, `src/lib/admin/private-media-warning.ts`, `scripts/test-media-upload-contract.mjs`, `scripts/test-private-media-warning.mjs`, and this document.

Modified: `src/lib/admin/media-constants.ts`, `src/lib/admin/media-actions.ts`, `src/lib/admin/content-actions.ts`, `src/lib/admin/media-upload-client.ts` (comment), `src/components/admin/MediaLibrary.tsx`, `MediaBatchImport.tsx` and `MediaPicker.tsx` (comments; library notices and the admin-only replace control), `ContentForm.tsx`, `ContentRowActions.tsx`, the batch-import page text, `scripts/test-media-bucket.mjs`, `scripts/test-media-replace.mjs`, `supabase/tests/gallery_media_security.test.sql`, `supabase/tests/gallery_media_replacement.test.sql`, `package.json` (two test scripts), and the release documents.

## 3. Hash guards (M7R)

M7R replaces only `public.media_enforce_contributor_scope()`. It aborts unless the live function's `prosrc`, after normalising CR and CRLF to LF, hashes (md5) to either the frozen M7 body (`84c57f13f7dbfa59fca465906644eadb`) or M7R's own body (`cf66436728281cca08fe7f4af63c1e92`), and asserts the new hash after replacement (the transaction rolls back if it differs). The rollback restores M7's exact body from the M7 file and asserts the M7 hash. `pg_get_functiondef` is deliberately not used: its output includes the header and is not the stored source. The hashes were computed locally from the file texts; they have not been compared with any live database (open evidence: live line endings of `prosrc`).

## 4. Deployment order (DEC-03, application first) and the F-01 window

Migrations 1 to 7, approved application build live, M7R then verify, M8 then verify. F-01 (contributor-and-above could UPDATE objects in both media buckets and INSERT into `media-public`) stays open from application promotion until M8 verification passes. The owner-approved bound is **four hours** from promotion of the approved SHA to a passing M8 verification (D-2); on expiry the release is declared incomplete, F-01 stays open, and the pre-agreed stop procedure is followed with no new execution channel and no automatic rollback. **The stop-procedure text is still an open decision (D-15) and the Production verification method is open (D-16); neither is written into this repository as approved.** If a rollback is separately authorised, the order is M8 rollback, M7R rollback, application last, and the application is never rolled back while M7R or M8 is applied.

Why application-first is safe in the other direction: the new build issues private paths for contributors and editors, which the old policies still allow; an old build run after M7R/M8 would try to write images to `media-public`, which non-admins can no longer do, so uploads fail closed instead of leaking.

## 5. Known limitations and residual risks (recorded, not hidden)

* **RR-10 (D-20, accepted for RC2):** the in-app usage check covers content covers, author avatars, publication covers and body-block `mediaId`/`mediaIds` only. It does not cover video `thumbnailMediaId`, `staff.photo_media_id`, the five `site_settings` media columns, or `content_revisions` snapshots, so it can under-report before a delete. A separate read-only public-media inventory (approved as a future activity, D-17) is mandatory before any media demotion, movement or deletion; none is performed or authorised here. RC2 moves and deletes nothing.
* **D-1 residual:** an administrator can create a public Storage object with any name directly in Storage. No `media` row exists, no trigger fires, and the cleanup cron lists only flat `uploads/` paths. Administrator-only; covered by the RR-03 controls (service-key custody, restricted dashboard access).
* **RR-01:** no formal PDF versioning or guaranteed retention (see `edition-pdf-storage-security.md`).
* The D-19 warning is an editorial aid, not a security control: it cannot cover a scheduled story becoming visible at `publish_at`, nor staff photos, site settings or author avatars, which do not pass through the content publish path. If the private-media lookup itself fails (media or cover query error), nothing is saved or published and the editor sees a retry message; an acknowledgement is never accepted when it could not be verified. When the lookup succeeds, publication is never blocked. A media row the caller cannot see under RLS is not reported.
* Extension/MIME agreement is enforced on the row (application and trigger) but not by the Storage policy, which sees only the object name; the MIME type itself is client-declared (the application never inspects bytes).
* Folder placeholders created from the Storage dashboard do not match the private path contract and are rejected for non-admin callers; admins can still create public objects of any name (D-1).
* Behaviour of real signed-upload tokens (authorisation moment, lifetime, reuse, role change), nested-path acceptance in Storage, in-flight uploads across the deploy, and MIME handling in Storage are untested.

### 5a. Checkpoint 2 behaviour notes

* **Duplicate detection** is bucket-aware: `completeMediaUploadAction` checks `(bucket, storage_path)`, matching the unique index `media_bucket_storage_path_idx`. The same path in the other bucket is not a duplicate. Existing `ALREADY_SAVED` and `VERIFY_FAILED` handling is unchanged.
* **Failed-upload cleanup is reported honestly.** Contributors have no Storage delete policy (and must not get one). Under RLS, `remove()` then returns an empty list with no error. The application treats an object as removed only if it is in the returned list. If not, the user is told the uploaded copy could not be removed automatically, was not added to the Media Library, and that scheduled cleanup removes unsaved uploads. The same applies to a failed replacement (`replaceMediaAction`). No Storage policy was changed.
* **Orphan handling is the existing cron only** (`/api/cron/cleanup-orphaned-media`, daily 06:30, 24-hour grace, both buckets, service role). An unsaved object is therefore removed roughly 24 to 48 hours after upload. No automatic deletion, migration or cleanup of existing objects is added by RC2.

### 5b. In-flight uploads across the deployment (exact conditions)

An upload has three steps: `createMediaUploadUrlAction` (server issues a signed upload URL for a path), the browser uploads to that URL, then `completeMediaUploadAction` (server verifies the object and inserts the `media` row).

* **Old token, new application (application deployed while an upload is mid-flight).** The old build issued the URL and a public-bucket path for an image from any role (and a filename-derived extension). The new build's completion step decides the bucket from the role and validates the contract. A contributor or editor whose upload started on the old build: the object may sit in `media-public` (or have an old-shaped path) while the new completion looks for it in `private`, so the completion returns `OBJECT_NOT_FOUND` or a path-contract refusal and no row is created. An administrator is unaffected except where the old path shape fails the contract. Result: an unreferenced object stays in whichever bucket it was written to; the user sees an error and retries.
* **Old token after M8.** Whether a still-valid signed upload token written for `media-public` is accepted for a non-admin after the M8 policies exist is **unverified** (token authorisation moment and lifetime were not tested, and the signed-URL lifetime of about two hours is a code comment, not a verified value). If the token is honoured, the object appears in `media-public` with no row; the cleanup cron's 24-hour rule then covers flat `uploads/` paths only. If it is refused, the upload simply fails.
* **Orphan handling.** Objects without a `media` row are removed by the existing cron only if they are flat `uploads/` paths older than 24 hours. Anything else (for example a non-contract name an administrator created directly, D-1) is not touched. RC2 deletes nothing else, and nothing here is automatic.
* **Recommendation (no permission change, no code change needed):** (1) announce a short editorial pause on uploads (at least the signed-URL lifetime, so two hours is a safe minimum) around the application promotion; (2) afterwards, run the already-planned read-only inventory of both media buckets for objects without a `media` row, and review them before any action (D-17/D-20); (3) do not loosen the M8 policies to accommodate in-flight uploads. Contributors and editors who hit an upload error during the window should simply retry.

## 6. Open owner decisions that affect this implementation

* **D-3** (administrator default bucket and confirmation): not decided. Behaviour is unchanged for administrators: the upload screens still send a `public` preference, which the server honours only for administrators; when no preference is sent the server uses private. The batch-import page text was corrected to describe this behaviour.
* **D-21** (warn on contributor draft saves), **D-22** (acknowledgement tied to a content version, repeated on later edits), **D-23** (audit-log record of the acknowledgement): not decided and not implemented. Today the acknowledgement is tied only to the exact set of private media referenced at that moment, and is not logged.
* **D-5, D-7/D-11, D-8, D-10, D-12, D-13, D-15, D-16:** unchanged.

## 7. Checks

Offline (no database, no network): `npm run test:media-bucket`, `test:media-replace`, `test:media-upload-contract`, `test:private-media-warning`. Database tests (`npm run test:gallery-media-policy`) need a disposable local database with all migrations applied through M8 and were not run. Read-only verification scripts must be run in the same environment the migrations were applied to, by the executor and checked by a second person; they prove catalogue state, not behaviour (the SQL editor bypasses RLS and the trigger).
