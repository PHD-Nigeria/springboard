-- RC2 Gallery / media security hardening (findings G1-G4; see docs/release/gallery-media-security-findings.md).
-- Separate from the edition-PDF remediation (20261126000000, 20261126010000), which this file does not touch.
-- Requires 20261124020000_gallery_media_metadata.sql (Gallery columns and trigger).
--
-- G1  media_select: private-bucket rows were readable by everyone whose row had no owning content (content_id is null).
--     New rule: editors/admins read every row; everyone else reads a row only if it is in the PUBLIC bucket or they are
--     contributor+ (the private library is staff-only), AND the row is not attached to content they cannot see
--     (published, scheduled-and-due, or created by them). Public Gallery rows stay readable by anonymous visitors.
-- G2  Contributors (and any other non-editor caller) may change ONLY: alt_text, caption, description on any row they can
--     update, and the file-replacement fields (storage_path, mime_type, file_size_bytes, width, height, original_filename)
--     on a row THEY uploaded (old.uploaded_by = auth.uid()). Every other column, including uploaded_by, content_id, bucket,
--     display_order, the Gallery curation fields and any column added later, is protected (allow-list, not deny-list). The
--     trigger compares the complete old and new rows, so ownership cannot be transferred through a replacement.
--     A replacement must also be coherent: the new path is a flat uploads/<uuid>.<ext> object that exists in the row's own
--     bucket, an allowed image type, and a size within the bucket's 25 MiB limit.
-- G3  The `auth.uid() is null` exemption in the media triggers is kept for trusted database contexts only and no longer
--     applies to the anon/authenticated roles (see media_is_trusted_context below).
-- G4  Contributors cannot assign Gallery curation values or structural fields on INSERT. A contributor upload still takes
--     the column defaults, so gallery_visible stays true (automatic Gallery visibility for new uploads, as intended).
--
-- Replacement workflow: replaceMediaAction (src/lib/admin/media-actions.ts) is preserved for contributors on their OWN uploads.
-- A contributor replacing a file uploaded by someone else is now refused by the database (and, before any upload happens, by
-- the action's ownership check). Editors and admins are unrestricted. A row whose uploaded_by is null (uploader account
-- deleted) can be replaced by editors/admins only.
--
-- Rerun safety: create or replace / drop ... if exists + create, inside one explicit transaction. Nothing in a table is changed
-- (no row, bucket, object, grant or other policy). Guards below abort, changing nothing, if the database is not in the
-- expected state.
-- Rollback: supabase/rollbacks/20261126020000_media_security_hardening.rollback.sql (capture the live media_select and
-- trigger function texts first; the rollback restores the repository texts).

begin;

do $$
declare other text;
begin
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'media' and column_name in ('description', 'gallery_visible')
                 group by table_name having count(*) = 2) then
    raise exception 'public.media lacks the Gallery columns; apply 20261124020000_gallery_media_metadata.sql first.';
  end if;
  -- Permissive policies of the same command are OR-combined: another SELECT/ALL policy would re-open G1.
  select string_agg(policyname, ', ') into other
    from pg_policies
   where schemaname = 'public' and tablename = 'media' and cmd in ('SELECT', 'ALL') and policyname <> 'media_select';
  if other is not null then
    raise exception 'unexpected additional SELECT/ALL policy on public.media (%); review before applying, it would bypass the new media_select.', other;
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------- G3: trusted context
-- Execution contexts in which auth.uid() is null:
--   * the table owner / SQL editor / migrations / pg_cron / SECURITY DEFINER functions owned by the owner (current_user = postgres, supabase_admin)
--   * the service_role key through PostgREST (current_user = service_role, BYPASSRLS): the two cron routes only
--   * the anon role (no JWT, or a JWT without sub) and an authenticated-role token without sub: NOT trusted.
-- current_user changes only through SET ROLE, which PostgREST performs from the JWT role claim (anon / authenticated /
-- service_role); a client cannot choose another role. Result: legitimate administrative operations keep working, while a
-- sub-less anon/authenticated caller is treated as an ordinary non-staff caller.
create or replace function public.media_is_trusted_context()
returns boolean
language sql
stable
as $$
  select auth.uid() is null and current_user not in ('anon', 'authenticated');
$$;

comment on function public.media_is_trusted_context is
  'True for database-internal contexts (owner, SQL editor, service_role) where auth.uid() is null; false for the anon and authenticated roles even without a sub claim.';

-- Same logic as 20260814010000 / 20261124020000, with the narrower exemption.
create or replace function public.prevent_media_bucket_change()
returns trigger
language plpgsql
as $$
begin
  if new.bucket is distinct from old.bucket then
    if not public.media_is_trusted_context() and not public.is_admin() then
      raise exception 'Only an admin can change a media item''s bucket.'
        using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

create or replace function public.prevent_gallery_curation_by_contributor()
returns trigger
language plpgsql
as $$
begin
  if (new.gallery_visible is distinct from old.gallery_visible
      or new.gallery_group is distinct from old.gallery_group
      or new.taken_on is distinct from old.taken_on) then
    if not public.media_is_trusted_context() and not public.is_editor_or_admin() then
      raise exception 'Only an editor or admin can change a photograph''s Gallery settings.'
        using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

