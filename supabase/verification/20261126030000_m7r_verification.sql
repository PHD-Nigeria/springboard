-- READ-ONLY verification for M7R (20261126030000_media_trigger_path_contract.sql). Not executed by the repository tooling.
-- One SELECT, no writes, no temporary objects. Run it in the SQL editor of the SAME environment the migration was applied to,
-- after recording the project identity. It proves catalogue state only (function text, trigger presence); it does NOT prove
-- behaviour: the editor runs as the owner and bypasses RLS and this trigger. Behavioural proof is
-- supabase/tests/gallery_media_security.test.sql and gallery_media_replacement.test.sql (local disposable database or Preview).
-- Every row must show pass = true. Retain the full output as evidence (hash it; record time, operator and environment).
with fn as (
  select p.proname, md5(replace(replace(p.prosrc, E'\r\n', E'\n'), E'\r', E'\n')) as norm_md5
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('media_enforce_contributor_scope', 'media_is_trusted_context', 'prevent_media_bucket_change', 'prevent_gallery_curation_by_contributor')
     and p.pronargs = 0
), trg as (
  select t.tgname, t.tgenabled, t.tgtype,
         (select proname from pg_proc where oid = t.tgfoid) as fn_name
    from pg_trigger t
   where t.tgrelid = 'public.media'::regclass and not t.tgisinternal
)
select 'M7R body (normalised md5 of prosrc)' as check_name,
       'cf66436728281cca08fe7f4af63c1e92' as expected,
       coalesce((select norm_md5 from fn where proname = 'media_enforce_contributor_scope'), 'MISSING') as observed,
       coalesce((select norm_md5 from fn where proname = 'media_enforce_contributor_scope'), '') = 'cf66436728281cca08fe7f4af63c1e92' as pass
union all
select 'M7 unchanged: media_is_trusted_context', 'a32979396bab25e2f00c7839106021db',
       coalesce((select norm_md5 from fn where proname = 'media_is_trusted_context'), 'MISSING'),
       coalesce((select norm_md5 from fn where proname = 'media_is_trusted_context'), '') = 'a32979396bab25e2f00c7839106021db'
union all
select 'M7 unchanged: prevent_media_bucket_change', '5bdb153ba121a738360697721127b4e0',
       coalesce((select norm_md5 from fn where proname = 'prevent_media_bucket_change'), 'MISSING'),
       coalesce((select norm_md5 from fn where proname = 'prevent_media_bucket_change'), '') = '5bdb153ba121a738360697721127b4e0'
union all
select 'M7 unchanged: prevent_gallery_curation_by_contributor', '4f8779282eecb4971367c71d8680f7c1',
       coalesce((select norm_md5 from fn where proname = 'prevent_gallery_curation_by_contributor'), 'MISSING'),
       coalesce((select norm_md5 from fn where proname = 'prevent_gallery_curation_by_contributor'), '') = '4f8779282eecb4971367c71d8680f7c1'
union all
select 'trigger media_enforce_contributor_scope present, enabled (O), BEFORE INSERT OR UPDATE FOR EACH ROW', 'O / 23',
       coalesce((select tgenabled::text || ' / ' || tgtype::text from trg where tgname = 'media_enforce_contributor_scope'), 'MISSING'),
       coalesce((select tgenabled = 'O' and tgtype = 23 from trg where tgname = 'media_enforce_contributor_scope'), false)
union all
select 'exactly one trigger calls media_enforce_contributor_scope', '1',
       (select count(*)::text from trg where fn_name = 'media_enforce_contributor_scope'),
       (select count(*) = 1 from trg where fn_name = 'media_enforce_contributor_scope')
union all
select 'live line endings of prosrc (informational; hash is computed after normalisation)', 'n/a',
       (select case when p.prosrc like '%' || E'\r' || '%' then 'contains CR' else 'LF only' end
          from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname = 'public' and p.proname = 'media_enforce_contributor_scope' and p.pronargs = 0),
       true;
