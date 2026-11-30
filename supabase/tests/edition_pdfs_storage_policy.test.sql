-- Behavioural test of the edition-pdfs Storage SELECT policy (edition_pdfs_read).
--
-- DISPOSABLE DATABASES ONLY (a local Supabase or a scratch PostgreSQL with this repo's migrations applied, including
-- 20261126000000_edition_pdfs_read_policy_public_only.sql). Never run it against a hosted project: although it
-- finishes with ROLLBACK, it writes fixtures (fictional users, editions and storage rows) inside its transaction.
-- Run with:  npm run test:edition-pdf-policy   (see scripts/test-edition-pdf-policy.mjs for the safety checks).
--
-- It simulates each actor the way PostgREST/Storage does for RLS: `set local role anon|authenticated` plus the JWT
-- claims that auth.uid() reads. That reproduces PostgreSQL's policy evaluation; it is NOT a real Supabase login or a
-- Storage HTTP call, so Preview must still be checked separately (docs/release/edition-pdf-storage-security.md).
-- Any failed expectation raises an exception (non-zero exit); success ends with a PASS notice.

\set ON_ERROR_STOP on
begin;

-- ---- fixtures: fictional users with the four relevant roles ------------------------------------------------------
insert into auth.users (id, email) values
  ('d0000000-0000-0000-0000-000000000001', 'rc2-pdf-test-admin@invalid.example'),
  ('d0000000-0000-0000-0000-000000000002', 'rc2-pdf-test-editor@invalid.example'),
  ('d0000000-0000-0000-0000-000000000003', 'rc2-pdf-test-contributor@invalid.example'),
  ('d0000000-0000-0000-0000-000000000004', 'rc2-pdf-test-viewer@invalid.example');
update public.profiles set role = 'admin'       where id = 'd0000000-0000-0000-0000-000000000001';
update public.profiles set role = 'editor'      where id = 'd0000000-0000-0000-0000-000000000002';
update public.profiles set role = 'contributor' where id = 'd0000000-0000-0000-0000-000000000003';
update public.profiles set role = 'viewer'      where id = 'd0000000-0000-0000-0000-000000000004';

-- ---- fixtures: one edition per state, each with its own PDF object ----------------------------------------------
insert into public.publications (id, slug, title, status, publish_at, pdf_path) values
  ('d1111111-0000-0000-0000-000000000001','rc2-pdf-test-published','RC2 test published','published',null,'editions/dddddddd-0000-0000-0000-000000000001.pdf'),
  ('d1111111-0000-0000-0000-000000000002','rc2-pdf-test-sched-due','RC2 test scheduled due','scheduled', now() - interval '1 hour','editions/dddddddd-0000-0000-0000-000000000002.pdf'),
  ('d1111111-0000-0000-0000-000000000003','rc2-pdf-test-sched-future','RC2 test scheduled future','scheduled', now() + interval '1 day','editions/dddddddd-0000-0000-0000-000000000003.pdf'),
  ('d1111111-0000-0000-0000-000000000004','rc2-pdf-test-draft','RC2 test draft','draft',null,'editions/dddddddd-0000-0000-0000-000000000004.pdf'),
  ('d1111111-0000-0000-0000-000000000005','rc2-pdf-test-archived','RC2 test archived','archived',null,'editions/dddddddd-0000-0000-0000-000000000005.pdf'),
  ('d1111111-0000-0000-0000-000000000006','rc2-pdf-test-nopdf','RC2 test published without PDF','published',null,null),
  ('d1111111-0000-0000-0000-000000000007','rc2-pdf-test-sched-nodate','RC2 test scheduled without date','scheduled',null,'editions/dddddddd-0000-0000-0000-000000000007.pdf');
