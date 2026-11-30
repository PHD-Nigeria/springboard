-- Rollback for 20261126030000_media_trigger_path_contract.sql (M7R). Restores the EXACT function body of the frozen M7
-- (20261126020000_media_security_hardening.sql): editors/admins exempt from the trigger, loose uploads/<id>.<ext> path rule,
-- contributor public INSERT allowed. Apply only under a separate written rollback authorisation and in the approved
-- reverse order: M8 rollback FIRST, then this file, application last (never roll the application back while M7R or M8
-- remain applied). No table data, trigger, policy or object is touched.
-- Guard: aborts unless the live text is M7R's (or already M7's: then it is a no-op re-assertion).
-- Post-condition: aborts (rolling back) unless the restored text has M7's normalised md5 84c57f13f7dbfa59fca465906644eadb.

begin;

do $$
declare
  current_src text;
  current_hash text;
begin
  select p.prosrc into current_src
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'media_enforce_contributor_scope' and p.pronargs = 0;
  if current_src is null then
    raise exception 'public.media_enforce_contributor_scope() does not exist; apply 20261126020000_media_security_hardening.sql first.';
  end if;
  current_hash := md5(replace(replace(current_src, E'\r\n', E'\n'), E'\r', E'\n'));
  if current_hash not in ('84c57f13f7dbfa59fca465906644eadb', 'cf66436728281cca08fe7f4af63c1e92') then
    raise exception 'M7R rollback guard: the live function text (normalised md5 %) matches neither expected text; capture it and review before applying.', current_hash;
  end if;
end $$;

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

do $$
declare
  new_hash text;
begin
  select md5(replace(replace(p.prosrc, E'\r\n', E'\n'), E'\r', E'\n')) into new_hash
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'media_enforce_contributor_scope' and p.pronargs = 0;
  if new_hash is distinct from '84c57f13f7dbfa59fca465906644eadb' then
    raise exception 'M7R rollback post-condition failed: function text hash % is not the expected M7 hash 84c57f13f7dbfa59fca465906644eadb.', new_hash;
  end if;
end $$;

commit;
