-- RC2 media trigger revision (M7R): applies the owner-approved Option A permission model and the C3/D-18 path contract
-- at the database trigger layer. Separate from, and applied AFTER, 20261126020000_media_security_hardening.sql (M7), which
-- stays frozen. Separate from, and applied BEFORE, the Storage policy migration 20261126040000 (M8).
-- Replaces ONLY public.media_enforce_contributor_scope() (create or replace). The trigger, the other M7 functions, every
-- policy, bucket, object and table row are untouched.
--
-- Behaviour change versus M7 (intended, owner decisions Option A, C3, C4, D-18):
--   * Editors and admins are no longer exempt from this trigger. Only trusted database contexts (owner, SQL editor,
--     service_role: media_is_trusted_context()) are.
--   * INSERT: a non-admin may add a row only to the PRIVATE bucket (contributors and editors upload privately; only an
--     admin may insert public rows; an intentional admin upload counts as publication approval, C4).
--   * INSERT, and any UPDATE that changes storage_path or mime_type: the path must match
--     uploads/<lowercase-uuid>.(jpg|png|webp) with the extension matching mime_type (image/jpeg->jpg, image/png->png,
--     image/webp->webp). This binds contributors, editors AND admins, public rows included (D-18 Option A). Promotion
--     changes only `bucket`, never the path, so legacy rows stay promotable; rows whose path and type do not change are
--     not re-checked.
--   * UPDATE of any file field on a PUBLIC row: admin only (editors and contributors never replace published media).
--   * Contributors keep: alt_text/caption/description edits, and replacement of the file of a PRIVATE row they uploaded
--     (coherent replacement only, object must exist in the row's bucket).
--   * Unchanged from M7: contributor allow-list, uploaded_by/Gallery/content/display_order rules, 25 MiB size bound.
--   * Deliberately NOT added: no storage-object existence check for editors/admins (as in M7); no extension/byte
--     inspection (the trigger cannot see object bytes).
--
-- Rerun safety: create or replace inside one explicit transaction. The guard aborts, changing nothing, unless the live
-- function text (after normalising CR/CRLF to LF, compared on pg_proc.prosrc) is exactly the frozen M7 text or this
-- migration's own text. A post-condition inside the transaction aborts (rolling back) unless the new text hash matches.
-- Rollback: supabase/rollbacks/20261126030000_media_trigger_path_contract.rollback.sql (restores M7's exact body).
-- Verification (read-only): supabase/verification/20261126030000_m7r_verification.sql.
-- Expected normalised md5 of prosrc:  M7 body 84c57f13f7dbfa59fca465906644eadb   M7R body cf66436728281cca08fe7f4af63c1e92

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
    raise exception 'M7R guard: the live function text (normalised md5 %) matches neither expected text; capture it and review before applying.', current_hash;
  end if;
  if not exists (
    select 1 from pg_trigger t
     where t.tgrelid = 'public.media'::regclass and t.tgname = 'media_enforce_contributor_scope' and not t.tgisinternal and t.tgenabled = 'O'
  ) then
    raise exception 'trigger media_enforce_contributor_scope is missing or disabled on public.media; apply M7 first.';
  end if;
  if to_regprocedure('public.media_is_trusted_context()') is null or to_regprocedure('public.is_admin()') is null
     or to_regprocedure('public.is_editor_or_admin()') is null then
    raise exception 'required helper functions are missing; apply M7 and the role helper migrations first.';
  end if;
end $$;

create or replace function public.media_enforce_contributor_scope()
returns trigger
language plpgsql
as $$
declare
  text_keys constant text[] := array['alt_text', 'caption', 'description'];
  file_keys constant text[] := array['storage_path', 'mime_type', 'file_size_bytes', 'width', 'height', 'original_filename'];
  path_contract constant text := '^uploads/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$';
  admin_caller boolean;
  staff_editor boolean;
  expected_ext text;
  file_changed boolean;
  target_bucket text;
begin
  -- Trusted database contexts (owner, SQL editor, service_role) are exempt. Editors and admins are NOT exempt any more:
  -- the path contract and the bucket rules below bind every other caller.
  if public.media_is_trusted_context() then
    return new;
  end if;

  admin_caller := public.is_admin();
  staff_editor := public.is_editor_or_admin();

  if tg_op = 'INSERT' then
    -- Option A: only an admin may add a row to the public bucket.
    if not admin_caller and new.bucket is distinct from 'private' then
      raise exception 'Only an admin can add media to the public bucket; upload it as private and ask an admin to publish it.'
        using errcode = '42501';
    end if;
    if not staff_editor then
      if new.uploaded_by is distinct from auth.uid() then
        raise exception 'A media item must be recorded as uploaded by the signed-in user.' using errcode = '42501';
      end if;
      if new.gallery_group is not null or new.taken_on is not null or new.gallery_visible is distinct from true then
        raise exception 'Only an editor or admin can set a photograph''s Gallery settings.' using errcode = '42501';
      end if;
      if new.content_id is not null or new.display_order is distinct from 0 then
        raise exception 'Only an editor or admin can attach media to content or set its order.' using errcode = '42501';
      end if;
    end if;
    -- C3 / D-18: the path contract applies to every non-trusted caller, admins and public rows included.
    expected_ext := case new.mime_type when 'image/jpeg' then 'jpg' when 'image/png' then 'png' when 'image/webp' then 'webp' else null end;
    if expected_ext is null
       or new.storage_path !~ path_contract
       or right(new.storage_path, length(expected_ext) + 1) <> '.' || expected_ext then
      raise exception 'Media must be stored as uploads/<lowercase-uuid>.<jpg|png|webp>, with the extension matching the file type.'
        using errcode = '23514';
    end if;
  elsif tg_op = 'UPDATE' then
    if not staff_editor then
      -- 1. everything except the text fields and the file fields must be identical in the old and the complete new row
      --    (uploaded_by, content_id, bucket, display_order, Gallery fields, id, created_at, any future column)
      if (to_jsonb(new) - text_keys - file_keys) is distinct from (to_jsonb(old) - text_keys - file_keys) then
        raise exception 'Contributors can edit alt text, caption and description, and replace the file of media they uploaded; every other field is editor/admin only.'
          using errcode = '42501';
      end if;
    end if;

    file_changed := (new.storage_path, new.mime_type, new.file_size_bytes, new.width, new.height, new.original_filename)
      is distinct from (old.storage_path, old.mime_type, old.file_size_bytes, old.width, old.height, old.original_filename);

    if file_changed then
      -- 2. replacing the file of a PUBLIC item is admin-only; contributors and editors never do it
      if old.bucket = 'public' and not admin_caller then
        raise exception 'Only an admin can replace the file of a published (public) item.' using errcode = '42501';
      end if;
      -- 3. a contributor may replace only a file they uploaded (private items only, by rule 2)
      if not staff_editor and (old.uploaded_by is null or old.uploaded_by is distinct from auth.uid()) then
        raise exception 'You can replace only a file you uploaded; ask an editor or admin to replace this one.'
          using errcode = '42501';
      end if;
      -- 4. C3 / D-18: a new path (or a new file type) must satisfy the contract for every non-trusted caller. Rows whose
      --    path and type do not change are not re-checked, so existing legacy rows stay editable and promotable.
      if new.storage_path is distinct from old.storage_path or new.mime_type is distinct from old.mime_type then
        expected_ext := case new.mime_type when 'image/jpeg' then 'jpg' when 'image/png' then 'png' when 'image/webp' then 'webp' else null end;
        if expected_ext is null
           or new.storage_path !~ path_contract
           or right(new.storage_path, length(expected_ext) + 1) <> '.' || expected_ext then
          raise exception 'A replacement must be stored as uploads/<lowercase-uuid>.<jpg|png|webp>, with the extension matching a JPEG, PNG or WebP image.'
            using errcode = '23514';
        end if;
      end if;
      if new.storage_path is distinct from old.storage_path and not staff_editor then
        target_bucket := case new.bucket when 'public' then 'media-public' else 'media-private' end;
        if not exists (select 1 from storage.objects o where o.bucket_id = target_bucket and o.name = new.storage_path) then
          raise exception 'The replacement file has not been uploaded to this item''s bucket.' using errcode = '23514';
        end if;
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
  'BEFORE INSERT OR UPDATE guard on public.media (M7R): trusted contexts exempt; non-admins insert only private rows; uploads/<lowercase-uuid>.(jpg|png|webp) path contract with matching extension for every other caller; public-row file replacement is admin-only; contributors edit text fields and replace only their own private files.';

do $$
declare
  new_hash text;
begin
  select md5(replace(replace(p.prosrc, E'\r\n', E'\n'), E'\r', E'\n')) into new_hash
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'media_enforce_contributor_scope' and p.pronargs = 0;
  if new_hash is distinct from 'cf66436728281cca08fe7f4af63c1e92' then
    raise exception 'M7R post-condition failed: function text hash % is not the expected cf66436728281cca08fe7f4af63c1e92.', new_hash;
  end if;
end $$;

commit;