insert into storage.objects (bucket_id, name) values
  ('edition-pdfs','editions/dddddddd-0000-0000-0000-000000000001.pdf'),
  ('edition-pdfs','editions/dddddddd-0000-0000-0000-000000000002.pdf'),
  ('edition-pdfs','editions/dddddddd-0000-0000-0000-000000000003.pdf'),
  ('edition-pdfs','editions/dddddddd-0000-0000-0000-000000000004.pdf'),
  ('edition-pdfs','editions/dddddddd-0000-0000-0000-000000000005.pdf'),
  ('edition-pdfs','editions/dddddddd-0000-0000-0000-000000000007.pdf'),
  ('edition-pdfs','editions/eeeeeeee-0000-0000-0000-000000000099.pdf'),        -- orphan: attached to no edition
  ('edition-pdfs','editions/dddddddd-0000-0000-0000-000000000001.pdf.bak'),    -- near match of a public path (not equal)
  ('edition-pdfs','editions/DDDDDDDD-0000-0000-0000-000000000001.pdf');        -- case variant of a public path (not equal)
-- a different, policy-less bucket holding objects whose names equal a public and a non-public edition path:
-- edition_pdfs_read must be scoped to its own bucket and expose neither (to anyone, editors included)
insert into storage.buckets (id, name, public) values ('rc2-other-private', 'rc2-other-private', false);
insert into storage.objects (bucket_id, name) values
  ('rc2-other-private','editions/dddddddd-0000-0000-0000-000000000001.pdf'),
  ('rc2-other-private','editions/dddddddd-0000-0000-0000-000000000004.pdf');

-- ---- test harness (rolled back with everything else) -------------------------------------------------------------
create table public.__rc2_expect (actor text, label text, path text, expected boolean);
create table public.__rc2_fail (msg text);
grant all on public.__rc2_expect, public.__rc2_fail to public;

insert into public.__rc2_expect
select a.actor, l.label, l.path,
       case when l.label = 'nopdf_edition_has_no_object' then false
            when a.actor in ('editor','admin') then true else l.public_visible end
from (values ('anon'),('viewer'),('contributor'),('editor'),('admin')) as a(actor)
cross join (values
  ('published',     'editions/dddddddd-0000-0000-0000-000000000001.pdf', true),
  ('sched_due',     'editions/dddddddd-0000-0000-0000-000000000002.pdf', true),
  ('sched_future',  'editions/dddddddd-0000-0000-0000-000000000003.pdf', false),
  ('draft',         'editions/dddddddd-0000-0000-0000-000000000004.pdf', false),
  ('archived',      'editions/dddddddd-0000-0000-0000-000000000005.pdf', false),
  ('sched_nodate',  'editions/dddddddd-0000-0000-0000-000000000007.pdf', false),
  ('orphan',        'editions/eeeeeeee-0000-0000-0000-000000000099.pdf', false),
  ('near_match_bak','editions/dddddddd-0000-0000-0000-000000000001.pdf.bak', false),
  ('case_variant',  'editions/DDDDDDDD-0000-0000-0000-000000000001.pdf', false),
  ('nopdf_edition_has_no_object', 'editions/dddddddd-0000-0000-0000-000000000006.pdf', false)
) as l(label, path, public_visible);

create function public.__rc2_run(phase text) returns void language plpgsql as $f$
declare
  r record; n int; sub text; rl text;
  expected_count int;
begin
  for r in select * from (values ('anon',''),('viewer','d0000000-0000-0000-0000-000000000004'),
                                  ('contributor','d0000000-0000-0000-0000-000000000003'),
                                  ('editor','d0000000-0000-0000-0000-000000000002'),
                                  ('admin','d0000000-0000-0000-0000-000000000001')) as t(actor, uid)
  loop
    rl := case when r.actor = 'anon' then 'anon' else 'authenticated' end;
    perform set_config('request.jwt.claims', case when r.actor = 'anon' then '' else json_build_object('sub', r.uid, 'role', 'authenticated')::text end, true);
    perform set_config('request.jwt.claim.sub', r.uid, true);
    execute format('set local role %I', rl);
    declare e record; begin
      for e in select * from public.__rc2_expect x where x.actor = r.actor loop
        select count(*) into n from storage.objects o where o.bucket_id = 'edition-pdfs' and o.name = e.path;
        if (n > 0) is distinct from e.expected then
          insert into public.__rc2_fail values (format('[%s] %s can%s see %s (%s) - expected %s', phase, r.actor, case when n > 0 then '' else 'not' end, e.label, e.path, case when e.expected then 'visible' else 'hidden' end));
        end if;
      end loop;
      -- what a list() call can enumerate among the fixture objects
      select count(*) into n from storage.objects o where o.bucket_id = 'edition-pdfs' and (lower(o.name) like 'editions/dddddddd-0000-%' or o.name = 'editions/eeeeeeee-0000-0000-0000-000000000099.pdf');
      select count(*) filter (where expected) into expected_count from public.__rc2_expect x where x.actor = r.actor and label not in ('nopdf_edition_has_no_object');
      if n <> expected_count then
        insert into public.__rc2_fail values (format('[%s] %s can list %s fixture objects - expected %s', phase, r.actor, n, expected_count));
      end if;
      select count(*) into n from storage.objects o where o.bucket_id = 'rc2-other-private';
      if n <> 0 then
        insert into public.__rc2_fail values (format('[%s] %s can see %s object(s) in another bucket through edition_pdfs_read', phase, r.actor, n));
      end if;
    end;
    reset role;
  end loop;
