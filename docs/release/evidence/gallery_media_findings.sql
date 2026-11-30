-- Reproduction of the Gallery/media findings (docs/release/gallery-media-security-findings.md).
-- DISPOSABLE LOCAL DATABASE ONLY (repo migrations applied, media rows seeded). Never run against a hosted project.
-- Everything runs in one transaction and is rolled back. Role simulation = set local role + JWT claims (NOT a real Supabase login).
\set ON_ERROR_STOP on
begin;
-- scratch-stub assumption: hosted Supabase grants anon/authenticated USAGE on schema auth and EXECUTE on auth.uid();
-- the local stub does not, and the media triggers call auth.uid() as the invoker. Rolled back with the transaction.
grant usage on schema auth to anon, authenticated;
grant execute on function auth.uid() to anon, authenticated;
create table public.__g (k text, v text);
grant all on public.__g to public;

create function public.__as(actor text) returns void language plpgsql as $f$
begin
  reset role;
  perform set_config('request.jwt.claims', case actor
     when 'contributor' then '{"sub":"c0000000-0000-0000-0000-000000000003","role":"authenticated"}'
     when 'editor'      then '{"sub":"e0000000-0000-0000-0000-000000000002","role":"authenticated"}'
     when 'viewer'      then '{"sub":"b0000000-0000-0000-0000-000000000004","role":"authenticated"}'
     when 'admin'       then '{"sub":"a0000000-0000-0000-0000-000000000001","role":"authenticated"}'
     else '' end, true);
  perform set_config('request.jwt.claim.sub', case actor when 'contributor' then 'c0000000-0000-0000-0000-000000000003'
     when 'editor' then 'e0000000-0000-0000-0000-000000000002' when 'viewer' then 'b0000000-0000-0000-0000-000000000004'
     when 'admin' then 'a0000000-0000-0000-0000-000000000001' else '' end, true);
  execute case when actor = 'anon' then 'set local role anon' when actor = 'postgres' then 'reset role' else 'set local role authenticated' end;
end $f$;
grant execute on function public.__as(text) to public;

-- F1: who can read private-bucket media ROWS (media_select: content_id is null OR ...)
do $$ declare a text; n int; t int; begin
  foreach a in array array['anon','viewer','contributor','editor','admin'] loop
    perform public.__as(a);
    select count(*) filter (where bucket='private'), count(*) into n, t from public.media;
    insert into public.__g values ('F1 private rows visible / all rows visible', a||': '||n||' / '||t);
  end loop; reset role; end $$;

-- F1b: which columns an anon reader gets for a private row (all of them)
do $$ declare r record; begin
  perform public.__as('anon');
  select storage_path, original_filename, bucket, uploaded_by is not null as has_uploader into r from public.media where bucket='private' limit 1;
  insert into public.__g values ('F1b anon sees for a private row', 'storage_path='||coalesce(r.storage_path,'-')||' bucket='||r.bucket||' uploader_exposed='||r.has_uploader);
  reset role; end $$;

-- F2: contributor edits media they did not upload (no ownership or column restriction in media_update)
do $$ declare n int; begin
  perform public.__as('contributor');
  update public.media set description='rc2-probe', caption='rc2-probe', alt_text='rc2-probe'
   where id = (select id from public.media where uploaded_by is distinct from 'c0000000-0000-0000-0000-000000000003' limit 1);
  get diagnostics n = row_count;
  insert into public.__g values ('F2 contributor updates description/caption/alt_text of another user''s media', n||' row(s) updated');
  update public.media set display_order = display_order + 1, mime_type = mime_type, uploaded_by = uploaded_by
   where id = (select id from public.media where bucket='public' limit 1);
  get diagnostics n = row_count;
  insert into public.__g values ('F2b contributor updates display_order/mime_type/uploaded_by/storage_path columns', n||' row(s) updated');
  update public.media set storage_path = storage_path||'x' where id = (select id from public.media where bucket='public' limit 1);
  get diagnostics n = row_count;
  insert into public.__g values ('F2c contributor re-points storage_path of a public-bucket row', n||' row(s) updated (not blocked)');
  reset role; end $$;

