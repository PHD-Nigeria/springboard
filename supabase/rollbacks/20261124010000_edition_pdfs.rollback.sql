-- Rollback for 20261124010000_edition_pdfs.sql (already applied; that file is not edited). Written because the rollback
-- comment inside that migration fails: DROP COLUMN pdf_path is refused while a Storage policy still depends on it
-- ("policy edition_pdfs_read on table storage.objects depends on column pdf_path").
-- Full procedure and ordering: docs/release/migration-rollback-and-rerun.md.
--
-- THIS SCRIPT DOES NOT TOUCH THE BUCKET OR ITS FILES. The bucket 'edition-pdfs' and its objects must be emptied and the
-- bucket deleted through the Supabase Storage API or dashboard AFTER this script (deleting storage.objects/storage.buckets
-- rows from SQL leaves the file bytes behind and is blocked by Supabase).
--
-- DATA LOSS: dropping the columns discards pdf_path, pdf_filename, pdf_size_bytes, period_label and period_start for every
-- edition. The script refuses to run while any edition holds a value unless you confirm, by adding this line directly after
-- BEGIN in the same session:   set local rc2.confirm_pdf_columns_drop = 'yes';
-- Back up first:  select id, slug, pdf_path, pdf_filename, pdf_size_bytes, period_label, period_start
--                   from public.publications where pdf_path is not null or period_label is not null or period_start is not null;
--
-- This also removes the hardened read policy from 20261126000000 and the unique index from 20261126010000 (both live on
-- the same policy name/column), so the rollbacks of those two migrations are not needed first.
-- Run supabase/rollbacks/20261126020000_media_security_hardening.rollback.sql independently (media, not PDFs).
begin;

do $$
declare n int := 0;
begin
  -- skipped when the columns are already gone, so the script can be re-run
  if (select count(*) from information_schema.columns
       where table_schema = 'public' and table_name = 'publications'
         and column_name in ('pdf_path', 'pdf_filename', 'pdf_size_bytes', 'period_label', 'period_start')) = 5 then
    execute 'select count(*) from public.publications
              where pdf_path is not null or pdf_filename is not null or pdf_size_bytes is not null
                 or period_label is not null or period_start is not null' into n;
  end if;
  if n > 0 and coalesce(current_setting('rc2.confirm_pdf_columns_drop', true), '') <> 'yes' then
    raise exception '% edition(s) hold PDF/period values that this rollback would discard. Back them up, then add: set local rc2.confirm_pdf_columns_drop = ''yes''; after BEGIN.', n;
  end if;
end $$;

-- 1. the FOUR Storage policies created by migration 20261124010000 (the first one is replaced by 20261126000000 under the
--    same name, so this drops whichever version is live)
drop policy if exists edition_pdfs_read   on storage.objects;
drop policy if exists edition_pdfs_write  on storage.objects;
drop policy if exists edition_pdfs_update on storage.objects;
drop policy if exists edition_pdfs_delete on storage.objects;

-- 2. the FIVE columns (the partial unique index publications_pdf_path_unique and the publications_pdf_path_format
--    constraint are dropped with pdf_path)
alter table public.publications
  drop column if exists pdf_path,
  drop column if exists pdf_filename,
  drop column if exists pdf_size_bytes,
  drop column if exists period_label,
  drop column if exists period_start;

commit;

-- 3. then, outside SQL: empty the 'edition-pdfs' bucket and delete it (Storage dashboard or API).
-- 4. verify (read-only):
--    select count(*) from pg_policies where schemaname = 'storage' and policyname like 'edition_pdfs_%';   -- 0
--    select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'publications'
--       and column_name in ('pdf_path','pdf_filename','pdf_size_bytes','period_label','period_start');      -- 0
--    select count(*) from storage.objects where bucket_id = 'edition-pdfs';                                -- 0 once emptied
--    select count(*) from storage.buckets where id = 'edition-pdfs';                                       -- 0 once deleted