end $f$;
grant execute on function public.__rc2_run(text) to public;

-- ---- 1. policy shape ---------------------------------------------------------------------------------------------
do $$
declare q text; c int;
begin
  select count(*), max(qual) into c, q from pg_policies where schemaname='storage' and tablename='objects' and policyname='edition_pdfs_read';
  if c <> 1 then raise exception 'expected exactly one edition_pdfs_read policy, found %', c; end if;
  if q ilike '%is_contributor_or_above%' then raise exception 'edition_pdfs_read must not use is_contributor_or_above(): %', q; end if;
  if q not ilike '%is_editor_or_admin%' then raise exception 'edition_pdfs_read must allow editors/admins via is_editor_or_admin(): %', q; end if;
  if q not ilike '%bucket_id = ''edition-pdfs''%' then raise exception 'edition_pdfs_read must be scoped to bucket_id = edition-pdfs: %', q; end if;
  if q not ilike '%published%' or q not ilike '%scheduled%' or q not ilike '%publish_at%' then raise exception 'edition_pdfs_read must state the public-visibility rule itself: %', q; end if;
  if exists (select 1 from pg_policies where schemaname='storage' and tablename='objects' and cmd in ('SELECT','ALL') and policyname like 'edition_pdfs%' and policyname <> 'edition_pdfs_read') then
    raise exception 'unexpected extra SELECT/ALL policy on the edition-pdfs bucket';
  end if;
  if exists (select 1 from storage.buckets where id='edition-pdfs' and public) then raise exception 'edition-pdfs bucket must be private'; end if;
end $$;

-- ---- 2. matrix: every actor x every edition state -----------------------------------------------------------------
do $$ begin perform public.__rc2_run('initial'); end $$;

-- ---- 3. state transitions follow the public rule (as the owner role, then re-check) ---------------------------------
update public.publications set status = 'published' where slug = 'rc2-pdf-test-draft';
update public.__rc2_expect set expected = true where label = 'draft';
do $$ begin perform public.__rc2_run('draft published'); end $$;
update public.publications set status = 'archived' where slug = 'rc2-pdf-test-draft';
update public.__rc2_expect set expected = (actor in ('editor','admin')) where label = 'draft';
do $$ begin perform public.__rc2_run('draft archived again'); end $$;
update public.publications set publish_at = now() - interval '1 minute' where slug = 'rc2-pdf-test-sched-future';
update public.__rc2_expect set expected = true where label = 'sched_future';
do $$ begin perform public.__rc2_run('scheduled becomes due'); end $$;
update public.publications set pdf_path = null where slug = 'rc2-pdf-test-published';
update public.__rc2_expect set expected = (actor in ('editor','admin')) where label = 'published';
do $$ begin perform public.__rc2_run('PDF detached from a published edition'); end $$;

-- ---- verdict -------------------------------------------------------------------------------------------------------
do $$
declare f text;
begin
  select string_agg(msg, E'\n  ') into f from public.__rc2_fail;
  if f is not null then raise exception E'edition_pdfs_read FAILED:\n  %', f; end if;
  raise notice 'edition_pdfs_read: PASS (5 actors x 10 cases, 4 state transitions, policy shape)';
end $$;
rollback;
