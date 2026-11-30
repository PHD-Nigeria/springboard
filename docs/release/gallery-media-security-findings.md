# Gallery / media security findings (RC2) — investigation only

Status: investigation. The remediation proposal is in `gallery-media-remediation.md` (local only, not applied to Preview). This document describes the findings as originally reproduced against the unfixed code. Evidence comes from the repository (policies, triggers, grants, app actions) and from a reproduction on a **local disposable PostgreSQL 16** with Supabase-like stubs (`docs/release/evidence/gallery_media_findings.sql`, transactional, rolled back). Scratch results are **not Preview evidence**. The only live Preview facts used are those from the earlier user-run read-only verification (anon reads 42 media rows: 3 private, 33 public Gallery-hidden, 6 Gallery-visible). Role simulation is `set local role` plus JWT claims, not a real Supabase login.

## Summary

| ID | Finding | Severity | Live-confirmed |
|---|---|---|---|
| G1 | Anonymous and non-staff users can read private-bucket media rows whose `content_id` is null | High (release-gating) | Yes (3 rows, earlier Preview run) |
| G2 | Contributors can edit any media row's description, caption, alt text and other non-guarded columns | Medium | No (repo + scratch) |
| G3 | `auth.uid() IS NULL` is trusted by both media triggers | Low (by design; reachable only outside RLS) | No |
| G4 | Contributor INSERT bypasses the Gallery curation trigger (it fires on UPDATE only) | Low | No |
| G5 | Broad table privileges for `anon`/`authenticated`, including ones RLS does not govern | Low–Medium (defence in depth) | Partly (earlier Preview run, `media` only) |
| G6 | "Gallery-hidden" public files are still public in Storage | Informational | Yes (39 public objects visible to anon) |

## G1 — private media rows readable by anon (High)
**Evidence.** `20260812011100_rls_policies.sql`: `media_select` is `content_id is null OR exists (…visible content…)`. A row with no owning content passes for everyone, regardless of `bucket`. Scratch: anon, viewer, contributor, editor and admin each read 3 of 3 private rows (42 of 42 rows overall). Anon receives every column, including `storage_path`, `original_filename`, `caption`, `alt_text`, `mime_type`. Live: the same 3 private rows were observed readable by anon.
**Impact.** Unauthenticated disclosure of metadata (file names, paths, captions) of files deliberately kept private. The file bytes are protected separately: `media_private_read` is contributor+, and no edition-PDF or `media-private` object was listed to anon on Preview. Signed or HTTP retrieval by anon has not been tested (T-S1 not run) and is NOT VERIFIED.
**Remediation (not applied).** The M4a draft (replace only `media_select`): editors/admins see all; others see a row only if `bucket = 'public'` or they are contributor+, and (`content_id is null` or the linked content is visible to them). Needed before applying: capture the live `media_select` text (verification pack P02), confirm no other permissive SELECT policy, view, definer function or Realtime path exposes the rows (P09), rehearse and rollback on a disposable database, then Preview only. The three private records must not be touched. G1 is outside what any change in this task authorises.

## G2 — contributor edit scope on media (Medium)
**Evidence.** `20260814010000_media_admin_only_delete_and_promote.sql`: `media_update` allows any contributor+ with no ownership or column limit; only `bucket` (admin) is guarded. `20261124020000`: the curation trigger guards only `gallery_visible`, `gallery_group`, `taken_on`. Scratch, as contributor on a row they did not upload: description/caption/alt_text updated (1 row); `display_order`, `mime_type`, `uploaded_by` and `storage_path` updated (1 row each, not blocked). The same contributor was blocked from changing `gallery_visible` and from promoting private to public.
**Impact.** A contributor can change text shown publicly on Gallery photographs (description, caption, alt text) without editorial review, can re-point `storage_path` and break or swap what a published photograph shows, and can falsify `uploaded_by`. The migration comment states that contributors may edit description/caption/alt text, so text editing is intended; the missing ownership limit and the unguarded structural columns are the gap. No confidentiality breach.
**Remediation (not applied).** Option A: extend the trigger so non-editors cannot change `storage_path`, `uploaded_by`, `content_id`, `mime_type`, `file_size_bytes`, `width`, `height`. Option B: restrict contributor updates to rows they uploaded (`uploaded_by = auth.uid()`) and let editors/admins edit all. Decide the intended contributor scope first; the app's `updateMediaAction` sends only `alt_text` and `caption`, so Option A does not affect current behaviour.

