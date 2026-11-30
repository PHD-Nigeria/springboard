-- RC2 Storage policy hardening for the media buckets (M8): owner-approved Option A, C3 and D-1.
-- Applied AFTER 20261126030000_media_trigger_path_contract.sql (M7R), and only once the approved application build is live
-- (application-first order). Closes finding F-01: contributor-and-above could UPDATE (and so move or overwrite) objects in
-- both media buckets, and contributor-and-above could INSERT into media-public.
--
-- Exactly five policies on storage.objects are replaced; nothing else is changed (no bucket setting, object, grant, other
-- policy, table or function). The edition-pdfs policies and objects are NOT touched.
--   media_public_write    INSERT  media-public   admin only; NOT restricted by path (D-1: legacy media must stay promotable)
--   media_public_update   UPDATE  media-public   admin only (USING and WITH CHECK)
--   media_public_delete   DELETE  media-public   admin only
--   media_private_write   INSERT  media-private  contributor+ AND name matches the path contract (C3, every role):
--                                                uploads/<lowercase-uuid>.(jpg|png|webp)
--   media_private_update  UPDATE  media-private  admin only (USING and WITH CHECK)
-- Unchanged, deliberately: media_public_read, media_private_read, media_private_delete (editor/admin).
-- Why UPDATE is admin-only on BOTH buckets: permissive policies are OR-combined and Storage move needs SELECT+UPDATE, so
-- any non-admin UPDATE right on media-private would let a non-admin move a private object into the public bucket.
-- Why the extension cannot be tied to the MIME type here: the policy sees the object name, not the validated file type; the
-- application and the M7R trigger enforce the MIME-to-extension mapping.
--
-- Rerun safety: drop policy if exists + create policy inside one explicit transaction. Guards abort, changing nothing, if the
-- eight media policies are not present, another write-capable policy could bypass the new rules, or the four edition_pdfs_*
-- policies differ from their repository definitions; a post-condition aborts unless edition-pdfs is byte-identical afterwards.
-- Lock timeout: none is set. Whether to add `set local lock_timeout` is an open execution-channel decision (D-5); a commented
-- line is left below for that decision, not applied.
-- Rollback: supabase/rollbacks/20261126040000_media_storage_policy_hardening.rollback.sql (restores the original texts of
-- 20260812011200_storage_buckets.sql). Reverse order if rolled back: this rollback, then the M7R rollback, application last.
-- Verification (read-only): supabase/verification/20261126040000_m8_verification.sql.

begin;

-- set local lock_timeout = '5s';  -- NOT ACTIVE: decide under D-5 after a Preview rehearsal.

do $$
declare
  missing text;
  other text;
begin
  if not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
                  where n.nspname = 'storage' and c.relname = 'objects' and c.relrowsecurity) then
    raise exception 'row level security is not enabled on storage.objects; refusing to continue.';
  end if;

  select string_agg(expected.name, ', ') into missing
    from (values ('media_public_read'), ('media_public_write'), ('media_public_update'), ('media_public_delete'),
                 ('media_private_read'), ('media_private_write'), ('media_private_update'), ('media_private_delete')) as expected(name)
   where not exists (select 1 from pg_policies p where p.schemaname = 'storage' and p.tablename = 'objects' and p.policyname = expected.name);
  if missing is not null then
    raise exception 'expected media Storage policies are missing (%); review the Storage policy state before applying.', missing;
  end if;

  -- Permissive policies of the same command are OR-combined: any other write-capable policy that is not scoped to some
  -- bucket, or that mentions a media bucket, would bypass the admin-only rules.
  select string_agg(p.policyname, ', ') into other
    from pg_policies p
   where p.schemaname = 'storage' and p.tablename = 'objects'
     and p.cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')
     and p.policyname not in ('media_public_write', 'media_public_update', 'media_public_delete',
                              'media_private_write', 'media_private_update', 'media_private_delete',
                              'edition_pdfs_write', 'edition_pdfs_update', 'edition_pdfs_delete')
     and (coalesce(p.qual, '') || ' ' || coalesce(p.with_check, '') like '%media-public%'
          or coalesce(p.qual, '') || ' ' || coalesce(p.with_check, '') like '%media-private%'
          or coalesce(p.qual, '') || ' ' || coalesce(p.with_check, '') not like '%bucket_id%');
  if other is not null then
    raise exception 'unexpected additional write-capable policy on storage.objects (%); review before applying, it would bypass the new media rules.', other;
  end if;
end $$;

-- edition-pdfs must be preserved EXACTLY. Guard (fail closed): the bucket's four policies must exist, nothing else may be named
-- edition_pdfs_*, and each must match the definition in the repository (20261124010000_edition_pdfs.sql for write/update/delete,
-- 20261126000000_edition_pdfs_read_policy_public_only.sql for read; permissive, no TO clause so roles = {public}; markers, because
-- pg_policies deparses expression text and the exact deparsed string is not stored in the repository). It then records a snapshot of
-- the live policies, the bucket row and the object ids in a transaction-local setting; the post-condition at the end of this
-- transaction aborts (rolling everything back) unless the snapshot is byte-identical. M8 never touches these policies, the bucket or objects.
do $$
declare
  missing text;
  bad text;
