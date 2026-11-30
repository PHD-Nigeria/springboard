-- RC2 Preview PRE-CHECK (read-only). One SELECT statement, so the Supabase SQL editor (which shows only the last result)
-- returns every row. It changes nothing: no DDL, no DML, no function calls with side effects.
-- Run ONLY against the project the release owner has named as PREVIEW, by a person who has access, after the owner
-- authorises it. Row 1 identifies the database; confirm it is Preview before relying on any other row.
-- Output is informational evidence, not a pass/fail gate. Paste the result into the release evidence, with no secrets.
-- Not yet executed anywhere (no PostgreSQL was available to the author); if it errors, send the error text and the script will be fixed.
-- Expected hashes come from the repository (M7 helpers, M7 and M7R trigger bodies); a mismatch means "capture and review".
select check_name, observed, note
from (
  select 1 as ord, 'database / role / server' as check_name,
         current_database() || ' / ' || current_user || ' / PG ' || current_setting('server_version') as observed,
         'Confirm this is the PREVIEW project before reading any other row' as note
  union all
  select 2, 'migration versions recorded (>= 20261124)',
         coalesce((select string_agg(version, ', ' order by version) from supabase_migrations.schema_migrations where version >= '20261124000000'), 'none recorded'),
         'Informational: migrations applied by hand in the SQL editor may not be recorded, rely on the object checks below'
  union all
  select 3, 'M1 team_members table', case when to_regclass('public.team_members') is not null then 'present' else 'absent' end, ''
  union all
  select 4, 'M2 publications.pdf_path column',
         case when exists (select 1 from information_schema.columns where table_schema='public' and table_name='publications' and column_name='pdf_path') then 'present' else 'absent' end, ''
  union all
  select 5, 'M3 media.gallery_visible column',
         case when exists (select 1 from information_schema.columns where table_schema='public' and table_name='media' and column_name='gallery_visible') then 'present' else 'absent' end, ''
  union all
  select 6, 'M4 site_settings.ideas_email column',
         case when exists (select 1 from information_schema.columns where table_schema='public' and table_name='site_settings' and column_name='ideas_email') then 'present' else 'absent' end, ''
  union all
  select 7, 'M5 edition_pdfs_read policy text',
         coalesce((select case when position('is_contributor_or_above' in coalesce(qual, '')) > 0 then 'OLD text (references is_contributor_or_above)' else 'no contributor helper (consistent with M5)' end
                   from pg_policies where schemaname='storage' and tablename='objects' and policyname='edition_pdfs_read'), 'policy not present'),
         'Informational, full text is in supabase/migrations/20261126000000'
  union all
  select 8, 'M6 publications_pdf_path_unique index', case when to_regclass('public.publications_pdf_path_unique') is not null then 'present' else 'absent' end, ''
  union all
  select 9, 'duplicate pdf_path groups (M6 pre-check)',
         case when exists (select 1 from information_schema.columns where table_schema='public' and table_name='publications' and column_name='pdf_path')
              then (xpath('/row/c/text()', query_to_xml('select count(*) as c from (select 1 from public.publications where pdf_path is not null group by pdf_path having count(*) > 1) d', false, true, '')))[1]::text
              else 'M2 not applied (pdf_path column absent)' end,
         'Must be 0 before M6, if not 0, run the detailed query in the M6 file header (it lists ids)'
  union all
  select 10, 'trigger function media_enforce_contributor_scope (normalised md5 of prosrc)',
         coalesce((select md5(replace(replace(p.prosrc, E'\r\n', E'\n'), E'\r', E'\n')) || ' => ' ||
                    case md5(replace(replace(p.prosrc, E'\r\n', E'\n'), E'\r', E'\n'))
                      when '84c57f13f7dbfa59fca465906644eadb' then 'M7 body'
                      when 'cf66436728281cca08fe7f4af63c1e92' then 'M7R body'
                      else 'UNKNOWN: capture and review before applying M7R' end
                   from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                   where n.nspname='public' and p.proname='media_enforce_contributor_scope' limit 1), 'function not present'),
         'Expected: M7 body before M7R, M7R body after'
  union all
  select 11, 'helper media_is_trusted_context',
         coalesce((select md5(replace(replace(p.prosrc, E'\r\n', E'\n'), E'\r', E'\n')) || case when md5(replace(replace(p.prosrc, E'\r\n', E'\n'), E'\r', E'\n')) = 'a32979396bab25e2f00c7839106021db' then ' => matches M7' else ' => DIFFERS from M7' end
                   from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname='public' and p.proname='media_is_trusted_context' limit 1), 'function not present'), ''
  union all
  select 12, 'helper prevent_media_bucket_change',
         coalesce((select md5(replace(replace(p.prosrc, E'\r\n', E'\n'), E'\r', E'\n')) || case when md5(replace(replace(p.prosrc, E'\r\n', E'\n'), E'\r', E'\n')) = '5bdb153ba121a738360697721127b4e0' then ' => matches M7' else ' => DIFFERS from M7' end
                   from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname='public' and p.proname='prevent_media_bucket_change' limit 1), 'function not present'), ''
  union all
  select 13, 'helper prevent_gallery_curation_by_contributor',
         coalesce((select md5(replace(replace(p.prosrc, E'\r\n', E'\n'), E'\r', E'\n')) || case when md5(replace(replace(p.prosrc, E'\r\n', E'\n'), E'\r', E'\n')) = '4f8779282eecb4971367c71d8680f7c1' then ' => matches M7' else ' => DIFFERS from M7' end
                   from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname='public' and p.proname='prevent_gallery_curation_by_contributor' limit 1), 'function not present'), ''
  union all
  select 14, 'storage.objects policies (name : short fingerprint of qual and check)',
         coalesce((select string_agg(policyname || ':' || left(md5(coalesce(qual, '') || '|' || coalesce(with_check, '')), 8), ', ' order by policyname)
                   from pg_policies where schemaname='storage' and tablename='objects'), 'none'),
         'Compare with the M8 verification script after M8, before M8 these are the original texts'
  union all
  select 15, 'public.media policies',
         coalesce((select string_agg(policyname || '(' || cmd || ')', ', ' order by policyname) from pg_policies where schemaname='public' and tablename='media'), 'none'), ''
  union all
  select 16, 'bucket configuration (id : public : size limit)',
         coalesce((select string_agg(id || ':public=' || public::text || ':limit=' || coalesce(file_size_limit::text, 'none'), ', ' order by id)
                   from storage.buckets where id in ('media-public', 'media-private', 'edition-pdfs')), 'none'),
         'edition-pdfs must be public=false'
  union all
  select 17, 'media rows by bucket (counts only)',
         coalesce((select string_agg(bucket || '=' || n::text, ', ' order by bucket) from (select bucket, count(*) n from public.media group by bucket) c), 'none'), ''
  union all
  select 18, 'storage objects by bucket (counts only)',
         coalesce((select string_agg(bucket_id || '=' || n::text, ', ' order by bucket_id) from (select bucket_id, count(*) n from storage.objects where bucket_id in ('media-public', 'media-private', 'edition-pdfs') group by bucket_id) c), 'none'), ''
  union all
  select 19, 'media-bucket objects with no media row (counts only, D-17 read-only look)',
         coalesce((select count(*)::text from storage.objects o where o.bucket_id in ('media-public', 'media-private')
                   and not exists (select 1 from public.media m where m.storage_path = o.name and 'media-' || m.bucket = o.bucket_id)), 'n/a'),
         'Informational only, no action is taken from this number'
) t
order by ord;
