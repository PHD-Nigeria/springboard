-- Behavioural test of publications_pdf_path_unique. DISPOSABLE DATABASES ONLY (see scripts/test-edition-pdf-policy.mjs).
-- Writes fixtures inside a transaction that is rolled back. Failed expectations raise (non-zero exit).
\set ON_ERROR_STOP on
begin;

do $$
begin
  if not exists (select 1 from pg_indexes where schemaname='public' and indexname='publications_pdf_path_unique'
                 and indexdef ilike '%unique%' and indexdef ilike '%(pdf_path)%' and indexdef ilike '%pdf_path is not null%') then
    raise exception 'publications_pdf_path_unique (partial unique index on pdf_path where not null) is missing';
  end if;
end $$;

insert into public.publications (id, slug, title, status, pdf_path) values
  ('f1111111-0000-0000-0000-000000000001','rc2-uq-a','A','published','editions/ffffffff-0000-0000-0000-000000000001.pdf'),
  ('f1111111-0000-0000-0000-000000000002','rc2-uq-b','B','draft',    null),
  ('f1111111-0000-0000-0000-000000000003','rc2-uq-c','C','published',null);   -- several NULLs are allowed

do $$
declare ok boolean;
begin
  -- 1. insert of a duplicate path is rejected
  ok := false;
  begin
    insert into public.publications (id, slug, title, status, pdf_path)
    values ('f1111111-0000-0000-0000-000000000004','rc2-uq-d','D','draft','editions/ffffffff-0000-0000-0000-000000000001.pdf');
  exception when unique_violation then ok := true; end;
  if not ok then raise exception 'duplicate pdf_path insert was accepted'; end if;

  -- 2. re-pointing another edition at an existing path is rejected
  ok := false;
  begin
    update public.publications set pdf_path = 'editions/ffffffff-0000-0000-0000-000000000001.pdf' where slug = 'rc2-uq-b';
  exception when unique_violation then ok := true; end;
  if not ok then raise exception 'update to a duplicate pdf_path was accepted'; end if;

  -- 3. re-saving the same path on the same edition is fine
  update public.publications set pdf_path = 'editions/ffffffff-0000-0000-0000-000000000001.pdf' where slug = 'rc2-uq-a';

  -- 4. NULL paths may repeat (B and C both NULL; set another to NULL as well)
  update public.publications set pdf_path = null where slug = 'rc2-uq-b';

  -- 5. detaching frees the path for another edition
  update public.publications set pdf_path = null where slug = 'rc2-uq-a';
  update public.publications set pdf_path = 'editions/ffffffff-0000-0000-0000-000000000001.pdf' where slug = 'rc2-uq-b';

  -- 6. exact-text equality: a case variant is a different object and is allowed (matches Storage's case-sensitive names)
  update public.publications set pdf_path = 'editions/FFFFFFFF-0000-0000-0000-000000000001.pdf' where slug = 'rc2-uq-c';

  -- 7. the format check still applies
  ok := false;
  begin
    update public.publications set pdf_path = 'editions/not-a-uuid.pdf' where slug = 'rc2-uq-a';
  exception when check_violation then ok := true; end;
  if not ok then raise exception 'pdf_path format check no longer enforced'; end if;

  raise notice 'publications_pdf_path_unique: PASS (duplicate insert/update rejected; NULLs, re-save, detach/reuse, case variant allowed)';
end $$;
rollback;