begin
  select string_agg(expected.name, ', ') into missing
    from (values ('edition_pdfs_read'), ('edition_pdfs_write'), ('edition_pdfs_update'), ('edition_pdfs_delete')) as expected(name)
   where not exists (select 1 from pg_policies p where p.schemaname = 'storage' and p.tablename = 'objects' and p.policyname = expected.name);
  if missing is not null then
    raise exception 'expected edition-pdfs Storage policies are missing (%); apply the edition PDF migrations first.', missing;
  end if;
  if (select count(*) from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname like 'edition\_pdfs\_%') <> 4 then
    raise exception 'unexpected additional edition_pdfs_* policy on storage.objects; review before applying.';
  end if;
  with p as (
    select policyname, cmd, permissive, roles::text as r, coalesce(qual, '') as q, coalesce(with_check, '') as w
      from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname like 'edition\_pdfs\_%'
  )
  select string_agg(policyname, ', ') into bad from p where not (
        permissive = 'PERMISSIVE' and r = '{public}' and q || w not like '%media-%'
        and case policyname
              when 'edition_pdfs_read'   then cmd = 'SELECT' and q like '%edition-pdfs%' and q like '%is_editor_or_admin%' and q like '%publications%'
                                                 and q like '%pdf_path%' and q like '%published%' and q like '%publish_at%'
              when 'edition_pdfs_write'  then cmd = 'INSERT' and w like '%edition-pdfs%' and w like '%is_editor_or_admin%'
              when 'edition_pdfs_update' then cmd = 'UPDATE' and q like '%edition-pdfs%' and w like '%edition-pdfs%'
                                                 and q like '%is_editor_or_admin%' and w like '%is_editor_or_admin%'
              when 'edition_pdfs_delete' then cmd = 'DELETE' and q like '%edition-pdfs%' and q like '%is\_admin%' and q not like '%is_editor_or_admin%'
              else false end
  );
  if bad is not null then
    raise exception 'edition-pdfs policy definition differs from the repository definition (%); capture the live definitions and review before applying.', bad;
  end if;
  perform set_config('rc2.m8_edition_snapshot',
    coalesce((select string_agg(policyname || '|' || cmd || '|' || permissive || '|' || roles::text || '|' || coalesce(qual, '') || '|' || coalesce(with_check, ''), E'\n' order by policyname)
                         from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname like 'edition\_pdfs\_%'), '')
      || E'\n#bucket ' || coalesce((select to_jsonb(b)::text from storage.buckets b where b.id = 'edition-pdfs'), 'none')
      || E'\n#objects ' || (select count(*)::text || '/' || coalesce(md5(string_agg(o.id::text, ',' order by o.id)), '-') from storage.objects o where o.bucket_id = 'edition-pdfs'),
    true);
end $$;

drop policy if exists media_public_write on storage.objects;
create policy media_public_write
  on storage.objects for insert
  with check (bucket_id = 'media-public' and public.is_admin());

drop policy if exists media_public_update on storage.objects;
create policy media_public_update
  on storage.objects for update
  using (bucket_id = 'media-public' and public.is_admin())
  with check (bucket_id = 'media-public' and public.is_admin());

drop policy if exists media_public_delete on storage.objects;
create policy media_public_delete
  on storage.objects for delete
  using (bucket_id = 'media-public' and public.is_admin());

drop policy if exists media_private_write on storage.objects;
create policy media_private_write
  on storage.objects for insert
  with check (
    bucket_id = 'media-private'
    and public.is_contributor_or_above()
    and name ~ '^uploads/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$'
  );

drop policy if exists media_private_update on storage.objects;
create policy media_private_update
  on storage.objects for update
  using (bucket_id = 'media-private' and public.is_admin())
  with check (bucket_id = 'media-private' and public.is_admin());

-- Post-condition: edition-pdfs policies, bucket row and object ids are exactly as they were when this transaction began.
do $$
declare
  now_snapshot text;
begin
  now_snapshot :=
    coalesce((select string_agg(policyname || '|' || cmd || '|' || permissive || '|' || roles::text || '|' || coalesce(qual, '') || '|' || coalesce(with_check, ''), E'\n' order by policyname)
                         from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname like 'edition\_pdfs\_%'), '')
      || E'\n#bucket ' || coalesce((select to_jsonb(b)::text from storage.buckets b where b.id = 'edition-pdfs'), 'none')
      || E'\n#objects ' || (select count(*)::text || '/' || coalesce(md5(string_agg(o.id::text, ',' order by o.id)), '-') from storage.objects o where o.bucket_id = 'edition-pdfs');
  if now_snapshot is distinct from current_setting('rc2.m8_edition_snapshot', true) then
    raise exception 'M8 post-condition failed: edition-pdfs policies, bucket or objects changed during this transaction; nothing is committed.';
  end if;
end $$;

commit;
