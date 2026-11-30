-- Behavioural test of media REPLACEMENT and the path contract under media_enforce_contributor_scope as revised by M7R
-- (supabase/migrations/20261126030000_media_trigger_path_contract.sql, on top of the frozen M7
-- 20261126020000_media_security_hardening.sql). Owner decisions covered: Option A (contributors/editors private only; only
-- admins touch public media), C3 (path contract uploads/<lowercase-uuid>.(jpg|png|webp) for every role), D-18 (the contract
-- binds admins on public rows too; trusted contexts exempt; promotion of legacy rows keeps working).
-- Complements gallery_media_security.test.sql (INSERT/SELECT/DELETE matrices, Storage policies).
--
-- REQUIRES M7 and M7R applied (M8 is exercised by gallery_media_security.test.sql). DISPOSABLE DATABASES ONLY. Fixtures are
-- written inside a transaction that is ROLLED BACK. Run via scripts/test-gallery-media-policy.mjs
-- (npm run test:gallery-media-policy). Roles are simulated with `set local role` plus JWT claims; this is NOT a real Supabase
-- login or Storage HTTP call. Failed expectations raise. NOT executed in the authoring session (no database access).
\set ON_ERROR_STOP on
begin;

grant usage on schema auth to anon, authenticated;
grant execute on function auth.uid() to anon, authenticated;

insert into auth.users (id, email) values
  ('d9000000-0000-0000-0000-000000000001','rc2-rp-admin@invalid.example'),
  ('d9000000-0000-0000-0000-000000000002','rc2-rp-editor@invalid.example'),
  ('d9000000-0000-0000-0000-000000000003','rc2-rp-contribA@invalid.example'),
  ('d9000000-0000-0000-0000-000000000004','rc2-rp-viewer@invalid.example'),
  ('d9000000-0000-0000-0000-000000000005','rc2-rp-contribB@invalid.example');
update public.profiles set role='admin'       where id='d9000000-0000-0000-0000-000000000001';
update public.profiles set role='editor'      where id='d9000000-0000-0000-0000-000000000002';
update public.profiles set role='contributor' where id in ('d9000000-0000-0000-0000-000000000003','d9000000-0000-0000-0000-000000000005');
update public.profiles set role='viewer'      where id='d9000000-0000-0000-0000-000000000004';

insert into public.content (id, content_type, slug, title, status, created_by) values
  ('da000000-0000-0000-0000-000000000001','ARTICLE','rc2-rp-pub','pub','published','d9000000-0000-0000-0000-000000000002');

-- Fixtures are written as the owner role (a trusted context), so legacy shapes can be created. A = contributor A, B = contributor B.
-- Rows 1, 7, 8 are PUBLIC; rows 2-6 are PRIVATE; rows 9 and 10 are LEGACY rows whose paths do not satisfy the contract.
insert into public.media (id, bucket, storage_path, mime_type, file_size_bytes, width, height, original_filename, uploaded_by,
                          gallery_visible, gallery_group, taken_on, display_order) values
  ('db000000-0000-0000-0000-000000000001','public', 'uploads/b0000000-0000-0000-0000-000000000001.jpg','image/jpeg',100,10,10,'a.jpg','d9000000-0000-0000-0000-000000000003', true,'Group A', date '2026-01-02', 3),
  ('db000000-0000-0000-0000-000000000002','private','uploads/b0000000-0000-0000-0000-000000000002.jpg','image/jpeg',100,10,10,'a2.jpg','d9000000-0000-0000-0000-000000000003', true,null, null, 0),
  ('db000000-0000-0000-0000-000000000003','private','uploads/b0000000-0000-0000-0000-000000000003.jpg','image/jpeg',100,10,10,'b.jpg','d9000000-0000-0000-0000-000000000005', true,null, null, 0),
  ('db000000-0000-0000-0000-000000000004','private','uploads/b0000000-0000-0000-0000-000000000004.jpg','image/jpeg',100,10,10,'e.jpg','d9000000-0000-0000-0000-000000000002', true,null, null, 0),
  ('db000000-0000-0000-0000-000000000005','private','uploads/b0000000-0000-0000-0000-000000000005.jpg','image/jpeg',100,10,10,'n.jpg', null, true,null, null, 0),
  ('db000000-0000-0000-0000-000000000006','private','uploads/c0000000-0000-0000-0000-0000000000a3.png','image/png',100,10,10,'claimed.png','d9000000-0000-0000-0000-000000000005', true,null, null, 0),
  ('db000000-0000-0000-0000-000000000007','public', 'uploads/b0000000-0000-0000-0000-000000000007.jpg','image/jpeg',100,10,10,'pb.jpg','d9000000-0000-0000-0000-000000000005', true,null, null, 0),
  ('db000000-0000-0000-0000-000000000008','public', 'uploads/b0000000-0000-0000-0000-000000000008.jpg','image/jpeg',100,10,10,'pe.jpg','d9000000-0000-0000-0000-000000000002', true,null, null, 0),
  ('db000000-0000-0000-0000-000000000009','public', 'uploads/B0000000-0000-0000-0000-000000000009.JPG','image/jpeg',100,10,10,'legacy-pub.JPG', null, true,null, null, 0),
  ('db000000-0000-0000-0000-00000000000a','private','uploads/D0000000-0000-0000-0000-00000000000a.bin','image/jpeg',100,10,10,'legacy-priv.jpg','d9000000-0000-0000-0000-000000000003', true,null, null, 0);