-- F3: curation trigger vs contributor on UPDATE, and the bucket guard
do $$ declare msg text; begin
  perform public.__as('contributor');
  begin update public.media set gallery_visible = not gallery_visible where id = (select id from public.media where bucket='public' limit 1);
        msg := 'ALLOWED (unexpected)';
  exception when others then msg := 'blocked: '||sqlerrm; end;
  insert into public.__g values ('F3 contributor changes gallery_visible', msg);
  begin update public.media set bucket='public' where id = (select id from public.media where bucket='private' limit 1);
        msg := 'ALLOWED (unexpected)';
  exception when others then msg := 'blocked: '||sqlerrm; end;
  insert into public.__g values ('F3b contributor promotes private->public', msg);
  reset role; end $$;

-- F4: contributor INSERT sets curation fields directly (trigger is BEFORE UPDATE only)
do $$ declare n int; msg text; begin
  perform public.__as('contributor');
  begin
    insert into public.media (bucket, storage_path, mime_type, gallery_visible, gallery_group, taken_on, uploaded_by)
    values ('public','rc2-probe/'||gen_random_uuid()||'.jpg','image/jpeg', true, 'rc2 group', current_date, 'c0000000-0000-0000-0000-000000000003');
    msg := 'ALLOWED: row inserted with gallery_visible=true, gallery_group and taken_on set by a contributor';
  exception when others then msg := 'blocked: '||sqlerrm; end;
  insert into public.__g values ('F4 contributor inserts a Gallery-visible public row with curation fields', msg);
  reset role; end $$;

-- F5: auth.uid() IS NULL handling in both triggers. Which callers have a NULL auth.uid() AND can reach UPDATE?
do $$ declare msg text; n int; begin
  -- (a) anon (no sub): RLS must stop the update before/without the trigger
  perform public.__as('anon');
  begin update public.media set gallery_visible = not gallery_visible where bucket='public';
        get diagnostics n = row_count; msg := n||' row(s) updated by anon';
  exception when others then msg := 'blocked: '||sqlerrm; end;
  insert into public.__g values ('F5a anon updates gallery_visible', msg);
  -- (b) authenticated role whose JWT has no sub claim (auth.uid() null; profile lookup gives role viewer)
  reset role; perform set_config('request.jwt.claims','{"role":"authenticated"}', true); perform set_config('request.jwt.claim.sub','', true);
  set local role authenticated;
  begin update public.media set gallery_visible = not gallery_visible where bucket='public';
        get diagnostics n = row_count; msg := n||' row(s) updated by authenticated-without-sub';
  exception when others then msg := 'blocked: '||sqlerrm; end;
  insert into public.__g values ('F5b authenticated without sub updates gallery_visible', msg);
  -- (c) table owner / SQL editor (no JWT): trigger deliberately trusts it
  perform public.__as('postgres'); perform set_config('request.jwt.claims','', true); perform set_config('request.jwt.claim.sub','', true);
  begin update public.media set gallery_visible = gallery_visible where bucket='public';
        msg := 'allowed (trusted by design: no JWT)';
  exception when others then msg := 'blocked: '||sqlerrm; end;
  insert into public.__g values ('F5c owner/service context (auth.uid() null) updates curation fields', msg);
  reset role; end $$;

-- F6: write attempts by anon and viewer
do $$ declare a text; msg text; begin
  foreach a in array array['anon','viewer'] loop
    perform public.__as(a);
    begin insert into public.media (bucket, storage_path) values ('public','rc2-probe/'||gen_random_uuid()||'.jpg'); msg := 'ALLOWED (unexpected)';
    exception when others then msg := 'blocked: '||sqlerrm; end;
    insert into public.__g values ('F6 '||a||' inserts a media row', msg);
  end loop; reset role; end $$;

-- F7: table privileges held by anon on public.media (policy-independent)
do $$ begin
  insert into public.__g select 'F7 anon table privileges on media', string_agg(privilege_type, ',' order by privilege_type)
    from information_schema.role_table_grants where table_schema='public' and table_name='media' and grantee='anon';
end $$;

-- F8: other policies on storage.objects that touch the private media bucket
do $$ begin
  insert into public.__g select 'F8 storage policies naming media-private', string_agg(policyname||'('||cmd||')', ', ' order by policyname)
    from pg_policies where schemaname='storage' and tablename='objects' and (qual ilike '%media-private%' or with_check ilike '%media-private%');
end $$;

reset role;
select k as probe, v as result from public.__g order by ctid;
rollback;
