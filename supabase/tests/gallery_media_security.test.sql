-- Behavioural test of the Gallery/media hardening: media SELECT policy, INSERT/UPDATE scope, trigger trusted-context handling
-- (M7 20261126020000_media_security_hardening.sql), the M7R trigger revision (20261126030000_media_trigger_path_contract.sql:
-- Option A, C3, D-18) and the M8 Storage policies (20261126040000_media_storage_policy_hardening.sql: media-public INSERT/UPDATE/
-- DELETE admin-only, media-private UPDATE admin-only, media-private INSERT bound to the path contract).
-- REQUIRES M7, M7R and M8 applied. NOT executed in the authoring session (no database access).
--
-- DISPOSABLE DATABASES ONLY (scratch PostgreSQL or local Supabase with this repo's migrations applied). It writes
-- fixtures inside a transaction that is ROLLED BACK; never run it against a hosted project.
-- Run with: npm run test:gallery-media-policy   (scripts/test-gallery-media-policy.mjs enforces the safety checks).
-- Roles are simulated with `set local role` plus JWT claims (what PostgREST/Storage do for RLS); this is NOT a real Supabase
-- login or Storage HTTP call. Failed expectations raise (non-zero exit); success ends with a PASS notice.
\set ON_ERROR_STOP on
begin;

-- scratch-stub assumptions that hosted Supabase already provides (rolled back with the transaction)
grant usage on schema auth to anon, authenticated;
grant execute on function auth.uid() to anon, authenticated;

insert into auth.users (id, email) values
  ('d5000000-0000-0000-0000-000000000001','rc2-gal-admin@invalid.example'),
  ('d5000000-0000-0000-0000-000000000002','rc2-gal-editor@invalid.example'),
  ('d5000000-0000-0000-0000-000000000003','rc2-gal-contrib@invalid.example'),
  ('d5000000-0000-0000-0000-000000000004','rc2-gal-viewer@invalid.example'),
  ('d5000000-0000-0000-0000-000000000005','rc2-gal-contrib2@invalid.example');
update public.profiles set role='admin'       where id='d5000000-0000-0000-0000-000000000001';
update public.profiles set role='editor'      where id='d5000000-0000-0000-0000-000000000002';
update public.profiles set role='contributor' where id in ('d5000000-0000-0000-0000-000000000003','d5000000-0000-0000-0000-000000000005');
update public.profiles set role='viewer'      where id='d5000000-0000-0000-0000-000000000004';

-- content: published, draft by the editor, draft by contributor 1
insert into public.content (id, content_type, slug, title, status, created_by) values
  ('d6000000-0000-0000-0000-000000000001','ARTICLE','rc2-gal-pub','pub','published', 'd5000000-0000-0000-0000-000000000002'),
  ('d6000000-0000-0000-0000-000000000002','ARTICLE','rc2-gal-draft-editor','draft ed','draft', 'd5000000-0000-0000-0000-000000000002'),
  ('d6000000-0000-0000-0000-000000000003','ARTICLE','rc2-gal-draft-contrib','draft c','draft', 'd5000000-0000-0000-0000-000000000003');

-- media fixtures (inserted as the owner role: trusted context)
insert into public.media (id, bucket, storage_path, content_id, mime_type, gallery_visible, uploaded_by, original_filename, width, height, file_size_bytes) values
  ('d7000000-0000-0000-0000-000000000001','public', 'rc2/gallery-visible.jpg',  null,                                   'image/jpeg', true,  'd5000000-0000-0000-0000-000000000002','a.jpg',10,10,1),
  ('d7000000-0000-0000-0000-000000000002','public', 'rc2/gallery-hidden.jpg',   null,                                   'image/jpeg', false, 'd5000000-0000-0000-0000-000000000002','b.jpg',10,10,1),
  ('d7000000-0000-0000-0000-000000000003','private','rc2/private-nocontent.jpg',null,                                   'image/jpeg', false, 'd5000000-0000-0000-0000-000000000002','c.jpg',10,10,1),
  ('d7000000-0000-0000-0000-000000000004','private','rc2/private-pubcontent.jpg','d6000000-0000-0000-0000-000000000001','image/jpeg', false, 'd5000000-0000-0000-0000-000000000002','d.jpg',10,10,1),
  ('d7000000-0000-0000-0000-000000000005','private','rc2/private-draft-editor.jpg','d6000000-0000-0000-0000-000000000002','image/jpeg', false,'d5000000-0000-0000-0000-000000000002','e.jpg',10,10,1),
  ('d7000000-0000-0000-0000-000000000006','public', 'rc2/public-draft-editor.jpg','d6000000-0000-0000-0000-000000000002','image/jpeg', true, 'd5000000-0000-0000-0000-000000000002','f.jpg',10,10,1),
  ('d7000000-0000-0000-0000-000000000007','public', 'rc2/public-draft-contrib.jpg','d6000000-0000-0000-0000-000000000003','image/jpeg', true, 'd5000000-0000-0000-0000-000000000003','g.jpg',10,10,1);
-- a row owned by someone else, used for the UPDATE matrix
insert into public.media (id, bucket, storage_path, mime_type, gallery_visible, uploaded_by, original_filename, width, height, file_size_bytes)
values ('d7000000-0000-0000-0000-0000000000a1','public','rc2/update-target.jpg','image/jpeg', true,'d5000000-0000-0000-0000-000000000002','t.jpg',10,10,1);

-- a PRIVATE row uploaded by contributor 1 (the replace-file shape on a private target); fixtures are trusted inserts
insert into public.media (id, bucket, storage_path, mime_type, gallery_visible, uploaded_by, original_filename, width, height, file_size_bytes)
values ('d7000000-0000-0000-0000-0000000000a2','private','uploads/e0000000-0000-0000-0000-0000000000a2.jpg','image/jpeg', true,'d5000000-0000-0000-0000-000000000003','t2.jpg',10,10,1);

insert into storage.objects (bucket_id, name) values
  ('media-public','rc2/gallery-visible.jpg'), ('media-private','rc2/private-nocontent.jpg'),
  ('media-private','uploads/e2000000-0000-0000-0000-000000000001.png'), ('media-public','uploads/e2000000-0000-0000-0000-000000000001.png');
-- stub storage.objects lacks the hosted ACLs for these operations; hosted Supabase grants them to the API roles
grant select, insert, update, delete on storage.objects to anon, authenticated;

-- ---------------------------------------------------------------- harness
create table public.__gm_fail (msg text);
grant all on public.__gm_fail to public;

create function public.__gm_as(actor text) returns void language plpgsql as $f$
declare uid text := case actor
    when 'admin' then 'd5000000-0000-0000-0000-000000000001' when 'editor' then 'd5000000-0000-0000-0000-000000000002'
    when 'contributor' then 'd5000000-0000-0000-0000-000000000003' when 'contributor2' then 'd5000000-0000-0000-0000-000000000005'
    when 'viewer' then 'd5000000-0000-0000-0000-000000000004' else '' end;
begin
  reset role;
  perform set_config('request.jwt.claims', case when uid = '' then '' else json_build_object('sub', uid, 'role', 'authenticated')::text end, true);
  perform set_config('request.jwt.claim.sub', uid, true);
  execute case when actor = 'anon' then 'set local role anon' when actor in ('postgres','owner') then 'reset role' else 'set local role authenticated' end;
end $f$;

-- Runs one statement, optionally a check query afterwards, then undoes everything. Returns 'ok:<rows>[|check]' or 'err:<sqlstate>'.
create function public.__gm_try(stmt text, check_sql text default null) returns text language plpgsql as $f$
declare n bigint; res text; c text;
begin
  begin
    execute stmt; get diagnostics n = row_count; res := 'ok:' || n;
    if check_sql is not null then execute check_sql into c; res := res || '|' || coalesce(c, 'null'); end if;
    raise exception '__gm_undo__' using errcode = 'P0001';
  exception when others then
    if sqlerrm = '__gm_undo__' then perform set_config('gm.last_err', '', false); return res; end if;
    -- diagnostic only: remember the real message so a failed expectation can show it (does not change any result)
    perform set_config('gm.last_err', sqlstate || ' ' || sqlerrm, false);
    return 'err:' || sqlstate;
  end;
end $f$;

create function public.__gm_expect(label text, actual text, expected text) returns void language plpgsql as $f$
begin
  if actual is distinct from expected then
    insert into public.__gm_fail values (format('%s: got %s, expected %s%s', label, actual, expected,
      case when actual like 'err:%' then ' [last error: ' || coalesce(nullif(current_setting('gm.last_err', true), ''), 'n/a') || ']' else '' end));
  end if;
end $f$;
grant execute on function public.__gm_as(text), public.__gm_try(text, text), public.__gm_expect(text, text, text) to public;

-- ---------------------------------------------------------------- 1. SELECT matrix (G1)
-- row labels -> expected visibility per actor (anon, viewer, contributor, editor, admin)
create table public.__gm_sel (label text, id uuid, anon bool, viewer bool, contributor bool, editor bool, admin bool);
insert into public.__gm_sel values
  ('public Gallery-visible',            'd7000000-0000-0000-0000-000000000001', true,  true,  true,  true, true),
  ('public Gallery-hidden',             'd7000000-0000-0000-0000-000000000002', true,  true,  true,  true, true),
  ('private, no content (G1 case)',     'd7000000-0000-0000-0000-000000000003', false, false, true,  true, true),
  ('private, published content',        'd7000000-0000-0000-0000-000000000004', false, false, true,  true, true),
  ('private, draft content (editor)',   'd7000000-0000-0000-0000-000000000005', false, false, false, true, true),
  ('public, draft content (editor)',    'd7000000-0000-0000-0000-000000000006', false, false, false, true, true),
  ('public, draft content (this contributor)', 'd7000000-0000-0000-0000-000000000007', false, false, true, true, true);
grant select on public.__gm_sel to public;

do $$
declare a text; r record; seen bool; n int;
begin
  foreach a in array array['anon','viewer','contributor','editor','admin'] loop
    perform public.__gm_as(a);
    for r in select * from public.__gm_sel loop
      select exists (select 1 from public.media where id = r.id) into seen;
      perform public.__gm_expect('SELECT '||a||' / '||r.label, seen::text,
        (case a when 'anon' then r.anon when 'viewer' then r.viewer when 'contributor' then r.contributor when 'editor' then r.editor else r.admin end)::text);
    end loop;
    -- The Gallery's own query (src/lib/content/gallery-queries.ts): bucket = 'public' AND gallery_visible = true AND mime_type like 'image/%'.
    -- The application applies NO content_id filter, so neither does this replica; RLS (media_select) does the rest per role.
    -- Gallery-visible public fixtures: 001 and a1 (no content: everyone), 006 (draft content, editor+admin only),
    -- 007 (draft content created by this contributor: that contributor, editor, admin).
    select count(*) into n from public.media where bucket='public' and gallery_visible = true and mime_type like 'image/%' and id::text like 'd7000000%';
    perform public.__gm_expect('GALLERY QUERY '||a, n::text,
      (case a when 'anon' then 2 when 'viewer' then 2 when 'contributor' then 3 else 4 end)::text);
    -- no private-bucket row reaches anon or viewer at all (including the three pre-existing private rows)
    select count(*) into n from public.media where bucket = 'private';
    perform public.__gm_expect('PRIVATE ROWS visible to '||a, case when a in ('anon','viewer') then (n = 0)::text else (n > 0)::text end, 'true');
  end loop;
  reset role;
end $$;

-- ---------------------------------------------------------------- 2. INSERT matrix (G4, Option A, C3, D-18)
do $$
declare
  c  text := 'd5000000-0000-0000-0000-000000000003';
  e  text := 'd5000000-0000-0000-0000-000000000002';
  base text := 'insert into public.media (bucket, storage_path, mime_type, uploaded_by%s) values (%L, %L, %L, %L%s)';
  chk text := 'select gallery_visible::text from public.media where storage_path = ''uploads/e1000000-0000-0000-0000-000000000003.jpg''';
  a text; badpath text;
begin
  -- denied for anon and viewer (RLS with check), whatever the path
  foreach a in array array['anon','viewer'] loop
    perform public.__gm_as(a);
    perform public.__gm_expect('INSERT '||a||' private contract path', public.__gm_try(format(base,'', 'private','uploads/e1000000-0000-0000-0000-000000000001.jpg','image/jpeg', c, '')), 'err:42501');
  end loop;

  perform public.__gm_as('contributor');
  -- permitted: a plain PRIVATE upload with a contract path; automatic Gallery visibility default preserved
  perform public.__gm_expect('INSERT contributor private plain (contract path)', public.__gm_try(format(base,'', 'private','uploads/e1000000-0000-0000-0000-000000000003.jpg','image/jpeg', c, ''), chk), 'ok:1|true');
  perform public.__gm_expect('INSERT contributor private png', public.__gm_try(format(base,'', 'private','uploads/e1000000-0000-0000-0000-000000000004.png','image/png', c, '')), 'ok:1');
  perform public.__gm_expect('INSERT contributor private webp', public.__gm_try(format(base,'', 'private','uploads/e1000000-0000-0000-0000-000000000005.webp','image/webp', c, '')), 'ok:1');
  perform public.__gm_expect('INSERT contributor explicit default visibility', public.__gm_try(format(base,', gallery_visible','private','uploads/e1000000-0000-0000-0000-000000000006.jpg','image/jpeg', c, ', true')), 'ok:1');
  perform public.__gm_expect('INSERT contributor with alt/caption/description', public.__gm_try(format(base,', alt_text, caption, description','private','uploads/e1000000-0000-0000-0000-000000000007.jpg','image/jpeg', c, ', ''a'', ''b'', ''c''')), 'ok:1');
  -- Option A: a contributor can never add a PUBLIC row, even with a perfect path
  perform public.__gm_expect('INSERT contributor PUBLIC row', public.__gm_try(format(base,'', 'public','uploads/e1000000-0000-0000-0000-000000000008.jpg','image/jpeg', c, '')), 'err:42501');
  -- C3: the path contract binds contributors (private rows): none of these shapes is accepted
  foreach badpath in array array['rc2/ins-1.jpg','uploads/E1000000-0000-0000-0000-000000000009.jpg','uploads/e1000000-0000-0000-0000-000000000009.bin',
      'uploads/e1000000-0000-0000-0000-000000000009.JPG','uploads/e1000000-0000-0000-0000-000000000009.jpeg','uploads/x/e1000000-0000-0000-0000-000000000009.jpg',
      'uploads/not-a-uuid.jpg','uploads/e1000000-0000-0000-0000-000000000009'] loop
    perform public.__gm_expect('INSERT contributor path ['||badpath||']', public.__gm_try(format(base,'', 'private',badpath,'image/jpeg', c, '')), 'err:23514');
  end loop;
  perform public.__gm_expect('INSERT contributor extension does not match MIME (.jpg, image/png)', public.__gm_try(format(base,'', 'private','uploads/e1000000-0000-0000-0000-000000000009.jpg','image/png', c, '')), 'err:23514');
  perform public.__gm_expect('INSERT contributor disallowed MIME (video/mp4 on .jpg)', public.__gm_try(format(base,'', 'private','uploads/e1000000-0000-0000-0000-000000000009.jpg','video/mp4', c, '')), 'err:23514');
  -- denied: curation, ownership spoofing, placement (private rows, contract paths)
  perform public.__gm_expect('INSERT contributor gallery_group',   public.__gm_try(format(base,', gallery_group','private','uploads/e1000000-0000-0000-0000-00000000000a.jpg','image/jpeg', c, ', ''Event''')), 'err:42501');
  perform public.__gm_expect('INSERT contributor taken_on',        public.__gm_try(format(base,', taken_on','private','uploads/e1000000-0000-0000-0000-00000000000b.jpg','image/jpeg', c, ', current_date')), 'err:42501');
  perform public.__gm_expect('INSERT contributor gallery_visible=false', public.__gm_try(format(base,', gallery_visible','private','uploads/e1000000-0000-0000-0000-00000000000c.jpg','image/jpeg', c, ', false')), 'err:42501');
  perform public.__gm_expect('INSERT contributor uploaded_by someone else', public.__gm_try(format(base,'','private','uploads/e1000000-0000-0000-0000-00000000000d.jpg','image/jpeg', e, '')), 'err:42501');
  perform public.__gm_expect('INSERT contributor uploaded_by null', public.__gm_try('insert into public.media (bucket, storage_path, mime_type) values (''private'',''uploads/e1000000-0000-0000-0000-00000000000e.jpg'',''image/jpeg'')'), 'err:42501');
  perform public.__gm_expect('INSERT contributor content_id', public.__gm_try(format(base,', content_id','private','uploads/e1000000-0000-0000-0000-00000000000f.jpg','image/jpeg', c, ', ''d6000000-0000-0000-0000-000000000001''')), 'err:42501');
  perform public.__gm_expect('INSERT contributor display_order', public.__gm_try(format(base,', display_order','private','uploads/e1000000-0000-0000-0000-000000000010.jpg','image/jpeg', c, ', 5')), 'err:42501');

  -- editors: private uploads with curation values still work (unchanged); PUBLIC rows are denied (Option A); the contract binds them
  perform public.__gm_as('editor');
  perform public.__gm_expect('INSERT editor private with curation values',
    public.__gm_try(format(base,', gallery_visible, gallery_group, taken_on, display_order','private','uploads/e1000000-0000-0000-0000-000000000020.jpg','image/jpeg', e, ', false, ''Event'', current_date, 3')), 'ok:1');
  perform public.__gm_expect('INSERT editor private plain', public.__gm_try(format(base,'','private','uploads/e1000000-0000-0000-0000-000000000021.jpg','image/jpeg', e, '')), 'ok:1');
  perform public.__gm_expect('INSERT editor PUBLIC row (contract path)', public.__gm_try(format(base,'','public','uploads/e1000000-0000-0000-0000-000000000022.jpg','image/jpeg', e, '')), 'err:42501');
  perform public.__gm_expect('INSERT editor private non-contract path (no longer exempt)', public.__gm_try(format(base,'','private','rc2/ins-21.jpg','image/jpeg', e, '')), 'err:23514');
  perform public.__gm_expect('INSERT editor private uppercase uuid', public.__gm_try(format(base,'','private','uploads/E1000000-0000-0000-0000-000000000023.jpg','image/jpeg', e, '')), 'err:23514');

  -- admins: public AND private rows; the contract binds them on public rows too (D-18); an admin public INSERT counts as approval (C4)
  perform public.__gm_as('admin');
  perform public.__gm_expect('INSERT admin PUBLIC row (contract path)', public.__gm_try(format(base,', gallery_visible, gallery_group, taken_on, display_order','public','uploads/e1000000-0000-0000-0000-000000000030.jpg','image/jpeg', e, ', false, ''Event'', current_date, 3')), 'ok:1');
  perform public.__gm_expect('INSERT admin private row', public.__gm_try(format(base,'','private','uploads/e1000000-0000-0000-0000-000000000031.png','image/png', e, '')), 'ok:1');
  perform public.__gm_expect('INSERT admin PUBLIC non-contract path (D-18)', public.__gm_try(format(base,'','public','rc2/ins-30.jpg','image/jpeg', e, '')), 'err:23514');
  perform public.__gm_expect('INSERT admin PUBLIC uppercase uuid (D-18)', public.__gm_try(format(base,'','public','uploads/E1000000-0000-0000-0000-000000000032.jpg','image/jpeg', e, '')), 'err:23514');
  perform public.__gm_expect('INSERT admin PUBLIC .bin (D-18)', public.__gm_try(format(base,'','public','uploads/e1000000-0000-0000-0000-000000000033.bin','image/jpeg', e, '')), 'err:23514');
  perform public.__gm_expect('INSERT admin PUBLIC extension/MIME mismatch (D-18)', public.__gm_try(format(base,'','public','uploads/e1000000-0000-0000-0000-000000000034.jpg','image/webp', e, '')), 'err:23514');
  perform public.__gm_expect('INSERT admin private non-contract path (D-18)', public.__gm_try(format(base,'','private','rc2/ins-31.jpg','image/jpeg', e, '')), 'err:23514');
  reset role;
  -- trusted contexts stay exempt (owner / SQL editor)
  perform public.__gm_as('owner');
  perform public.__gm_expect('INSERT owner (trusted) public non-contract path', public.__gm_try(format(base,'','public','rc2/ins-owner.jpg','image/jpeg', e, '')), 'ok:1');
  reset role;
end $$;

-- ---------------------------------------------------------------- 3. UPDATE matrix (G2)
create table public.__gm_upd (col text, set_clause text);
insert into public.__gm_upd values
  ('alt_text','alt_text = ''x'''), ('caption','caption = ''x'''), ('description','description = ''x'''),
  ('storage_path','storage_path = storage_path || ''-x'''), ('uploaded_by','uploaded_by = ''d5000000-0000-0000-0000-000000000003'''),
  ('mime_type','mime_type = ''image/png'''), ('display_order','display_order = 7'),
  ('content_id','content_id = ''d6000000-0000-0000-0000-000000000001'''), ('width','width = 99'), ('height','height = 99'),
  ('file_size_bytes','file_size_bytes = 99'), ('original_filename','original_filename = ''zz.jpg'''),
  ('created_at','created_at = created_at + interval ''1 day'''), ('id','id = gen_random_uuid()'),
  ('gallery_visible','gallery_visible = not gallery_visible'), ('gallery_group','gallery_group = ''g'''), ('taken_on','taken_on = current_date'),
  ('bucket','bucket = ''private''');
grant select on public.__gm_upd to public;

do $$
declare a text; r record; allowed text[]; res text; expect text;
  target text := 'update public.media set %s where id = ''d7000000-0000-0000-0000-0000000000a1''';
begin
  foreach a in array array['contributor','contributor2','editor','admin','viewer','anon'] loop
    perform public.__gm_as(a);
    for r in select * from public.__gm_upd loop
      res := public.__gm_try(format(target, r.set_clause));
      expect := case
        when a in ('viewer','anon') then 'ok:0'                                          -- RLS: row not updatable
        when a in ('contributor','contributor2') then case when r.col in ('alt_text','caption','description') then 'ok:1' else 'err:42501' end
        -- editors: no bucket change; no file-field change on a PUBLIC row (the target is public): admin-only (Option A)
        when a = 'editor' then case when r.col = 'bucket' or r.col in ('storage_path','mime_type','width','height','file_size_bytes','original_filename') then 'err:42501' else 'ok:1' end
        -- admins: unrestricted except that a changed path / file type must satisfy the contract (D-18); the target path is legacy-shaped
        else case when r.col in ('storage_path','mime_type') then 'err:23514' else 'ok:1' end end;
      perform public.__gm_expect('UPDATE '||a||' '||r.col, res, expect);
    end loop;
    if a in ('contributor','contributor2') then
      -- the file-replacement shape used by replaceMediaAction on a PUBLIC row is admin only
      perform public.__gm_expect('UPDATE '||a||' replace-file shape',
        public.__gm_try(format(target, 'storage_path = ''rc2/new.jpg'', original_filename = ''n.jpg'', mime_type = ''image/png'', file_size_bytes = 5, width = null, height = null')), 'err:42501');
      -- combined permitted fields still work together
      perform public.__gm_expect('UPDATE '||a||' text fields together', public.__gm_try(format(target, 'alt_text = ''a'', caption = ''b'', description = ''c''')), 'ok:1');
    end if;
  end loop;
  perform public.__gm_as('editor');
  perform public.__gm_expect('UPDATE editor replace-file shape on a PUBLIC row (contract path)',
    public.__gm_try(format(target, 'storage_path = ''uploads/e2000000-0000-0000-0000-000000000001.png'', original_filename = ''n.jpg'', mime_type = ''image/png'', file_size_bytes = 5, width = null, height = null')), 'err:42501');
  perform public.__gm_as('admin');
  perform public.__gm_expect('UPDATE admin replace-file shape on a PUBLIC row (contract path)',
    public.__gm_try(format(target, 'storage_path = ''uploads/e2000000-0000-0000-0000-000000000001.png'', original_filename = ''n.jpg'', mime_type = ''image/png'', file_size_bytes = 5, width = null, height = null')), 'ok:1');
  perform public.__gm_expect('UPDATE admin replace-file shape on a PUBLIC row (legacy path, D-18)',
    public.__gm_try(format(target, 'storage_path = ''rc2/new.jpg'', original_filename = ''n.jpg'', mime_type = ''image/png'', file_size_bytes = 5, width = null, height = null')), 'err:23514');
  -- the replace-file shape on a PRIVATE row (object uploaded to media-private first)
  perform public.__gm_as('contributor');
  perform public.__gm_expect('UPDATE uploader replace-file shape on own PRIVATE row', public.__gm_try(format(replace(target, 'a1', 'a2'), 'storage_path = ''uploads/e2000000-0000-0000-0000-000000000001.png'', original_filename = ''n.png'', mime_type = ''image/png'', file_size_bytes = 5, width = null, height = null')), 'ok:1');
  perform public.__gm_as('contributor2');
  perform public.__gm_expect('UPDATE other contributor replace-file shape on a PRIVATE row', public.__gm_try(format(replace(target, 'a1', 'a2'), 'storage_path = ''uploads/e2000000-0000-0000-0000-000000000001.png'', original_filename = ''n.png'', mime_type = ''image/png'', file_size_bytes = 5, width = null, height = null')), 'err:42501');
  perform public.__gm_as('editor');
  perform public.__gm_expect('UPDATE editor replace-file shape on a PRIVATE row', public.__gm_try(format(replace(target, 'a1', 'a2'), 'storage_path = ''uploads/e2000000-0000-0000-0000-000000000001.png'', original_filename = ''n.png'', mime_type = ''image/png'', file_size_bytes = 5, width = null, height = null')), 'ok:1');
  perform public.__gm_expect('UPDATE editor cannot promote a private row', public.__gm_try(format(replace(target, 'a1', 'a2'), 'bucket = ''public''')), 'err:42501');
  perform public.__gm_as('admin');
  perform public.__gm_expect('UPDATE admin promotes a private row (path unchanged)', public.__gm_try(format(replace(target, 'a1', 'a2'), 'bucket = ''public''')), 'ok:1');
  perform public.__gm_as('editor');
  perform public.__gm_expect('UPDATE editor gallery curation',
    public.__gm_try(format(target, 'gallery_visible = false, gallery_group = ''Event'', taken_on = current_date, description = ''d''')), 'ok:1');
  reset role;
end $$;

-- a denied update leaves the row byte-for-byte unchanged
do $$
declare before text; after text;
begin
  select md5(to_jsonb(m)::text) into before from public.media m where id = 'd7000000-0000-0000-0000-0000000000a1';
  perform public.__gm_as('contributor');
  begin update public.media set storage_path = 'rc2/hijack.jpg', alt_text = 'changed' where id = 'd7000000-0000-0000-0000-0000000000a1';
  exception when others then null; end;
  reset role;
  select md5(to_jsonb(m)::text) into after from public.media m where id = 'd7000000-0000-0000-0000-0000000000a1';
  perform public.__gm_expect('denied mixed update leaves row unchanged', (before = after)::text, 'true');
end $$;

-- ---------------------------------------------------------------- 4. DELETE
do $$
declare a text;
begin
  foreach a in array array['anon','viewer','contributor','editor','admin'] loop
    perform public.__gm_as(a);
    perform public.__gm_expect('DELETE media '||a, public.__gm_try('delete from public.media where id = ''d7000000-0000-0000-0000-0000000000a1'''), case a when 'admin' then 'ok:1' else 'ok:0' end);
  end loop;
  reset role;
end $$;

-- ---------------------------------------------------------------- 5. G3 trusted contexts (trigger behaviour independent of RLS)
-- A temporary permissive policy lets every role reach the triggers, so the TRIGGERS (not RLS) are what is tested.
create policy zz_gm_open_update on public.media for update using (true) with check (true);
create policy zz_gm_open_select on public.media for select using (true);
do $$
declare
  upd text := 'update public.media set storage_path = storage_path || ''-t'', gallery_group = ''g'', bucket = ''private'' where id = ''d7000000-0000-0000-0000-000000000001''';
  ins text := 'insert into public.media (bucket, storage_path, gallery_group) values (''public'',''rc2/g3-ins.jpg'',''g'')';
  claims_nosub text := '{"role":"authenticated"}';
begin
  -- owner / SQL editor (current_user = postgres, no JWT): trusted
  perform public.__gm_as('owner'); perform set_config('request.jwt.claims','',true); perform set_config('request.jwt.claim.sub','',true);
  perform public.__gm_expect('G3 owner context update', public.__gm_try(upd), 'ok:1');
  perform public.__gm_expect('G3 owner context insert', public.__gm_try(ins), 'ok:1');
  -- service_role (current_user = service_role, no sub): trusted
  reset role; set local role service_role;
  perform public.__gm_expect('G3 service_role update', public.__gm_try(upd), 'ok:1');
  perform public.__gm_expect('G3 service_role insert', public.__gm_try(ins), 'ok:1');
  -- anon (no sub) and authenticated without sub: NOT trusted, blocked by the triggers
  perform public.__gm_as('anon');
  perform public.__gm_expect('G3 anon update (RLS opened)', public.__gm_try(upd), 'err:42501');
  perform public.__gm_expect('G3 anon insert (RLS opened)', public.__gm_try(ins), 'err:42501');
  reset role; perform set_config('request.jwt.claims', claims_nosub, true); perform set_config('request.jwt.claim.sub','',true); set local role authenticated;
  perform public.__gm_expect('G3 authenticated without sub update', public.__gm_try(upd), 'err:42501');
  perform public.__gm_expect('G3 authenticated without sub insert', public.__gm_try(ins), 'err:42501');
  -- signed-in viewer with RLS opened: still blocked by the triggers
  perform public.__gm_as('viewer');
  perform public.__gm_expect('G3 viewer update (RLS opened)', public.__gm_try(upd), 'err:42501');
  -- signed-in contributor with RLS opened: bucket and curation blocked, text edit allowed
  perform public.__gm_as('contributor');
  perform public.__gm_expect('G3 contributor update (RLS opened)', public.__gm_try(upd), 'err:42501');
  perform public.__gm_expect('G3 contributor text update (RLS opened)', public.__gm_try('update public.media set caption = ''c'' where id = ''d7000000-0000-0000-0000-000000000001'''), 'ok:1');
  reset role;
end $$;
drop policy zz_gm_open_update on public.media;
drop policy zz_gm_open_select on public.media;

-- ---------------------------------------------------------------- 6. Storage operations (M8: media-public / media-private policies)
do $$
declare a text; pub int; priv int; nm text;
begin
  foreach a in array array['anon','viewer','contributor','editor','admin'] loop
    perform public.__gm_as(a);
    select count(*) filter (where bucket_id='media-public' and name='rc2/gallery-visible.jpg'),
           count(*) filter (where bucket_id='media-private' and name='rc2/private-nocontent.jpg') into pub, priv from storage.objects;
    perform public.__gm_expect('STORAGE read public object '||a, pub::text, '1');
    perform public.__gm_expect('STORAGE read private object '||a, priv::text, case when a in ('anon','viewer') then '0' else '1' end);
    -- INSERT public: admin only; the policy has NO path test (D-1), so any name works for an admin
    perform public.__gm_expect('STORAGE insert public (contract name) '||a, public.__gm_try('insert into storage.objects (bucket_id, name) values (''media-public'',''uploads/e3000000-0000-0000-0000-000000000001.jpg'')'),
       case when a = 'admin' then 'ok:1' else 'err:42501' end);
    perform public.__gm_expect('STORAGE insert public (legacy/any name, D-1) '||a, public.__gm_try('insert into storage.objects (bucket_id, name) values (''media-public'',''rc2/up-pub.JPG'')'),
       case when a = 'admin' then 'ok:1' else 'err:42501' end);
    -- INSERT private: contributor+ AND the path contract (C3, all roles)
    perform public.__gm_expect('STORAGE insert private (contract name) '||a, public.__gm_try('insert into storage.objects (bucket_id, name) values (''media-private'',''uploads/e3000000-0000-0000-0000-000000000002.png'')'),
       case when a in ('anon','viewer') then 'err:42501' else 'ok:1' end);
    foreach nm in array array['rc2/up-priv.jpg','uploads/E3000000-0000-0000-0000-000000000003.jpg','uploads/e3000000-0000-0000-0000-000000000003.bin',
        'uploads/e3000000-0000-0000-0000-000000000003.JPG','uploads/e3000000-0000-0000-0000-000000000003.jpeg','uploads/x/e3000000-0000-0000-0000-000000000003.jpg',
        'uploads/e3000000-0000-0000-0000-000000000003.jpg/extra','.emptyFolderPlaceholder'] loop
      perform public.__gm_expect('STORAGE insert private ['||nm||'] '||a, public.__gm_try(format('insert into storage.objects (bucket_id, name) values (''media-private'', %L)', nm)), 'err:42501');
    end loop;
    -- DELETE: public admin only; private editor/admin (unchanged).
    -- Supabase's storage.protect_delete() (trigger protect_objects_delete, BEFORE DELETE FOR EACH STATEMENT) refuses every direct
    -- DELETE on storage.objects with 42501 unless storage.allow_delete_query = 'true'; the Storage API sets exactly that setting
    -- (transaction-local) before it deletes as the signed-in role. Setting it here reproduces the API path, so the outcome below
    -- is decided by the RLS policies (media_public_delete / media_private_delete) and not by the trigger. Harmless on a stub without the trigger.
    perform set_config('storage.allow_delete_query', 'true', true);
    perform public.__gm_expect('STORAGE delete public '||a, public.__gm_try('delete from storage.objects where bucket_id=''media-public'' and name=''rc2/gallery-visible.jpg'''),
       case when a = 'admin' then 'ok:1' else 'ok:0' end);
    perform public.__gm_expect('STORAGE delete private '||a, public.__gm_try('delete from storage.objects where bucket_id=''media-private'' and name=''rc2/private-nocontent.jpg'''),
       case when a in ('editor','admin') then 'ok:1' else 'ok:0' end);
    -- UPDATE (overwrite/upsert, rename, MOVE between buckets): admin only on both buckets; a row the policy hides is simply not updated
    perform public.__gm_expect('STORAGE update public object '||a, public.__gm_try('update storage.objects set metadata = ''{}''::jsonb where bucket_id=''media-public'' and name=''rc2/gallery-visible.jpg'''),
       case when a = 'admin' then 'ok:1' else 'ok:0' end);
    perform public.__gm_expect('STORAGE update private object '||a, public.__gm_try('update storage.objects set metadata = ''{}''::jsonb where bucket_id=''media-private'' and name=''rc2/private-nocontent.jpg'''),
       case when a = 'admin' then 'ok:1' else 'ok:0' end);
    perform public.__gm_expect('STORAGE rename a private object '||a, public.__gm_try('update storage.objects set name = ''uploads/e3000000-0000-0000-0000-0000000000ff.jpg'' where bucket_id=''media-private'' and name=''rc2/private-nocontent.jpg'''),
       case when a = 'admin' then 'ok:1' else 'ok:0' end);
    perform public.__gm_expect('STORAGE move private -> public '||a, public.__gm_try('update storage.objects set bucket_id = ''media-public'' where bucket_id=''media-private'' and name=''rc2/private-nocontent.jpg'''),
       case when a = 'admin' then 'ok:1' else 'ok:0' end);
    perform public.__gm_expect('STORAGE move public -> private '||a, public.__gm_try('update storage.objects set bucket_id = ''media-private'' where bucket_id=''media-public'' and name=''rc2/gallery-visible.jpg'''),
       case when a = 'admin' then 'ok:1' else 'ok:0' end);
  end loop;
  reset role;
end $$;

-- ---------------------------------------------------------------- 7. shape of the installed objects
do $$
declare q text;
begin
  select pg_get_expr(polqual, polrelid) into q from pg_policy where polname = 'media_select' and polrelid = 'public.media'::regclass;
  if q is null then raise exception 'media_select policy missing'; end if;
  if q not ilike '%bucket = ''public''%' or q not ilike '%is_contributor_or_above%' or q not ilike '%is_editor_or_admin%' then
    insert into public.__gm_fail values ('media_select policy text does not state the bucket/contributor/editor rule: '||q);
  end if;
  if (select count(*) from pg_policies where schemaname='public' and tablename='media' and cmd in ('SELECT','ALL')) <> 1 then
    insert into public.__gm_fail values ('public.media must have exactly one SELECT/ALL policy');
  end if;
  if not exists (select 1 from pg_trigger where tgrelid='public.media'::regclass and tgname='media_enforce_contributor_scope' and not tgisinternal) then
    insert into public.__gm_fail values ('trigger media_enforce_contributor_scope missing');
  end if;
  if to_regprocedure('public.media_is_trusted_context()') is null then
    insert into public.__gm_fail values ('function media_is_trusted_context() missing');
  end if;
  -- M7R is installed (the trigger body states the path contract)
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and p.proname = 'media_enforce_contributor_scope' and p.prosrc like '%path_contract%') then
    insert into public.__gm_fail values ('media_enforce_contributor_scope does not carry the M7R path contract');
  end if;
  -- M8 policy shape (marker checks; exact deparsed text varies by PostgreSQL version)
  select coalesce(with_check, '') into q from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'media_public_write';
  if q is null or q not like '%is_admin%' or q like '%is_contributor_or_above%' or q like '%is_editor_or_admin%' or q like '%uploads%' then
    insert into public.__gm_fail values ('media_public_write must be admin-only with no path test (D-1): '||coalesce(q, 'missing'));
  end if;
  select coalesce(with_check, '') into q from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'media_private_write';
  if q is null or q not like '%is_contributor_or_above%' or q not like '%jpg|png|webp%' then
    insert into public.__gm_fail values ('media_private_write must be contributor+ AND the path contract: '||coalesce(q, 'missing'));
  end if;
  select coalesce(qual, '') || ' ' || coalesce(with_check, '') into q from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'media_public_update';
  if q is null or q not like '%is_admin%' or q like '%is_contributor_or_above%' or q like '%is_editor_or_admin%' then
    insert into public.__gm_fail values ('media_public_update must be admin-only: '||coalesce(q, 'missing'));
  end if;
  select coalesce(qual, '') || ' ' || coalesce(with_check, '') into q from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'media_private_update';
  if q is null or q not like '%is_admin%' or q like '%is_contributor_or_above%' or q like '%is_editor_or_admin%' then
    insert into public.__gm_fail values ('media_private_update must be admin-only: '||coalesce(q, 'missing'));
  end if;
  select coalesce(qual, '') into q from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'media_public_delete';
  if q is null or q not like '%is_admin%' or q like '%is_editor_or_admin%' then
    insert into public.__gm_fail values ('media_public_delete must be admin-only: '||coalesce(q, 'missing'));
  end if;
  if (select count(*) from pg_policies where schemaname = 'storage' and tablename = 'objects'
       and (coalesce(qual, '') like '%media-public%' or coalesce(with_check, '') like '%media-public%'
            or coalesce(qual, '') like '%media-private%' or coalesce(with_check, '') like '%media-private%')) <> 8 then
    insert into public.__gm_fail values ('exactly eight policies on storage.objects must reference the media buckets');
  end if;
  -- M8 does not touch edition-pdfs: its four policies exist and none mentions a media bucket
  if (select count(*) from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname in ('edition_pdfs_read','edition_pdfs_write','edition_pdfs_update','edition_pdfs_delete')) <> 4 then
    insert into public.__gm_fail values ('the four edition_pdfs_* policies must be present');
  end if;
  if exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname like 'edition\_pdfs\_%'
              and (coalesce(qual, '') like '%media-%' or coalesce(with_check, '') like '%media-%')) then
    insert into public.__gm_fail values ('an edition_pdfs_* policy references a media bucket');
  end if;
end $$;

-- ---------------------------------------------------------------- verdict
do $$
declare f text;
begin
  select string_agg(msg, E'\n  ') into f from public.__gm_fail;
  if f is not null then raise exception E'gallery/media security test FAILED:\n  %', f; end if;
  raise notice 'gallery_media_security: PASS (SELECT, INSERT, UPDATE, DELETE, path contract, trusted contexts and Storage operations incl. update/move across 5 roles)';
end $$;
rollback;