-- Objects already uploaded to Storage (step 1 of replaceMediaAction). Contract-shaped replacement objects first.
insert into storage.objects (bucket_id, name) values
  ('media-public', 'uploads/c0000000-0000-0000-0000-000000000002.png'),
  ('media-public', 'uploads/c0000000-0000-0000-0000-000000000004.png'),
  ('media-private','uploads/c0000000-0000-0000-0000-0000000000a1.png'),
  ('media-private','uploads/c0000000-0000-0000-0000-0000000000a2.webp'),
  ('media-private','uploads/c0000000-0000-0000-0000-0000000000a3.png'),
  ('media-private','uploads/c0000000-0000-0000-0000-0000000000a4.png'),
  -- objects that EXIST in the row's bucket but have names the contract rejects: only the path-contract rule rejects them
  ('media-private','elsewhere/c0000000-0000-0000-0000-0000000000a1.png'),
  ('media-private','uploads/../c0000000-0000-0000-0000-0000000000a1.png'),
  ('media-private','uploads/not-a-uuid.png'),
  ('media-private','uploads/x/c0000000-0000-0000-0000-0000000000a1.png'),
  ('media-private','uploads/C0000000-0000-0000-0000-0000000000A1.png'),
  ('media-private','uploads/c0000000-0000-0000-0000-0000000000a1.bin'),
  ('media-private','uploads/c0000000-0000-0000-0000-0000000000a1.PNG'),
  ('media-private','uploads/c0000000-0000-0000-0000-0000000000a1.jpeg'),
  ('media-private','uploads/c0000000-0000-0000-0000-0000000000a1.jpg'),
  ('media-public', 'uploads/C0000000-0000-0000-0000-000000000002.png'),
  ('media-public', 'anything/else.bin');
grant select, insert, update, delete on storage.objects to anon, authenticated;

create table public.__gr_fail (msg text);
grant all on public.__gr_fail to public;
create function public.__gr_as(actor text) returns void language plpgsql as $f$
declare uid text := case actor
    when 'admin' then 'd9000000-0000-0000-0000-000000000001' when 'editor' then 'd9000000-0000-0000-0000-000000000002'
    when 'A' then 'd9000000-0000-0000-0000-000000000003' when 'B' then 'd9000000-0000-0000-0000-000000000005'
    when 'viewer' then 'd9000000-0000-0000-0000-000000000004' else '' end;
begin
  reset role;
  perform set_config('request.jwt.claims', case when uid = '' then '' else json_build_object('sub', uid, 'role', 'authenticated')::text end, true);
  perform set_config('request.jwt.claim.sub', uid, true);
  execute case when actor = 'anon' then 'set local role anon' when actor = 'owner' then 'reset role' else 'set local role authenticated' end;
end $f$;
create function public.__gr_try(stmt text, check_sql text default null) returns text language plpgsql as $f$
declare n bigint; res text; c text;
begin
  begin
    execute stmt; get diagnostics n = row_count; res := 'ok:' || n;
    if check_sql is not null then execute check_sql into c; res := res || '|' || coalesce(c, 'null'); end if;
    raise exception '__gr_undo__' using errcode = 'P0001';
  exception when others then
    if sqlerrm = '__gr_undo__' then return res; end if;
    return 'err:' || sqlstate;
  end;
