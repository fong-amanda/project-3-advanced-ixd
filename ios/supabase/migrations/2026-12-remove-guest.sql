-- Removing a guest, new room codes, and photos for items without one (Dec 2026).
-- For an existing project: SQL Editor -> New query -> paste -> Run.
-- Safe to run more than once. schema.sql already contains all of this for new projects.

-- A new room code (host only). The old code, and every invite link with it, stops working at once.
-- Same alphabet as the app: no I, L, O, 0 or 1.
create or replace function public.new_room_code(p_room uuid)
returns text language plpgsql security definer set search_path = public as $$
declare c text; tries int := 0;
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  if not public.is_room_host(p_room) then raise exception 'not_host'; end if;
  loop
    select string_agg(substr('ABCDEFGHJKMNPQRSTUVWXYZ23456789', 1 + floor(random() * 31)::int, 1), '')
      into c from generate_series(1, 5);
    begin
      update rooms set code = c, updated_at = now() where id = p_room;
      return c;
    exception when unique_violation then
      tries := tries + 1;
      if tries > 10 then raise; end if;
    end;
  end loop;
end $$;

-- Remove the guest (host only): their membership goes, so they can no longer read or change the
-- room or its photos, the guest spot opens again, and the room gets a new code. Returns the code.
create or replace function public.remove_guest(p_room uuid)
returns text language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  if not public.is_room_host(p_room) then raise exception 'not_host'; end if;
  delete from room_members where room_id = p_room and role = 'guest';
  update rooms set guest_user_id = null, guest_name = null, guest_joined_at = null, invited_at = null,
                   updated_at = now()
   where id = p_room;
  return public.new_room_code(p_room);
end $$;

-- An item photo ("<room_id>/items/<item_id>.jpg") may be added, replaced or deleted by the room's
-- host, or by the member who added that item. Any member may add one to an item that has none yet.
create or replace function public.can_manage_item_photo(p_name text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_room_host(((storage.foldername(p_name))[1])::uuid)
      or exists (select 1 from items i
                 where i.room_id = ((storage.foldername(p_name))[1])::uuid
                   and i.id::text = split_part(storage.filename(p_name), '.', 1)
                   and (i.created_by = auth.uid() or i.photo_path is null)
                   and public.is_room_member(i.room_id));
$$;
