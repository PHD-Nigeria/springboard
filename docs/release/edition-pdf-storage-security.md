# Edition PDF Storage security remediation (RC2)

Status: fix written and verified on a **local disposable PostgreSQL only**. Not applied to Preview or Production. Real Supabase Preview behaviour is **NOT VERIFIED**.

## Finding
`20261124010000_edition_pdfs.sql` allowed Storage SELECT on `edition-pdfs` when `is_editor_or_admin()` OR `exists (select 1 from public.publications p where p.pdf_path = storage.objects.name)`. A subquery inside a policy runs under the caller's RLS on `publications`. `publications_select` includes `is_contributor_or_above()`, so a contributor sees draft, archived, future-scheduled and no-date scheduled editions and therefore matched the Storage policy for their PDFs. `createSignedUrl` is authorised by that SELECT policy, so a contributor could mint signed links to unpublished PDFs. The migration comment claiming otherwise was wrong. Anonymous and viewer users were not affected.

## Fix
`20261126000000_edition_pdfs_read_policy_public_only.sql` (new; the applied migration is untouched) replaces `edition_pdfs_read`:
- editors/admins: `is_editor_or_admin()` (false for anon, viewer, contributor);
- everyone else: only an object whose name exactly equals `pdf_path` of an edition with `status = 'published'`, or `status = 'scheduled'` with non-null `publish_at <= now()` (same rule as `isEditionPubliclyVisible`). The rule is stated in the policy itself and no longer depends on publications RLS.
- Fail-closed guard: the migration aborts if the bucket is public (a public bucket ignores read policies).
- Idempotent (`drop policy if exists` + `create policy` in one transaction).

App code is unchanged: `/archive/pdf/[slug]` still 404s unless the edition is publicly visible and has a PDF, then redirects to a 60-second signed URL using the caller's own client. No service-role use.

## Path uniqueness (second migration)
`20261126010000_publications_pdf_path_unique.sql` adds `create unique index if not exists publications_pdf_path_unique on public.publications (pdf_path) where pdf_path is not null`.
- Why it is safe: the app always attaches a freshly generated random path (`createEditionPdfUploadUrlAction`), "replace" re-points an edition to a new path, and detach sets NULL, so normal use never shares a path. `completeEditionPdfUploadAction` accepts any client-supplied path matching the format, which is the only way to create a duplicate (editor/admin only). NULLs may repeat; comparison is exact text, as in the Storage policy.
- Existing data: the scratch database has no PDF paths, so duplicates there prove nothing. **Preview data is not verified.** Run this read-only first: `select pdf_path, array_agg(id) from public.publications where pdf_path is not null group by 1 having count(*) > 1;`. The migration also guards itself and aborts without changing anything if duplicates exist; nothing is deleted or re-pointed.
- App behaviour is unchanged. One side effect to be aware of: a duplicate attach now fails in the database and the existing generic message is shown ("could not be attached ... check your permissions"). No code was changed for that.
- Rollback: `supabase/rollbacks/20261126010000_publications_pdf_path_unique.rollback.sql` (drops the index; no data touched).
- Tests: `supabase/tests/publications_pdf_path_unique.test.sql` (duplicate insert and update rejected; NULLs, same-row re-save, detach and reuse, case variant and format check allowed or kept).
- This closes the "same object attached to a draft and a published edition" residual risk below once applied.

## Rollback (storage policy)
`supabase/rollbacks/20261126000000_edition_pdfs_read_policy_public_only.rollback.sql` restores the previous policy text. It re-opens the contributor gap; use only as a stop-gap. Capture the live policy (verification pack block P06) before applying.

## Local evidence (scratch PG16 with Supabase-like stubs; NOT Preview)
- Pre-fix: contributor sees 4 unpublished PDFs; test fails for contributors only.
- Post-fix: `npm run test:edition-pdf-policy` passes (5 actors x 10 cases, 4 state transitions, policy shape).
- Rerun: second apply succeeded, one policy, other storage policies' fingerprint unchanged.
- Bucket-public guard raised and left the existing policy intact.
- Rollback text equals the original; re-applying restores the fixed text.
- `test:visibility`, `test:media-bucket`, `test:team`, `test:ideas`, `tsc --noEmit` pass.

