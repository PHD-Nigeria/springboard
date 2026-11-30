-- Edition PDFs: close the contributor read gap in the edition-pdfs Storage SELECT policy.
--
-- Finding (see docs/release/edition-pdf-storage-security.md): migration 20261124010000 defined
--   edition_pdfs_read as  is_editor_or_admin()  OR  exists (select 1 from publications p where p.pdf_path = objects.name)
-- relying on the caller's publications RLS to limit the match to publicly visible editions. That is true for an
-- anonymous visitor, but publications_select ALSO lets every contributor read unpublished publications
-- (status = 'published' OR scheduled-and-due OR is_contributor_or_above()). A contributor therefore matched the
-- subquery for a draft, archived or future-scheduled edition and could obtain a signed link to its PDF.
--
-- Fix: the public branch states the public-visibility rule itself, so it no longer depends on who the caller is or on
-- how publications RLS is written (RLS and this predicate are ANDed, so tightening either only narrows access):
--   * editors and administrators: every PDF in the bucket (is_editor_or_admin(): SECURITY DEFINER, pinned search_path,
--     false for anonymous callers and for viewers/contributors);
--   * everyone else (anonymous visitors, signed-in viewers, contributors): only an object whose name is EXACTLY the
--     pdf_path of an edition that is published, or scheduled with a publish time that has passed.
-- Contributors are deliberately NOT included: they get the same access as the public.
-- The 60-second signed link flow and the /archive/pdf/<slug> visibility check are unchanged. No service-role key.
--
-- Safe to rerun: drop policy if exists + create policy in one transaction; no data, bucket or object is touched.
-- The migration refuses to run (fail closed) if the bucket is public, because a public bucket would serve any known
-- URL regardless of this policy. It only reads bucket metadata.
--
-- Rollback (re-creates the PREVIOUS policy, which re-opens the contributor gap; see
-- supabase/rollbacks/20261126000000_edition_pdfs_read_policy_public_only.rollback.sql).

do $$
begin
  if exists (select 1 from storage.buckets where id = 'edition-pdfs' and public) then
    raise exception 'edition-pdfs bucket is public; make it private before applying this policy (a public bucket ignores Storage read policies for object URLs).';
  end if;
end $$;

drop policy if exists edition_pdfs_read on storage.objects;
create policy edition_pdfs_read
  on storage.objects for select
  using (
    bucket_id = 'edition-pdfs'
    and (
      public.is_editor_or_admin()
      or exists (
        select 1
        from public.publications p
        where p.pdf_path = storage.objects.name
          and (
            p.status = 'published'
            or (p.status = 'scheduled' and p.publish_at is not null and p.publish_at <= now())
          )
      )
    )
  );