## G3 — `auth.uid() IS NULL` handling (Low)
**Evidence.** Both `prevent_media_bucket_change` and `prevent_gallery_curation_by_contributor` skip the check when `auth.uid()` is null (same pattern as `prevent_role_self_escalation`). Scratch: anon updating `gallery_visible` updated 0 rows (stopped by RLS); an `authenticated` token with no `sub` updated 0 rows (role resolves to viewer); the table owner with no JWT was allowed.
**Impact.** The exemption is reachable only by the owner, `service_role` or the SQL editor, which are trusted. Risk is conditional: if a future policy let a caller with a null `auth.uid()` update `media`, the triggers would silently stop protecting it. The service-role client is used only by two cron routes in the app (none touches curation columns).
**Remediation.** Keep as is; add a regression test that anon and sub-less tokens cannot update `media`. Optionally key the exemption on the database role (`service_role`/owner) instead of a null uid.

## G4 — insert bypasses curation (Low)
**Evidence.** The trigger is `before update` only. Scratch: a contributor inserted a public-bucket row with `gallery_visible = true`, `gallery_group` and `taken_on` set. The column default is also true, and the migration records the owner decision that new uploads appear in the Gallery automatically.
**Impact.** Editor-only curation of group and date is not enforced at creation, and a contributor's upload is public in the Gallery immediately. This matches the documented decision, but not the "editors curate" wording of the trigger.
**Remediation.** Decide whether contributor uploads should be auto-visible. If not, extend the trigger to `before insert or update` and force curation fields to defaults for non-editors.

## G5 — table privileges (Low–Medium)
**Evidence.** Repo `20260812011150_grants.sql` grants select/insert/update/delete on all public tables to `anon` and `authenticated`, relying on RLS alone; no `revoke` anywhere. The earlier Preview run also showed TRUNCATE, TRIGGER and REFERENCES on `media` for these roles (not from this repo; likely hosted defaults). Scratch matches the repo grants (anon: select, insert, update, delete).
**Impact.** RLS does not govern TRUNCATE, TRIGGER or REFERENCES. They are not reachable through the PostgREST API, so this is defence in depth, but any future exposure of raw SQL to these roles would be severe. Anon INSERT is stopped only by RLS (verified: anon and viewer inserts rejected).
**Remediation.** Separate reviewed change: revoke TRUNCATE/TRIGGER/REFERENCES from `anon` and `authenticated` on public tables, and write privileges from `anon` where unused. First capture live grants and default privileges (P08).

## G6 — Gallery-hidden is not private (Informational)
`gallery_visible = false` only removes a photograph from the Gallery query. The public bucket is public: `media_public_read` allows anyone to read and list objects, and the 33 hidden rows' files are reachable if the URL is known. This is recorded as an accepted decision in earlier phases; staff should not treat "hidden" as "confidential".

## M4a authorisation
M4a is implemented as migration 7, `supabase/migrations/20261126020000_media_security_hardening.sql` (rollback: `supabase/rollbacks/20261126020000_media_security_hardening.rollback.sql`). It has **not been applied to Preview or Production** and still requires explicit owner approval after the Preview preflight and hosted verification. It addresses G1–G4; G5 (table-privilege hardening) is deferred and excluded from this release; G6 is informational. Nothing in this task changed that status.

## Not tested
Media rows linked to draft or unpublished content (the scratch data has no such rows); Realtime, views or RPCs exposing `media`; real Storage HTTP retrieval of private objects; real Supabase auth behaviour for `auth.uid()` in the triggers.