## What the tests do and do not prove
Run with `npm run test:edition-pdf-policy` (disposable local database only; the runner refuses hosted, pooler and non-local hosts and needs `EDITION_PDF_TEST_CONFIRM_DISPOSABLE=yes`).
- Exercised: anon, viewer, contributor, editor and admin (role plus JWT claims, with profile roles); published, due-scheduled, future-scheduled, scheduled-without-date, draft and archived editions; an edition with no PDF; a PDF detached from a published edition; an orphan object; a `.pdf.bak` near match and a case variant (exact path matching); an object with a public edition's name in a different bucket; object listing counts; four state transitions; the policy text (no `is_contributor_or_above`, editor/admin clause, bucket scope, public-visibility rule); plus the unique-index test.
- Sensitivity check (deliberately broken policies): contributor access, case-insensitive match, prefix match, archived treated as public, scheduled ignoring `publish_at`, status check removed, editors removed, and bucket scope removed were all detected. One variant, dropping `publish_at is not null`, is not detectable because `NULL <= now()` is already not true, so that clause is redundant by design. The old policy fails the test for contributors only.
- Limits (NOT VERIFIED on Preview): the test queries `storage.objects` under the simulated role; it does not call the Storage service. That `createSignedUrl` is authorised by the caller's SELECT policy on `storage.objects` is an assumption from Supabase's documented behaviour, to be confirmed with a real contributor account on Preview. Scratch `storage` and `auth` schemas are stubs, roles are simulated rather than real logins, PostgreSQL 16 may differ from Supabase's version, the policy-shape checks are text matches, and fixtures are fictional with no real editions or PDFs. Signed-URL expiry and the app route are covered by code review, not by this test.

## Preview verification (only after explicit approval)
1. Run P06 and save the current `edition_pdfs_read` text; confirm the bucket is private.
2. Run the duplicate pre-check above, then apply the migrations in order in the SQL editor of Preview (never Production).
3. Re-run P06: no `is_contributor_or_above`, public-visibility predicate present.
4. With a real contributor test account and a draft edition that has a PDF, confirm `createSignedUrl` fails and `list()` returns nothing for it; confirm anon can open `/archive/pdf/<published slug>` (redirect, 60 s expiry) and gets 404 for a draft; confirm an editor can still upload/verify in the admin.

## Residual risks
- Until the second migration is applied, `pdf_path` is not unique: a file attached to both a draft and a published edition is public through the published one (editor-only action).
- Contributors can still read `pdf_path`/`pdf_filename` metadata of unpublished editions via publications RLS (not signable now).
- `/archive/pdf/[slug]` 404s for editors on unpublished editions (by design).
- Simulated roles via `set role` + JWT claims, not a real Supabase login; PG16 vs Supabase's version.

## Related review (migration 3 / Gallery, observations only)
- Trigger `prevent_gallery_curation_by_contributor` guards only `gallery_visible`, `gallery_group`, `taken_on`; contributors can still edit description/caption/alt text, and it trusts `auth.uid() is null`.
- The separately confirmed `media_select` exposure of private rows to anonymous users is unrelated to this change; M4a remains not authorised.

## Known limitation accepted for RC2 (RR-01): PDF retention and versioning

Formal historical PDF versioning and guaranteed retention are NOT provided in RC2 (the M9 versioning work is deferred by owner decision). What the code does today: edition PDFs are stored at `editions/<uuid>.pdf` in the private `edition-pdfs` bucket; replacing or detaching a PDF re-points or clears `publications.pdf_path` and leaves the old object in Storage (see the comments in `src/lib/admin/edition-pdf-actions.ts`). That is observed behaviour, not a retention guarantee: nothing prevents an administrator or the `edition_pdfs_delete` policy (admin) from deleting an object, and no process records previous versions. Do not claim historical PDF retention is guaranteed until the replacement and deletion behaviour has been evidenced.

The media Storage migrations M7R and M8 (`20261126030000`, `20261126040000`) do not modify, overwrite, clean up or otherwise touch the `edition-pdfs` bucket, its four policies or any PDF object; the M8 verification script fingerprints the `edition_pdfs_*` policies before and after to prove it.
