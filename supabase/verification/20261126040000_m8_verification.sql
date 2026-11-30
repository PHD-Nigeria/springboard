-- READ-ONLY verification for M8 (20261126040000_media_storage_policy_hardening.sql). Not executed by the repository tooling.
-- One SELECT, no writes. Proves catalogue state (policy commands and expression text); it does NOT prove behaviour (the SQL
-- editor bypasses RLS). Behavioural proof is supabase/tests/gallery_media_security.test.sql and Preview rehearsal.
-- Expression text is checked by markers, not by exact deparsed text, which can vary by PostgreSQL version; the edition-pdfs
-- fingerprint must be captured BEFORE and AFTER the migration and the two outputs compared (they must be identical).
-- Every row in part 1 (columns: check_name, observed, pass) must show pass = true. Retain the output (record time, operator, environment).
-- PART 1: expected state of the eight media policies and the extra-policy guard
with pol as (
  select policyname, cmd, coalesce(qual, '') as q, coalesce(with_check, '') as w
    from pg_policies where schemaname = 'storage' and tablename = 'objects'
)
select 'media_public_write: INSERT, admin only, no path test' as check_name,
       (select cmd from pol where policyname = 'media_public_write') as observed_cmd,
       coalesce((select cmd = 'INSERT' and w like '%media-public%' and w like '%is_admin%'
                        and w not like '%is_contributor_or_above%' and w not like '%is_editor_or_admin%' and w not like '%uploads%' from pol where policyname = 'media_public_write'), false) as pass
union all
select 'media_public_update: UPDATE, admin only (USING and WITH CHECK)',
       (select cmd from pol where policyname = 'media_public_update'),
       coalesce((select cmd = 'UPDATE' and q like '%media-public%' and q like '%is_admin%' and w like '%media-public%' and w like '%is_admin%'
                        and q not like '%is_contributor_or_above%' and w not like '%is_contributor_or_above%' and q not like '%is_editor_or_admin%' and w not like '%is_editor_or_admin%' from pol where policyname = 'media_public_update'), false)
union all
select 'media_public_delete: DELETE, admin only',
       (select cmd from pol where policyname = 'media_public_delete'),
       coalesce((select cmd = 'DELETE' and q like '%media-public%' and q like '%is_admin%' and q not like '%is_editor_or_admin%' from pol where policyname = 'media_public_delete'), false)
union all
select 'media_private_write: INSERT, contributor+ AND path contract',
       (select cmd from pol where policyname = 'media_private_write'),
       coalesce((select cmd = 'INSERT' and w like '%media-private%' and w like '%is_contributor_or_above%' and w like '%uploads/%' and w like '%jpg|png|webp%' from pol where policyname = 'media_private_write'), false)
union all
select 'media_private_update: UPDATE, admin only (USING and WITH CHECK)',
       (select cmd from pol where policyname = 'media_private_update'),
       coalesce((select cmd = 'UPDATE' and q like '%media-private%' and q like '%is_admin%' and w like '%media-private%' and w like '%is_admin%'
                        and q not like '%is_contributor_or_above%' and w not like '%is_contributor_or_above%' from pol where policyname = 'media_private_update'), false)
union all
select 'media_public_read unchanged (SELECT on media-public)',
       (select cmd from pol where policyname = 'media_public_read'),
       coalesce((select cmd = 'SELECT' and q like '%media-public%' and q not like '%is_%' from pol where policyname = 'media_public_read'), false)
union all
select 'media_private_read unchanged (SELECT, contributor+)',
       (select cmd from pol where policyname = 'media_private_read'),
       coalesce((select cmd = 'SELECT' and q like '%media-private%' and q like '%is_contributor_or_above%' from pol where policyname = 'media_private_read'), false)
union all
select 'media_private_delete unchanged (DELETE, editor or admin)',
       (select cmd from pol where policyname = 'media_private_delete'),
       coalesce((select cmd = 'DELETE' and q like '%media-private%' and q like '%is_editor_or_admin%' from pol where policyname = 'media_private_delete'), false)
union all
select 'no other policy mentions a media bucket (extra-policy guard)',
       coalesce((select string_agg(policyname, ', ') from pol
                  where policyname not like 'media\_p%' and (q like '%media-public%' or w like '%media-public%' or q like '%media-private%' or w like '%media-private%')), 'none'),
       not exists (select 1 from pol where policyname not like 'media\_p%' and (q like '%media-public%' or w like '%media-public%' or q like '%media-private%' or w like '%media-private%'))
union all
select 'no unscoped write-capable policy outside the known set',
       coalesce((select string_agg(p.policyname, ', ') from pg_policies p
                  where p.schemaname = 'storage' and p.tablename = 'objects' and p.cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')
                    and p.policyname not like 'media\_p%' and p.policyname not like 'edition\_pdfs\_%'
                    and coalesce(p.qual, '') || ' ' || coalesce(p.with_check, '') not like '%bucket_id%'), 'none'),
       not exists (select 1 from pg_policies p
                    where p.schemaname = 'storage' and p.tablename = 'objects' and p.cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')
                      and p.policyname not like 'media\_p%' and p.policyname not like 'edition\_pdfs\_%'
                      and coalesce(p.qual, '') || ' ' || coalesce(p.with_check, '') not like '%bucket_id%');