-- --------------------------------------------------------------------------------------------------- G2 / G4 scope
-- Contributors may modify (UPDATE): alt_text, caption, description; and, only on rows they uploaded, the six file fields
--   storage_path, mime_type, file_size_bytes, width, height, original_filename (a legitimate file replacement).
-- Contributors may insert: bucket, storage_path, original_filename, mime_type, file_size_bytes, width, height, alt_text,
--   caption, description, with uploaded_by = their own id; content_id null, display_order 0, gallery_visible true (the
--   column default), gallery_group null, taken_on null.
-- Editors and admins (and trusted contexts) are not restricted here; bucket changes stay admin-only (trigger above).
create or replace function public.media_enforce_contributor_scope()
returns trigger
language plpgsql
as $$
declare
  text_keys constant text[] := array['alt_text', 'caption', 'description'];
  file_keys constant text[] := array['storage_path', 'mime_type', 'file_size_bytes', 'width', 'height', 'original_filename'];
  target_bucket text;
begin
  if public.media_is_trusted_context() or public.is_editor_or_admin() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if new.uploaded_by is distinct from auth.uid() then
      raise exception 'A media item must be recorded as uploaded by the signed-in user.' using errcode = '42501';
    end if;
    if new.gallery_group is not null or new.taken_on is not null or new.gallery_visible is distinct from true then
      raise exception 'Only an editor or admin can set a photograph''s Gallery settings.' using errcode = '42501';
    end if;
    if new.content_id is not null or new.display_order is distinct from 0 then
      raise exception 'Only an editor or admin can attach media to content or set its order.' using errcode = '42501';
    end if;
  elsif tg_op = 'UPDATE' then
    -- 1. everything except the text fields and the file fields must be identical in the old and the complete new row
    --    (uploaded_by, content_id, bucket, display_order, Gallery fields, id, created_at, any future column)
    if (to_jsonb(new) - text_keys - file_keys) is distinct from (to_jsonb(old) - text_keys - file_keys) then
      raise exception 'Contributors can edit alt text, caption and description, and replace the file of media they uploaded; every other field is editor/admin only.'
        using errcode = '42501';
    end if;
    -- 2. a change to any file field is a replacement: only by the original uploader, and only a coherent one
    if (to_jsonb(new) - text_keys) is distinct from (to_jsonb(old) - text_keys) then
      if old.uploaded_by is null or old.uploaded_by is distinct from auth.uid() then
        raise exception 'You can replace only a file you uploaded; ask an editor or admin to replace this one.'
          using errcode = '42501';
      end if;
      if new.storage_path is distinct from old.storage_path then
        if new.storage_path !~ '^uploads/[0-9a-fA-F-]{36}\.[^/]+$' then
          raise exception 'A replacement file must be stored as uploads/<id>.<extension>.' using errcode = '23514';
        end if;
        target_bucket := case new.bucket when 'public' then 'media-public' else 'media-private' end;
        if not exists (select 1 from storage.objects o where o.bucket_id = target_bucket and o.name = new.storage_path) then
          raise exception 'The replacement file has not been uploaded to this item''s bucket.' using errcode = '23514';
        end if;
      end if;
      if new.mime_type is distinct from old.mime_type
         and not (coalesce(new.mime_type, '') = any (array['image/jpeg', 'image/png', 'image/webp'])) then
        raise exception 'A replacement must be a JPEG, PNG or WebP image.' using errcode = '23514';
      end if;
      if new.file_size_bytes is distinct from old.file_size_bytes
         and (new.file_size_bytes is null or new.file_size_bytes < 1 or new.file_size_bytes > 26214400) then
        raise exception 'A replacement file must be between 1 byte and 25 MiB.' using errcode = '23514';
      end if;
    end if;
  end if;
  return new;
end;
$$;

comment on function public.media_enforce_contributor_scope is
  'BEFORE INSERT OR UPDATE guard on public.media: non-editors may edit alt_text/caption/description, may replace the file of media they uploaded (coherent replacement only), and may not set Gallery curation, placement or ownership fields.';

drop trigger if exists media_enforce_contributor_scope on public.media;
create trigger media_enforce_contributor_scope
  before insert or update on public.media
  for each row execute function public.media_enforce_contributor_scope();

-- -------------------------------------------------------------------------------------------------------- G1 policy
alter table public.media enable row level security;

drop policy if exists media_select on public.media;
create policy media_select
  on public.media for select
  using (
    public.is_editor_or_admin()
    or (
      (bucket = 'public' or public.is_contributor_or_above())
      and (
        content_id is null
        or exists (
          select 1 from public.content c
          where c.id = media.content_id
            and (
              c.status = 'published'
              or (c.status = 'scheduled' and c.publish_at <= now())
              or c.created_by = auth.uid()
            )
        )
      )
    )
  );

commit;