end $f$;
create function public.__gr_expect(label text, actual text, expected text) returns void language plpgsql as $f$
begin if actual is distinct from expected then insert into public.__gr_fail values (format('%s: got %s, expected %s', label, actual, expected)); end if; end $f$;
grant execute on function public.__gr_as(text), public.__gr_try(text, text), public.__gr_expect(text, text, text) to public;

do $$
declare
  own_pub text := 'db000000-0000-0000-0000-000000000001';  -- PUBLIC, uploaded by A, curated
  own_pv  text := 'db000000-0000-0000-0000-000000000002';  -- PRIVATE, uploaded by A
  other   text := 'db000000-0000-0000-0000-000000000003';  -- PRIVATE, uploaded by B
  edrow   text := 'db000000-0000-0000-0000-000000000004';  -- PRIVATE, uploaded by the editor
  nullup  text := 'db000000-0000-0000-0000-000000000005';  -- PRIVATE, uploader unknown
  pub_b   text := 'db000000-0000-0000-0000-000000000007';  -- PUBLIC, uploaded by B
  pub_ed  text := 'db000000-0000-0000-0000-000000000008';  -- PUBLIC, uploaded by the editor
  leg_pub text := 'db000000-0000-0000-0000-000000000009';  -- LEGACY public row (uppercase uuid + .JPG)
  leg_pv  text := 'db000000-0000-0000-0000-00000000000a';  -- LEGACY private row (.bin path)
  -- exactly what replaceMediaAction sends, for a PRIVATE row (object in media-private) and for a PUBLIC row (object in media-public)
  repl_pv text := $r$storage_path = 'uploads/c0000000-0000-0000-0000-0000000000a1.png', original_filename = 'new.png', mime_type = 'image/png', file_size_bytes = 5000, width = null, height = null$r$;
  repl_pb text := $r$storage_path = 'uploads/c0000000-0000-0000-0000-000000000002.png', original_filename = 'new.png', mime_type = 'image/png', file_size_bytes = 5000, width = null, height = null$r$;
  intact text := $r$(uploaded_by = 'd9000000-0000-0000-0000-000000000003' and bucket = 'private' and content_id is null and display_order = 0
                    and gallery_visible and gallery_group is null and taken_on is null)::text$r$;
  upd text := 'update public.media set %s where id = %L';
  a text; r text; ex text;
