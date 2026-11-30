# Migration order, rerun rules and rollback sequence

Status: documentation only. Nothing here has been applied to Preview or Production. The release remains NO-GO.
No already-applied migration file was edited. Real Supabase behaviour is NOT VERIFIED; results below come from a scratch local Postgres, never from Preview.

## 1. Execution order

| # | File | Adds | Rollback script |
|---|------|------|-----------------|
| 1 | `20261124000000_team_members.sql` | `team_members` table, RLS, seed, `TEAM` audit type | none (see section 5) |
| 2 | `20261124010000_edition_pdfs.sql` | five `publications` columns, private `edition-pdfs` bucket, **four** Storage policies | `20261124010000_edition_pdfs.rollback.sql` |
| 3 | `20261124020000_gallery_media_metadata.sql` | four `media` columns, `gallery_visible`, trigger functions | none (see section 5) |
| 4 | `20261124030000_ideas_email_and_gallery_nav.sql` | `site_settings.ideas_email`, `site_settings_public_ideas()`, `/gallery` nav row | none (see section 5) |
| 5 | `20261126000000_edition_pdfs_read_policy_public_only.sql` | replaces `edition_pdfs_read` | `...public_only.rollback.sql` |
| 6 | `20261126010000_publications_pdf_path_unique.sql` | unique index `publications_pdf_path_unique` | `...pdf_path_unique.rollback.sql` |
| 7 | `20261126020000_media_security_hardening.sql` (M7, frozen) | `media_select`, `media_is_trusted_context()`, contributor scope trigger, replaced trigger functions | `...media_security_hardening.rollback.sql` |
| 8 | `20261126030000_media_trigger_path_contract.sql` (M7R) | replaces only `media_enforce_contributor_scope()` | `20261126030000_media_trigger_path_contract.rollback.sql` (restores M7's exact body) |
| 9 | `20261126040000_media_storage_policy_hardening.sql` (M8) | replaces five media Storage policies | `20261126040000_media_storage_policy_hardening.rollback.sql` (restores the original `20260812011200` texts) |

The four Storage policies created by migration 2 on `storage.objects` are `edition_pdfs_read`, `edition_pdfs_write`, `edition_pdfs_update` and `edition_pdfs_delete`. The read policy is later replaced by migration 5 under the same name.

## 2. Rerun rules

* Running migrations 1 to 7 in order again was a no-op (verified on scratch before M7R and M8 existed). Migrations 8 and 9 are written to be rerun-safe (guarded `create or replace`, `drop policy if exists` + `create policy`, one transaction each) but a second application of the same migration has NOT been verified. M7R and M8 have been rolled back and reapplied once each on a local disposable database (A1, 2026-11-30, evidence in `docs/release/evidence/a1-20261130/`); nothing has been executed against Preview or Production.
* **Migration 2 must not be rerun on its own after migration 5.** It recreates the original `edition_pdfs_read` policy, which lets contributors sign URLs for unpublished edition PDFs. If it is rerun, rerun migration 5 immediately afterwards (and 6 is unaffected).
* **Migration 3 must not be rerun on its own after migration 7.** It restores the earlier bodies of `prevent_media_bucket_change` and `prevent_gallery_curation_by_contributor`, undoing the hardened versions. If it is rerun, rerun migration 7 immediately afterwards.
* Migration 7 requires migration 3 (it guards on the gallery columns).
* **Migration 7 must not be rerun on its own after migration 8.** It recreates M7's `media_enforce_contributor_scope()` body; rerun migration 8 immediately afterwards. M8's guard refuses to run if the live function is neither M7's nor M7R's exact text.
* Migration 8 (M7R) aborts unless the live function text (CR/CRLF normalised, compared on `prosrc`) is exactly M7's or its own, and asserts its own text hash after the replacement.
* Migration 9 (M8) aborts unless all eight media Storage policies exist and no other write-capable policy could bypass the new rules. It does not touch `edition-pdfs` policies or objects.
* **Order and rollback direction:** application first, then M7R, then M8. Roll back in reverse: M8 rollback, M7R rollback, application last. Never roll the application back while M7R or M8 is applied.
* Migration 4 must not be rerun by hand after an admin has cleared the ideas email (section 6): it would re-seed the address.

## 3. Rollback order

Reverse order only. Take a database backup first.

1. Migration 7: run its rollback script. This must come before rolling back migration 3 because the scope trigger refers to the gallery columns.
2. Migration 6, then migration 5: their scripts are only needed if you are keeping migration 2 in place. If migration 2 is being rolled back too, step 4 removes the policy and the column (and with it the unique index), so they are optional.
3. Migration 4 and migration 3 manually (section 5).
4. Migration 2 using the procedure in section 4.
5. Migration 1 manually (section 5).

## 4. Migration 2 rollback procedure (PDF columns, four policies, bucket)

Dependencies: Postgres will not drop a column that a policy depends on. The Storage policies must therefore be dropped before the five columns, in the same transaction.

1. Back up the PDF metadata if any edition holds it:
   `select id, pdf_path, pdf_filename, pdf_size_bytes, period_label, period_start from public.publications where pdf_path is not null or pdf_filename is not null or pdf_size_bytes is not null or period_label is not null or period_start is not null;`
2. Run `supabase/rollbacks/20261124010000_edition_pdfs.rollback.sql`. In one transaction it:
   * stops with an error if any edition holds PDF or period values, unless `set local rc2.confirm_pdf_columns_drop = 'yes';` is added after `begin;` (this is deliberate data loss);
   * drops the four policies `edition_pdfs_read`, `edition_pdfs_write`, `edition_pdfs_update`, `edition_pdfs_delete` on `storage.objects`;
   * drops the five columns `pdf_path`, `pdf_filename`, `pdf_size_bytes`, `period_label`, `period_start` (taking the unique index with `pdf_path`).
3. Empty and delete the `edition-pdfs` bucket through the Storage dashboard or Storage API. SQL deletes of `storage.objects` or `storage.buckets` rows leave the file bytes behind, so do not use them. The script does not touch the bucket or any file.
4. Verify: zero `edition_pdfs_%` policies on `storage.objects`; zero of the five columns on `publications`; zero objects and no bucket named `edition-pdfs`.

The script is idempotent. A comment-only rollback (as the migration header previously implied) fails because the policies still depend on the columns.

## 5. Manual rollbacks for migrations 1, 3 and 4 (no script)

* Migration 1: delete the `TEAM` audit rows if wanted, then `drop table public.team_members;`.
* Migration 3 (after migration 7 is rolled back): drop the trigger and its function, then the four `media` columns. Uploaded media rows and files are not changed.
* Migration 4: `drop function public.site_settings_public_ideas();`, drop `site_settings.ideas_email`, delete the `/gallery` nav row. This leaves a gap in nav display order, which is cosmetic.
* Code rollback is reverting the merge, only while migrations 8 and 9 are not applied. Uploaded PDFs are never deleted by the app.

## 6. Ideas email: seed behaviour (migration 4)

Finding: an administrator clearing the address (saving an empty field, stored as NULL) is an intended way to disable the header button. Evidence: `saveIdeasEmailAction` stores `raw || null` and documents that an empty value clears the address and disables the button; `buildIdeasMailto` returns null for an empty or invalid address; the button renders disabled without a link.

Consequence: migration 4 seeds `springboard@phdnigeria.com` where `ideas_email is null`. It cannot tell "never set" from "deliberately cleared", so a manual rerun would re-enable the button. Demonstrated on scratch: cleared to NULL, rerun re-seeded; a different admin-set address was preserved.

Not changed. Option for a decision (not applied): seed only at the moment the column is first added.

## 7. Local disposable validation of M7R and M8 (steps 1 to 4 executed 2026-11-30 as A1; steps 5 and 6 NOT executed)

Local disposable database only. Steps 3 and 4 (rollback in order, then reapply in forward order, with both verification scripts after each step) were run by the release owner on 2026-11-30 and every observed state matched the expectation below; the final verification output is byte-identical to the baseline. The step 5 rerun check was deliberately left out, and no Preview or Production run has happened.

1. **Apply.** `supabase start` applies every migration in timestamp order, so M7R and M8 are applied together with the rest. No tracked migration before RC2 uses an explicit `begin;`/`commit;`, so how the CLI handles the explicit transaction in M7, M7R and M8 is unverified; if the CLI refuses them, record the exact error and stop (do not edit the files to work around it).
2. **Tests and verification.** `npm run test:gallery-media-policy` (requires M7, M7R and M8 applied), then the two read-only verification scripts. Every row in M7R part 1, M8 part 1 and M8 part 2(a) must show `pass = true`. Capture M8 part 2b and part 3 as the "after" baseline.
3. **Rollback, in order, with `psql -v ON_ERROR_STOP=1 -f <file>` (never `-1`/`--single-transaction`: the files carry their own `begin;`/`commit;`).** Use `psql`, not `supabase migration up/down`: the history table still lists M7R and M8 as applied, so the CLI would skip them, and `supabase/rollbacks/` is outside the migrations folder.
   1. M8 rollback. Expected: M8 verification part 1 now FAILS on exactly the five rewritten policy rows (public write, public update, public delete, private write, private update); the three unchanged-policy rows and the two extra-policy rows still pass; part 2 and the aggregate md5 are unchanged. The behavioural test is expected to FAIL on its Storage cases.
   2. M7R rollback. Expected: M7R verification row 1 fails with observed hash `84c57f13f7dbfa59fca465906644eadb` (the frozen M7 body); the three "M7 unchanged" rows and the trigger rows still pass.
4. **Reapply, in forward order, with the same psql flags.** M7R (its guard accepts the M7 hash), then M8 (its guards need the eight media policies, which the rollback restored, and the four edition policies). Then re-run the tests and both verifications: all must pass again, and the part 2b / aggregate fingerprints must equal the step 2 baseline.
5. **Rerun check.** Apply M7R and M8 a second time the same way: each must succeed without changing the verification output.
6. `supabase stop --no-backup`.

The step 3 and step 4 order is enforced only by this procedure: neither SQL file checks the state of the other migration.
