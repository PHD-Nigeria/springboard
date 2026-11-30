-- Rollback for 20261126040000_media_storage_policy_hardening.sql (M8). Restores the ORIGINAL texts of the five policies from
-- 20260812011200_storage_buckets.sql. RE-OPENS finding F-01 (contributor+ can UPDATE objects in both media buckets and INSERT
-- into media-public). Apply only under a separate written rollback authorisation, FIRST in the approved reverse order
-- (M8 rollback, then the M7R rollback, application last). edition-pdfs policies and all objects are untouched.
-- Rerun safe: drop policy if exists + create policy in one transaction.

begin;

-- Snapshot of edition-pdfs (policies, bucket row, object ids); compared again before commit. This rollback never touches them.
select set_config('rc2.m8_rb_edition_snapshot',
  coalesce((select string_agg(policyname || '|' || cmd || '|' || permissive || '|' || roles::text || '|' || coalesce(qual, '') || '|' || coalesce(with_check, ''), E'\n' order by policyname)
                         from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname like 'edition\_pdfs\_%'), '')
      || E'\n#bucket ' || coalesce((select to_jsonb(b)::text from storage.buckets b where b.id = 'edition-pdfs'), 'none')
      || E'\n#objects ' || (select count(*)::text || '/' || coalesce(md5(string_agg(o.id::text, ',' order by o.id)), '-') from storage.objects o where o.bucket_id = 'edition-pdfs'),
  true);

drop policy if exists media_public_write on storage.objects;
create policy media_public_write
  on storage.objects for insert
  with check (bucket_id = 'media-public' and public.is_contributor_or_above());

drop policy if exists media_public_update on storage.objects;
create policy media_public_update
  on storage.objects for update
  using (bucket_id = 'media-public' and public.is_contributor_or_above())
  with check (bucket_id = 'media-public' and public.is_contributor_or_above());

drop policy if exists media_public_delete on storage.objects;
create policy media_public_delete
  on storage.objects for delete
  using (bucket_id = 'media-public' and public.is_editor_or_admin());

drop policy if exists media_private_write on storage.objects;
create policy media_private_write
  on storage.objects for insert
  with check (bucket_id = 'media-private' and public.is_contributor_or_above());

drop policy if exists media_private_update on storage.objects;
create policy media_private_update
  on storage.objects for update
  using (bucket_id = 'media-private' and public.is_contributor_or_above())
  with check (bucket_id = 'media-private' and public.is_contributor_or_above());

do $$
begin
  if (select coalesce((select string_agg(policyname || '|' || cmd || '|' || permissive || '|' || roles::text || '|' || coalesce(qual, '') || '|' || coalesce(with_check, ''), E'\n' order by policyname)
                         from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname like 'edition\_pdfs\_%'), '')
      || E'\n#bucket ' || coalesce((select to_jsonb(b)::text from storage.buckets b where b.id = 'edition-pdfs'), 'none')
      || E'\n#objects ' || (select count(*)::text || '/' || coalesce(md5(string_agg(o.id::text, ',' order by o.id)), '-') from storage.objects o where o.bucket_id = 'edition-pdfs')) is distinct from current_setting('rc2.m8_rb_edition_snapshot', true) then
    raise exception 'M8 rollback post-condition failed: edition-pdfs policies, bucket or objects changed; nothing is committed.';
  end if;
end $$;

commit;
