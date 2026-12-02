-- Optional photo for each homepage team member (a Media Library image). Additive; existing rows keep a null photo.
-- Rollback: alter table public.team_members drop column photo_media_id;
alter table public.team_members
  add column if not exists photo_media_id uuid references public.media(id) on delete set null;
