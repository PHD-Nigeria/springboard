-- RC2: an edition PDF object may be attached to at most one edition.
--
-- Why: edition_pdfs_read (20261126000000) makes an object publicly readable when ANY publication that points at it is
-- publicly visible. The app only ever attaches a freshly generated random path (createEditionPdfUploadUrlAction), but
-- completeEditionPdfUploadAction accepts a client-supplied path, so an editor could point a draft and a published
-- edition at the same object. This partial unique index makes that impossible at the database level.
--
-- Behaviour: NULL paths (editions without a PDF) are unaffected and may repeat. Comparison is exact text equality, the
-- same equality the Storage policy uses. Detaching sets the path to NULL, which frees it. Re-saving the same path on the
-- same edition is not a conflict.
--
-- Rerun safety: `create unique index if not exists`. The guard below aborts, changing nothing, if two editions already
-- share a path, so the duplicates can be resolved by an editor/admin deliberately (nothing is deleted or re-pointed here).
-- Pre-check (read-only):
--   select pdf_path, array_agg(id) from public.publications where pdf_path is not null group by 1 having count(*) > 1;
--
-- Rollback: supabase/rollbacks/20261126010000_publications_pdf_path_unique.rollback.sql (drops the index only).

do $$
declare dup_groups int;
begin
  select count(*) into dup_groups from (
    select pdf_path from public.publications where pdf_path is not null group by pdf_path having count(*) > 1
  ) s;
  if dup_groups > 0 then
    raise exception '% pdf_path value(s) are attached to more than one edition; detach or correct them before adding the unique index (see the pre-check query in this file).', dup_groups;
  end if;
end $$;

create unique index if not exists publications_pdf_path_unique
  on public.publications (pdf_path)
  where pdf_path is not null;
