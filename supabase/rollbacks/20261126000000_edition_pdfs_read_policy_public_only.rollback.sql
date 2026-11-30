-- Rollback for 20261126000000_edition_pdfs_read_policy_public_only.sql  (NOT a migration: never run by the CLI).
-- WARNING: this restores the previous policy from 20261124010000_edition_pdfs.sql, which lets every contributor obtain
-- signed links to the PDFs of unpublished (draft, archived, future-scheduled) editions. Use it only if the new policy
-- breaks a legitimate flow, and re-apply the fix as soon as that is understood. Rerunnable.
-- Before running: capture the live policy text (RC2 verification pack block P06) so the rollback can be compared.

drop policy if exists edition_pdfs_read on storage.objects;
create policy edition_pdfs_read
  on storage.objects for select
  using (
    bucket_id = 'edition-pdfs'
    and (
      public.is_editor_or_admin()
      or exists (select 1 from public.publications p where p.pdf_path = storage.objects.name)
    )
  );