begin
  -- ---------------- 1. contributor replaces OWN PRIVATE media: succeeds, and nothing protected moves
  perform public.__gr_as('A');
  perform public.__gr_expect('R1 contributor replaces own private media', public.__gr_try(format(upd, repl_pv, own_pv), 'select '||intact||' from public.media where id = '''||own_pv||''''), 'ok:1|true');
  perform public.__gr_expect('R1b the file fields actually changed', public.__gr_try(format(upd, repl_pv, own_pv), 'select (storage_path = ''uploads/c0000000-0000-0000-0000-0000000000a1.png'' and mime_type = ''image/png'' and file_size_bytes = 5000)::text from public.media where id = '''||own_pv||''''), 'ok:1|true');
  perform public.__gr_expect('R2b replacement text + file fields together on own private media', public.__gr_try(format(upd, repl_pv||$r$, alt_text = 'a', caption = 'b', description = 'c'$r$, own_pv)), 'ok:1');
  perform public.__gr_expect('R2c metadata-only change of a file field on own private media (width)', public.__gr_try(format(upd, 'width = 640', own_pv)), 'ok:1');
  perform public.__gr_expect('R2d boundary: 25 MiB exactly is allowed (webp object)', public.__gr_try(format(upd, $r$storage_path = 'uploads/c0000000-0000-0000-0000-0000000000a2.webp', mime_type = 'image/webp', file_size_bytes = 26214400$r$, own_pv)), 'ok:1');
  perform public.__gr_expect('R2e contributor edits text on a legacy private row it uploaded (path not re-checked)', public.__gr_try(format(upd, $r$alt_text = 'x'$r$, leg_pv)), 'ok:1');

  -- ---------------- 1b. contributors never replace PUBLIC media, not even their own (Option A); text edits stay allowed
  perform public.__gr_expect('R1x contributor replaces own PUBLIC media', public.__gr_try(format(upd, repl_pb, own_pub)), 'err:42501');
  perform public.__gr_expect('R1y contributor changes a file field (width) of own PUBLIC media', public.__gr_try(format(upd, 'width = 640', own_pub)), 'err:42501');
  perform public.__gr_expect('R1z contributor edits text of own PUBLIC media', public.__gr_try(format(upd, $r$alt_text = 'x', caption = 'y'$r$, own_pub)), 'ok:1');

  -- ---------------- 2. contributor cannot replace someone else's media
  foreach r in array array[other, edrow, nullup] loop
    perform public.__gr_expect('R3 contributor A replaces private '||r, public.__gr_try(format(upd, repl_pv, r)), 'err:42501');
  end loop;
  foreach r in array array[pub_b, pub_ed, leg_pub] loop
    perform public.__gr_expect('R3a contributor A replaces public '||r, public.__gr_try(format(upd, repl_pb, r)), 'err:42501');
  end loop;
  perform public.__gr_as('B');
  perform public.__gr_expect('R3b contributor B replaces A''s private media', public.__gr_try(format(upd, repl_pv, own_pv)), 'err:42501');
  perform public.__gr_expect('R3d contributor B replaces own private media', public.__gr_try(format(upd, repl_pv, other)), 'ok:1');
  perform public.__gr_expect('R3e contributor B replaces own PUBLIC media', public.__gr_try(format(upd, repl_pb, pub_b)), 'err:42501');
  perform public.__gr_expect('R9 contributor B edits A''s alt text/caption/description only', public.__gr_try(format(upd, $r$alt_text='x', caption='y', description='z'$r$, own_pv)), 'ok:1');
  perform public.__gr_expect('R9b text + file fields on someone else''s media', public.__gr_try(format(upd, repl_pv||$r$, alt_text='x'$r$, own_pv)), 'err:42501');

  -- ---------------- 3. ownership cannot change, alone or through a replacement
  perform public.__gr_as('A');
  foreach ex in array array['B','null','self'] loop
    r := case ex when 'B' then '''d9000000-0000-0000-0000-000000000005''' when 'null' then 'null' else '''d9000000-0000-0000-0000-000000000003''' end;
    perform public.__gr_expect('R4 A gives away own private media (uploaded_by='||ex||') with replacement', public.__gr_try(format(upd, repl_pv||', uploaded_by = '||r, own_pv)), case ex when 'self' then 'ok:1' else 'err:42501' end);
    perform public.__gr_expect('R4b A changes uploaded_by alone ('||ex||')', public.__gr_try(format(upd, 'uploaded_by = '||r, own_pv)), case ex when 'self' then 'ok:1' else 'err:42501' end);
  end loop;
  perform public.__gr_expect('R4c A claims B''s media by setting uploaded_by = self with a replacement', public.__gr_try(format(upd, repl_pv||$r$, uploaded_by = 'd9000000-0000-0000-0000-000000000003'$r$, other)), 'err:42501');
  perform public.__gr_expect('R4d A claims B''s media (uploaded_by = self) alone', public.__gr_try(format(upd, $r$uploaded_by = 'd9000000-0000-0000-0000-000000000003'$r$, other)), 'err:42501');

  -- ---------------- 4. content association, Gallery curation, bucket and other protected metadata stay protected during a replacement
  foreach ex in array array[
    $r$content_id = 'da000000-0000-0000-0000-000000000001'$r$, 'display_order = 9', 'gallery_visible = false', $r$gallery_group = 'Hijack'$r$,
    'taken_on = current_date', $r$bucket = 'public'$r$, 'created_at = created_at + interval ''1 day''', 'id = gen_random_uuid()'] loop
    perform public.__gr_expect('R5/R6/R7 own private media: replacement + ['||ex||']', public.__gr_try(format(upd, repl_pv||', '||ex, own_pv)), 'err:42501');
    perform public.__gr_expect('R5/R6/R7 own private media: ['||ex||'] alone', public.__gr_try(format(upd, ex, own_pv)), 'err:42501');
  end loop;

  -- ---------------- 5. a replacement must be coherent: the path contract (C3), the object, the file type, the size
  perform public.__gr_expect('R8 path outside uploads/', public.__gr_try(format(upd, $r$storage_path = 'elsewhere/c0000000-0000-0000-0000-0000000000a1.png', mime_type = 'image/png'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R8 path with traversal', public.__gr_try(format(upd, $r$storage_path = 'uploads/../c0000000-0000-0000-0000-0000000000a1.png', mime_type = 'image/png'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R8 path without a uuid stem', public.__gr_try(format(upd, $r$storage_path = 'uploads/not-a-uuid.png', mime_type = 'image/png'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R8 nested path', public.__gr_try(format(upd, $r$storage_path = 'uploads/x/c0000000-0000-0000-0000-0000000000a1.png', mime_type = 'image/png'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R8c UPPERCASE uuid', public.__gr_try(format(upd, $r$storage_path = 'uploads/C0000000-0000-0000-0000-0000000000A1.png', mime_type = 'image/png'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R8c .bin extension (no bin fallback)', public.__gr_try(format(upd, $r$storage_path = 'uploads/c0000000-0000-0000-0000-0000000000a1.bin', mime_type = 'image/png'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R8c uppercase extension .PNG', public.__gr_try(format(upd, $r$storage_path = 'uploads/c0000000-0000-0000-0000-0000000000a1.PNG', mime_type = 'image/png'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R8c .jpeg extension (the contract is .jpg)', public.__gr_try(format(upd, $r$storage_path = 'uploads/c0000000-0000-0000-0000-0000000000a1.jpeg', mime_type = 'image/jpeg'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R8c extension does not match the MIME type (.png path, image/jpeg)', public.__gr_try(format(upd, $r$storage_path = 'uploads/c0000000-0000-0000-0000-0000000000a1.png', mime_type = 'image/jpeg'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R8c matching pair .jpg + image/jpeg is accepted', public.__gr_try(format(upd, $r$storage_path = 'uploads/c0000000-0000-0000-0000-0000000000a1.jpg', mime_type = 'image/jpeg'$r$, own_pv)), 'ok:1');
  perform public.__gr_expect('R8 object not uploaded', public.__gr_try(format(upd, $r$storage_path = 'uploads/c0000000-0000-0000-0000-0000000000ff.png', mime_type = 'image/png'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R8 object exists only in the OTHER bucket (private row -> public object)', public.__gr_try(format(upd, $r$storage_path = 'uploads/c0000000-0000-0000-0000-000000000004.png', mime_type = 'image/png'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R8 svg', public.__gr_try(format(upd, $r$mime_type = 'image/svg+xml'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R8 video', public.__gr_try(format(upd, $r$mime_type = 'video/mp4'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R8 null mime', public.__gr_try(format(upd, 'mime_type = null', own_pv)), 'err:23514');
  perform public.__gr_expect('R8 a file-type change on a legacy (non-contract) row is refused for non-trusted callers', public.__gr_try(format(upd, $r$mime_type = 'image/png'$r$, leg_pv)), 'err:23514');
  perform public.__gr_expect('R8 size 0', public.__gr_try(format(upd, 'file_size_bytes = 0', own_pv)), 'err:23514');
  perform public.__gr_expect('R8 size over 25 MiB', public.__gr_try(format(upd, 'file_size_bytes = 26214401', own_pv)), 'err:23514');
  perform public.__gr_expect('R8 size null', public.__gr_try(format(upd, 'file_size_bytes = null', own_pv)), 'err:23514');
  perform public.__gr_expect('R10 path already claimed by another media row', public.__gr_try(format(upd, $r$storage_path = 'uploads/c0000000-0000-0000-0000-0000000000a3.png', mime_type = 'image/png'$r$, own_pv)), 'err:23505');

  -- ---------------- 6. viewers and anonymous users cannot update at all
  foreach a in array array['viewer','anon'] loop
    perform public.__gr_as(a);
    perform public.__gr_expect('R12 '||a||' replacement', public.__gr_try(format(upd, repl_pv, own_pv)), 'ok:0');
  end loop;

  -- ---------------- 7. editors: private replacement yes (contract still binds); public replacement NEVER
  perform public.__gr_as('editor');
  foreach r in array array[own_pv, other, edrow, nullup] loop
    perform public.__gr_expect('R11 editor replaces private '||r, public.__gr_try(format(upd, repl_pv, r)), 'ok:1');
  end loop;
  foreach r in array array[own_pub, pub_b, pub_ed, leg_pub] loop
    perform public.__gr_expect('R11a editor replaces PUBLIC '||r, public.__gr_try(format(upd, repl_pb, r)), 'err:42501');
    perform public.__gr_expect('R11a editor changes a file field (width) of PUBLIC '||r, public.__gr_try(format(upd, 'width = 1', r)), 'err:42501');
  end loop;
  perform public.__gr_expect('R11b editor private replacement with a non-contract path (bound by C3, no longer exempt)', public.__gr_try(format(upd, $r$storage_path = 'anything/else.bin', mime_type = 'video/mp4'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R11b editor private replacement, uppercase uuid', public.__gr_try(format(upd, $r$storage_path = 'uploads/C0000000-0000-0000-0000-0000000000A1.png', mime_type = 'image/png'$r$, own_pv)), 'err:23514');
  perform public.__gr_expect('R11c editor changes Gallery curation on a public row (unchanged ability)', public.__gr_try(format(upd, $r$gallery_visible = false, gallery_group = 'G2', taken_on = current_date$r$, own_pub)), 'ok:1');
  perform public.__gr_expect('R11c editor changes uploaded_by (unchanged ability)', public.__gr_try(format(upd, $r$uploaded_by = 'd9000000-0000-0000-0000-000000000005'$r$, own_pv)), 'ok:1');
  perform public.__gr_expect('R11c editor edits text of public media', public.__gr_try(format(upd, $r$alt_text = 'x'$r$, own_pub)), 'ok:1');
  perform public.__gr_expect('R11d editor cannot change bucket (either direction)', public.__gr_try(format(upd, $r$bucket = 'private'$r$, own_pub)), 'err:42501');
  perform public.__gr_expect('R11d editor cannot promote private media', public.__gr_try(format(upd, $r$bucket = 'public'$r$, other)), 'err:42501');

  -- ---------------- 8. admins: may replace public and private media; the contract binds them too (D-18); promotion of legacy rows works
  perform public.__gr_as('admin');
  foreach r in array array[own_pub, pub_b, pub_ed] loop
    perform public.__gr_expect('R14 admin replaces PUBLIC '||r, public.__gr_try(format(upd, repl_pb, r)), 'ok:1');
  end loop;
  foreach r in array array[own_pv, other, edrow, nullup] loop
    perform public.__gr_expect('R14 admin replaces private '||r, public.__gr_try(format(upd, repl_pv, r)), 'ok:1');
  end loop;
  perform public.__gr_expect('R14a D-18: admin public replacement with a non-contract path', public.__gr_try(format(upd, $r$storage_path = 'anything/else.bin', mime_type = 'image/png'$r$, own_pub)), 'err:23514');
  perform public.__gr_expect('R14a D-18: admin public replacement with an uppercase uuid', public.__gr_try(format(upd, $r$storage_path = 'uploads/C0000000-0000-0000-0000-000000000002.png', mime_type = 'image/png'$r$, own_pub)), 'err:23514');
  perform public.__gr_expect('R14a D-18: admin public replacement, extension does not match the type', public.__gr_try(format(upd, $r$storage_path = 'uploads/c0000000-0000-0000-0000-000000000002.png', mime_type = 'image/webp'$r$, own_pub)), 'err:23514');
  perform public.__gr_expect('R14b admin repairing a legacy row to the contract path works', public.__gr_try(format(upd, repl_pb, leg_pub)), 'ok:1');
  perform public.__gr_expect('R14c admin edits text of a legacy public row (path not re-checked)', public.__gr_try(format(upd, $r$alt_text = 'x'$r$, leg_pub)), 'ok:1');
  perform public.__gr_expect('R14d PROMOTION of a legacy private row (path unchanged, bucket only) still works for an admin', public.__gr_try(format(upd, $r$bucket = 'public'$r$, leg_pv), 'select bucket::text || ''|'' || storage_path from public.media where id = '''||leg_pv||''''), 'ok:1|public|uploads/D0000000-0000-0000-0000-00000000000a.bin');
  perform public.__gr_expect('R14e admin can change bucket public -> private', public.__gr_try(format(upd, $r$bucket = 'private'$r$, own_pub)), 'ok:1');
  perform public.__gr_expect('R14f admin changes Gallery curation', public.__gr_try(format(upd, $r$gallery_visible = false, gallery_group = 'G2', taken_on = current_date$r$, own_pub)), 'ok:1');

  -- ---------------- 9. trusted contexts (owner / SQL editor) stay exempt: an owner can still repair or insert any shape
  perform public.__gr_as('owner');
  perform public.__gr_expect('R15 owner (trusted) sets a non-contract path', public.__gr_try(format(upd, $r$storage_path = 'anything/else.bin', mime_type = 'video/mp4'$r$, own_pub)), 'ok:1');
  perform public.__gr_expect('R15 owner (trusted) inserts a public legacy-shaped row', public.__gr_try($r$insert into public.media (bucket, storage_path, mime_type) values ('public', 'legacy/odd name.bin', 'image/jpeg')$r$), 'ok:1');
  reset role;
end $$;

-- ---------------- 10. a refused replacement leaves the row untouched; Storage cleanup facts (private bucket)
do $$
declare before text; after text; n int; obj text := 'uploads/c0000000-0000-0000-0000-0000000000a4.png';
begin
  select md5(to_jsonb(m)::text) into before from public.media m where id = 'db000000-0000-0000-0000-000000000002';
  perform public.__gr_as('B');
  begin
    update public.media set storage_path = 'uploads/c0000000-0000-0000-0000-0000000000a4.png', mime_type = 'image/png', file_size_bytes = 5,
      original_filename = 'x.png', width = null, height = null where id = 'db000000-0000-0000-0000-000000000002';
  exception when others then null; end;
  reset role;
  select md5(to_jsonb(m)::text) into after from public.media m where id = 'db000000-0000-0000-0000-000000000002';
  perform public.__gr_expect('R13 refused replacement leaves the media row unchanged', (before = after)::text, 'true');
  -- the already-uploaded object is untouched by the database refusal ...
  select count(*) into n from storage.objects where bucket_id = 'media-private' and name = obj;
  perform public.__gr_expect('R13 object still present after a refused replacement (DB never deletes objects)', n::text, '1');
  -- ... and it is unclaimed, so the cleanup cron's rule (object under uploads/ with no media row, older than 24 h) would collect it
  select count(*) into n from storage.objects o where o.bucket_id = 'media-private' and o.name = obj
     and not exists (select 1 from public.media m where m.bucket = 'private' and m.storage_path = o.name);
  perform public.__gr_expect('R13 refused replacement''s object is unclaimed (cron-collectable)', n::text, '1');
  -- a contributor cannot delete Storage objects (media_private_delete is editor/admin, unchanged by M8), so the action's own
  -- compensating remove() cannot clean up after a refusal: the action checks ownership BEFORE uploading (scripts/test-media-replace.mjs)
  -- Supabase's storage.protect_delete() trigger refuses direct DELETEs on storage.objects (42501) unless storage.allow_delete_query = 'true',
  -- which the Storage API sets (transaction-local) before deleting as the signed-in role; set it so the RLS policies decide the outcome.
  perform set_config('storage.allow_delete_query', 'true', true);
  perform public.__gr_as('A');
  delete from storage.objects where bucket_id = 'media-private' and name = obj;
  get diagnostics n = row_count;
  perform public.__gr_expect('R13 contributor cannot delete the private object (policy unchanged)', n::text, '0');
  perform public.__gr_as('editor');
  delete from storage.objects where bucket_id = 'media-private' and name = obj;
  get diagnostics n = row_count;
  perform public.__gr_expect('R13 editor can delete the private object (policy unchanged)', n::text, '1');
  reset role;
end $$;

do $$
declare f text;
begin
  select string_agg(msg, E'\n  ') into f from public.__gr_fail;
  if f is not null then raise exception E'gallery/media replacement test FAILED:\n  %', f; end if;
  raise notice 'gallery_media_replacement: PASS (M7R: contributors replace only own private media; editors never public; admins bound by the path contract; legacy promotion intact; trusted contexts exempt)';
end $$;
rollback;
