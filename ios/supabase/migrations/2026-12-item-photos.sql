-- Item photos sync (Dec 2026). For an existing project: SQL Editor -> New query -> paste -> Run.
-- Safe to run more than once. schema.sql already contains all of this for new projects.

-- Dec 2026: item photos sync through Storage (rooms/<room_id>/items/<item_id>.jpg).
--   photo_path        where the photo is in the "rooms" bucket
--   photo_updated_at  when the file now in Storage was uploaded; null until it's there. The app
--                     writes both only after the upload succeeds, so the other phone downloads
--                     when this changes.
--   created_by        who added the item; with the host, the only person who may replace or
--                     delete its photo. Set by the server, never by the app.
alter table public.items add column if not exists photo_updated_at timestamptz;
alter table public.items add column if not exists created_by uuid;

create or replace function public.items_set_created_by()
returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    new.created_by := auth.uid();
  else
    new.created_by := old.created_by;   -- can't be changed later
  end if;
  return new;
end $$;

drop trigger if exists items_created_by on public.items;
create trigger items_created_by before insert or update on public.items
for each row execute function public.items_set_created_by();

-- An item photo ("<room_id>/items/<item_id>.jpg") may be added, replaced or deleted by the room's
-- host, or by the member who added that item.
create or replace function public.can_manage_item_photo(p_name text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_room_host(((storage.foldername(p_name))[1])::uuid)
      or exists (select 1 from items i
                 where i.room_id = ((storage.foldername(p_name))[1])::uuid
                   and i.id::text = split_part(storage.filename(p_name), '.', 1)
                   and i.created_by = auth.uid()
                   and public.is_room_member(i.room_id));
$$;

-- Reading: any member of the room, for every file in it (room photos, geometry, item photos).
-- Writing: any member, except item photos, which follow can_manage_item_photo.
-- Deleting: the host (used by "Delete room and photos"), or an item photo's manager.
drop policy if exists rooms_files_read on storage.objects;
drop policy if exists rooms_files_write on storage.objects;
drop policy if exists rooms_files_update on storage.objects;
drop policy if exists rooms_files_delete on storage.objects;
create policy rooms_files_read on storage.objects for select
  using (bucket_id = 'rooms' and public.is_room_member(((storage.foldername(name))[1])::uuid));
create policy rooms_files_write on storage.objects for insert
  with check (bucket_id = 'rooms' and public.is_room_member(((storage.foldername(name))[1])::uuid)
              and ((storage.foldername(name))[2] is distinct from 'items' or public.can_manage_item_photo(name)));
create policy rooms_files_update on storage.objects for update
  using (bucket_id = 'rooms' and public.is_room_member(((storage.foldername(name))[1])::uuid)
         and ((storage.foldername(name))[2] is distinct from 'items' or public.can_manage_item_photo(name)))
  with check (bucket_id = 'rooms' and public.is_room_member(((storage.foldername(name))[1])::uuid)
              and ((storage.foldername(name))[2] is distinct from 'items' or public.can_manage_item_photo(name)));
create policy rooms_files_delete on storage.objects for delete
  using (bucket_id = 'rooms' and (public.is_room_host(((storage.foldername(name))[1])::uuid)
         or ((storage.foldername(name))[2] = 'items' and public.can_manage_item_photo(name))));
