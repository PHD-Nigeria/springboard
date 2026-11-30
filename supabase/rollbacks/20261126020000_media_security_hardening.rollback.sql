-- Rollback for 20261126020000_media_security_hardening.sql. RE-OPENS findings G1-G4 (private media rows readable by
-- anonymous users, contributor over-edit, sub-less exemption, contributor insert curation). Use only as a stop-gap.
-- Before running: capture the live media_select and trigger function texts (verification pack P02) and compare them with
-- the repository texts restored below. No table data is touched.
begin;

drop trigger if exists media_enforce_contributor_scope on public.media;

-- Original text from 20260812011100_rls_policies.sql
drop policy if exists media_select on public.media;
create policy media_select
  on public.media for select
  using (
    content_id is null
    or exists (
      select 1 from public.content c
      where c.id = media.content_id
        and (
          c.status = 'published'
          or (c.status = 'scheduled' and c.publish_at <= now())
          or c.created_by = auth.uid()
          or public.is_editor_or_admin()
        )
    )
  );

-- Original text from 20260814010000_media_admin_only_delete_and_promote.sql
create or replace function public.prevent_media_bucket_change()
returns trigger
language plpgsql
as $$
begin
  if new.bucket is distinct from old.bucket then
    -- See prevent_role_self_escalation for why auth.uid() is null is
    -- exempted: direct/service-role contexts are trusted by definition and
    -- are not skipped by triggers even when they bypass RLS.
    if auth.uid() is not null and not public.is_admin() then
      raise exception 'Only an admin can change a media item''s bucket.'
        using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

-- Original text from 20261124020000_gallery_media_metadata.sql
create or replace function public.prevent_gallery_curation_by_contributor()
returns trigger
language plpgsql
as $$
begin
  if (new.gallery_visible is distinct from old.gallery_visible
      or new.gallery_group is distinct from old.gallery_group
      or new.taken_on is distinct from old.taken_on) then
    -- auth.uid() is null for direct/service-role contexts, which are trusted (same reasoning as
    -- prevent_media_bucket_change / prevent_role_self_escalation).
    if auth.uid() is not null and not public.is_editor_or_admin() then
      raise exception 'Only an editor or admin can change a photograph''s Gallery settings.'
        using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

drop function if exists public.media_enforce_contributor_scope();
drop function if exists public.media_is_trusted_context();
commit;