-- PART 2: edition-pdfs preserved. (a) Each row must show pass = true: the four policies exist, nothing else is named edition_pdfs_*, and each
-- matches the definition in the repository (20261124010000_edition_pdfs.sql write/update/delete; 20261126000000_edition_pdfs_read_policy_public_only.sql read),
-- checked by markers because the exact deparsed text is not stored in the repository. (b) The two fingerprints below are for BEFORE/AFTER comparison:
-- capture them before M8 and after it; they must be identical. No expected value is asserted here because none can be derived from the repository.
with p as (
  select policyname, cmd, permissive, roles::text as r, coalesce(qual, '') as q, coalesce(with_check, '') as w
    from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname like 'edition\_pdfs\_%'
)
select 'edition_pdfs: exactly the four expected policies exist' as check_name,
       coalesce((select string_agg(policyname, ', ' order by policyname) from p), 'none') as observed,
       (select count(*) from p) = 4
         and (select count(*) from p where policyname in ('edition_pdfs_read', 'edition_pdfs_write', 'edition_pdfs_update', 'edition_pdfs_delete')) = 4 as pass
union all
select 'edition_pdfs: every policy matches its repository definition (permissive, {public}, command, bucket, role helper, no media bucket)',
       coalesce((select string_agg(policyname, ', ' order by policyname) from p where not (
              permissive = 'PERMISSIVE' and r = '{public}' and q || w not like '%media-%'
              and case policyname
                    when 'edition_pdfs_read'   then cmd = 'SELECT' and q like '%edition-pdfs%' and q like '%is_editor_or_admin%' and q like '%publications%'
                                                       and q like '%pdf_path%' and q like '%published%' and q like '%publish_at%'
                    when 'edition_pdfs_write'  then cmd = 'INSERT' and w like '%edition-pdfs%' and w like '%is_editor_or_admin%'
                    when 'edition_pdfs_update' then cmd = 'UPDATE' and q like '%edition-pdfs%' and w like '%edition-pdfs%'
                                                       and q like '%is_editor_or_admin%' and w like '%is_editor_or_admin%'
                    when 'edition_pdfs_delete' then cmd = 'DELETE' and q like '%edition-pdfs%' and q like '%is\_admin%' and q not like '%is_editor_or_admin%'
                    else false end)), 'none (all match)'),
       not exists (select 1 from p where not (
              permissive = 'PERMISSIVE' and r = '{public}' and q || w not like '%media-%'
              and case policyname
                    when 'edition_pdfs_read'   then cmd = 'SELECT' and q like '%edition-pdfs%' and q like '%is_editor_or_admin%' and q like '%publications%'
                                                       and q like '%pdf_path%' and q like '%published%' and q like '%publish_at%'
                    when 'edition_pdfs_write'  then cmd = 'INSERT' and w like '%edition-pdfs%' and w like '%is_editor_or_admin%'
                    when 'edition_pdfs_update' then cmd = 'UPDATE' and q like '%edition-pdfs%' and w like '%edition-pdfs%'
                                                       and q like '%is_editor_or_admin%' and w like '%is_editor_or_admin%'
                    when 'edition_pdfs_delete' then cmd = 'DELETE' and q like '%edition-pdfs%' and q like '%is\_admin%' and q not like '%is_editor_or_admin%'
                    else false end));

-- PART 2b: before/after fingerprints (identical before and after M8). Per policy, then one aggregate over policies + bucket row + object ids.
select policyname, cmd, permissive, roles::text as roles, md5(coalesce(qual, '') || '|' || coalesce(with_check, '')) as definition_md5
  from pg_policies
 where schemaname = 'storage' and tablename = 'objects' and policyname like 'edition\_pdfs\_%'
 order by policyname;

select md5(
         coalesce((select string_agg(policyname || '|' || cmd || '|' || permissive || '|' || roles::text || '|' || coalesce(qual, '') || '|' || coalesce(with_check, ''), E'\n' order by policyname)
                     from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname like 'edition\_pdfs\_%'), '')
         || E'\n#bucket ' || coalesce((select to_jsonb(b)::text from storage.buckets b where b.id = 'edition-pdfs'), 'none')
         || E'\n#objects ' || (select count(*)::text || '/' || coalesce(md5(string_agg(o.id::text, ',' order by o.id)), '-') from storage.objects o where o.bucket_id = 'edition-pdfs')
       ) as edition_pdfs_aggregate_md5;

-- PART 3: bucket configuration must be unchanged by M8 (capture before and after; outputs must be identical).
select id, public, file_size_limit, allowed_mime_types
  from storage.buckets
 where id in ('media-public', 'media-private', 'edition-pdfs')
 order by id;
