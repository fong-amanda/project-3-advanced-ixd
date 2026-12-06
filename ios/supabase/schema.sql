-- Shared Space: Supabase schema
-- Run this once in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run: it drops and recreates policies and functions, but NOT tables.
--
-- Model
--   rooms ─┬─ room_members      (who may read/write a room; host + at most one guest)
--          ├─ items             (one row per thing in the room; Sort decisions live here)
--          ├─ designs           (room plan versions: the working plan plus locked saved/shared copies;
--          │                     likes and the guest's reaction live here)
--          └─ design_placements (only what a design changes: a moved/hidden real item, or a new piece)
--
-- Sync rules the apps rely on
--   * Every table has id, room_id, updated_at, deleted_at. Clients soft-delete items, designs and
--     placements by setting deleted_at. The one hard delete is "Delete Room…": the host removes the
--     room and everything in it with delete_room() below.
--   * updated_at is written by the client and used for last-write-wins.
--   * A design never stores Sort decisions. Apps combine items.status with placements at render time.

create extension if not exists pgcrypto;

-- ───────────────────────── tables ─────────────────────────

create table if not exists public.rooms (
  id               uuid primary key default gen_random_uuid(),
  code             text not null unique check (code ~ '^[A-Z0-9]{5}$'),
  name             text not null,
  current_use      text not null default '',
  future_use       text not null default '',
  width_cm         integer not null default 340,
  length_cm        integer not null default 380,
  height_cm        integer not null default 250,
  host_user_id     uuid not null references auth.users(id) on delete cascade,
  host_name        text not null,
  guest_user_id    uuid references auth.users(id) on delete set null,
  guest_name       text,
  invited_at       timestamptz,
  guest_joined_at  timestamptz,
  scan_version     integer not null default 0,
  geometry_path    text,           -- Storage path of the simplified room geometry JSON
  units            text not null default 'ft' check (units in ('ft', 'cm')),
  measured         boolean not null default false,
  photo_count      integer not null default 0,
  shared_design_id uuid,           -- the plan version the host shared with the guest
  shape            jsonb,          -- floor outline (corners, cm) with doors and windows; null = rectangle
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz
);

create table if not exists public.room_members (
  room_id      uuid not null references public.rooms(id) on delete cascade,
  user_id      uuid not null references auth.users(id) on delete cascade,
  role         text not null check (role in ('host', 'guest')),
  display_name text not null default '',
  joined_at    timestamptz not null default now(),
  primary key (room_id, user_id)
);

create table if not exists public.items (
  id               uuid primary key,
  room_id          uuid not null references public.rooms(id) on delete cascade,
  name             text not null,
  category         text not null default 'other',
  source           text not null default 'manual' check (source in ('scanned', 'manual')),
  scan_object_id   uuid,
  width_cm         double precision not null default 50,
  depth_cm         double precision not null default 50,
  height_cm        double precision not null default 50,
  x_cm             double precision not null default 0,
  y_cm             double precision not null default 0,
  z_cm             double precision not null default 0,
  yaw_deg          double precision not null default 0,
  owner            text not null default 'unassigned' check (owner in ('unassigned', 'host', 'guest', 'shared')),
  status           text not null default 'undecided',
  move_destination text,
  decided_by       text check (decided_by in ('host', 'guest')),
  decided_at       timestamptz,
  suggestion       text,
  suggested_by     text check (suggested_by in ('host', 'guest')),
  suggested_at     timestamptz,
  note             text not null default '',
  note_by          text check (note_by in ('host', 'guest')),
  pickup_date      timestamptz,
  photo_path       text,
  ask_by           text check (ask_by in ('host', 'guest')),
  ask_to           text check (ask_to in ('host', 'guest')),
  asked_at         timestamptz,
  pin_x            double precision,   -- pin on a room photo, as a fraction of its width
  pin_y            double precision,   -- … and height
  pin_photo        integer not null default 0,
  sort_order       integer not null default 0,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz
);
create index if not exists items_room_idx on public.items(room_id);

create table if not exists public.designs (
  id              uuid primary key,
  room_id         uuid not null references public.rooms(id) on delete cascade,
  name            text not null,
  sort_order      integer not null default 0,
  host_likes      boolean not null default false,
  guest_likes     boolean not null default false,   -- the guest's "Looks good"
  locked          boolean not null default false,   -- saved / shared versions are read-only snapshots
  reaction_note   text,                             -- the guest's "One thing…" note
  reaction_at     timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  deleted_at      timestamptz
);
create index if not exists designs_room_idx on public.designs(room_id);

create table if not exists public.design_placements (
  id          uuid primary key,
  room_id     uuid not null references public.rooms(id) on delete cascade,
  design_id   uuid not null references public.designs(id) on delete cascade,
  item_id     uuid references public.items(id) on delete cascade,  -- a real item moved/hidden in this design
  catalog_id  text,                                                -- or a new piece from the catalogue
  x_cm        double precision not null default 0,
  z_cm        double precision not null default 0,
  yaw_deg     double precision not null default 0,
  hidden      boolean not null default false,
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  check ((item_id is null) <> (catalog_id is null))
);
create index if not exists placements_room_idx on public.design_placements(room_id);

-- ───────────────────────── upgrades ─────────────────────────
-- Nov 2026 (sharedSpaceCharline7): five decisions, asking the other person, photo pins, units,
-- measured rooms, room photos, plan versions and the guest's reaction. Every change is additive,
-- so existing rows keep working and older app builds can still read them.

alter table public.rooms add column if not exists units text not null default 'ft';
alter table public.rooms add column if not exists measured boolean not null default false;
alter table public.rooms add column if not exists photo_count integer not null default 0;
alter table public.rooms add column if not exists shared_design_id uuid;
alter table public.rooms add column if not exists shape jsonb;
alter table public.rooms drop constraint if exists rooms_units_check;
alter table public.rooms add constraint rooms_units_check check (units in ('ft', 'cm'));

alter table public.items add column if not exists ask_by text;
alter table public.items add column if not exists ask_to text;
alter table public.items add column if not exists asked_at timestamptz;
alter table public.items add column if not exists pin_x double precision;
alter table public.items add column if not exists pin_y double precision;
alter table public.items add column if not exists pin_photo integer not null default 0;
alter table public.items drop constraint if exists items_ask_by_check;
alter table public.items add constraint items_ask_by_check check (ask_by in ('host', 'guest'));
alter table public.items drop constraint if exists items_ask_to_check;
alter table public.items add constraint items_ask_to_check check (ask_to in ('host', 'guest'));
-- 'toss' (throw out) and 'unsure' (not sure) join the decisions. 'keepMove' stays valid for old rows.
alter table public.items drop constraint if exists items_status_check;
alter table public.items add constraint items_status_check
  check (status in ('undecided', 'keep', 'keepMove', 'sendToOwner', 'letGo', 'toss', 'unsure'));
alter table public.items drop constraint if exists items_suggestion_check;
alter table public.items add constraint items_suggestion_check
  check (suggestion in ('keep', 'keepMove', 'sendToOwner', 'letGo', 'toss', 'unsure'));

alter table public.designs add column if not exists locked boolean not null default false;
alter table public.designs add column if not exists reaction_note text;
alter table public.designs add column if not exists reaction_at timestamptz;

-- Nov 2026: room goals and per-person archiving. Existing rooms get both goals on, and every
-- existing member starts not archived (the column defaults fill in old rows).
alter table public.rooms add column if not exists sort_enabled boolean not null default true;
alter table public.rooms add column if not exists plan_enabled boolean not null default true;
alter table public.rooms drop constraint if exists rooms_goal_check;
alter table public.rooms add constraint rooms_goal_check check (sort_enabled or plan_enabled);
-- Archiving is per person, so it lives on the membership row, not the room.
alter table public.room_members add column if not exists archived boolean not null default false;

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

-- ───────────────────────── helpers ─────────────────────────

create or replace function public.is_room_member(rid uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from room_members where room_id = rid and user_id = auth.uid());
$$;

create or replace function public.is_room_host(rid uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from room_members where room_id = rid and user_id = auth.uid() and role = 'host');
$$;

-- The creator of a room becomes its host member automatically.
create or replace function public.add_host_member()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into room_members (room_id, user_id, role, display_name)
  values (new.id, new.host_user_id, 'host', new.host_name)
  on conflict (room_id, user_id) do nothing;
  return new;
end $$;

drop trigger if exists rooms_add_host on public.rooms;
create trigger rooms_add_host after insert on public.rooms
for each row execute function public.add_host_member();

-- Look up a room by its code before joining ("Maya invited you"). Raises room_not_found.
create or replace function public.peek_room(p_code text)
returns json language plpgsql stable security definer set search_path = public as $$
declare r rooms;
begin
  select * into r from rooms where code = upper(p_code) and deleted_at is null;
  if not found then raise exception 'room_not_found'; end if;
  return json_build_object(
    'id', r.id, 'name', r.name, 'future_use', r.future_use,
    'host_name', r.host_name, 'guest_name', r.guest_name,
    'is_host', r.host_user_id = auth.uid()
  );
end $$;

-- Join a room as its guest. A room has one guest. Joining adds you to this room only, as its
-- guest. While someone else is the guest, the code is refused ('room_full'), so a code that gets
-- passed around can't push the real guest out. When the guest leaves, the spot opens again.
create or replace function public.join_room(p_code text, p_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare r rooms;
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  select * into r from rooms where code = upper(p_code) and deleted_at is null;
  if not found then raise exception 'room_not_found'; end if;
  if r.host_user_id = auth.uid() then return r.id; end if;
  if exists (select 1 from room_members where room_id = r.id and role = 'guest' and user_id <> auth.uid()) then
    raise exception 'room_full';
  end if;

  insert into room_members (room_id, user_id, role, display_name)
  values (r.id, auth.uid(), 'guest', p_name)
  on conflict (room_id, user_id) do update set display_name = excluded.display_name;

  update rooms set guest_user_id = auth.uid(),
                   guest_name = p_name,
                   guest_joined_at = coalesce(guest_joined_at, now()),
                   updated_at = now()
  where id = r.id;
  return r.id;
end $$;

-- Like / unlike a design. Lets the guest like without being allowed to edit designs.
create or replace function public.set_design_like(p_design uuid, p_liked boolean)
returns void language plpgsql security definer set search_path = public as $$
declare rid uuid; my_role text;
begin
  select room_id into rid from designs where id = p_design;
  select role into my_role from room_members where room_id = rid and user_id = auth.uid();
  if my_role is null then raise exception 'not_a_member'; end if;
  if my_role = 'host' then
    update designs set host_likes = p_liked, updated_at = now() where id = p_design;
  else
    update designs set guest_likes = p_liked, updated_at = now() where id = p_design;
  end if;
end $$;

-- React to a plan version: "Looks good" (p_ok = true) or "One thing…" with a note.
-- Like set_design_like, it lets the guest write their side without being allowed to edit designs.
create or replace function public.set_design_reaction(p_design uuid, p_ok boolean, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare rid uuid; my_role text;
begin
  select room_id into rid from designs where id = p_design;
  select role into my_role from room_members where room_id = rid and user_id = auth.uid();
  if my_role is null then raise exception 'not_a_member'; end if;
  if my_role = 'host' then
    update designs set host_likes = p_ok, reaction_note = case when p_ok then null else p_note end,
                       reaction_at = now(), updated_at = now() where id = p_design;
  else
    update designs set guest_likes = p_ok, reaction_note = case when p_ok then null else p_note end,
                       reaction_at = now(), updated_at = now() where id = p_design;
  end if;
end $$;

-- Leave a room as the guest. Removes only your own membership; the room and everything in it stay
-- with the host, and the guest spot opens for someone new.
create or replace function public.leave_room(p_room uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from room_members where room_id = p_room and user_id = auth.uid() and role = 'guest';
  update rooms set guest_user_id = null, guest_joined_at = null, updated_at = now()
  where id = p_room and guest_user_id = auth.uid();
end $$;

-- Archive or unarchive a room for yourself only. The other person's view is untouched.
create or replace function public.set_room_archived(p_room uuid, p_archived boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  update room_members set archived = p_archived where room_id = p_room and user_id = auth.uid();
end $$;

-- The person's own name, the same in every room they're in: as host, as guest, and on their
-- membership rows. The host names the guest when inviting; the guest can correct it here.
create or replace function public.set_my_name(p_name text)
returns void language plpgsql security definer set search_path = public as $$
declare n text := btrim(coalesce(p_name, ''));
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  if n = '' or length(n) > 40 then raise exception 'bad_name'; end if;
  update rooms set host_name = n, updated_at = now()
   where host_user_id = auth.uid() and host_name is distinct from n;
  update rooms set guest_name = n, updated_at = now()
   where guest_user_id = auth.uid() and guest_name is distinct from n;
  update room_members set display_name = n where user_id = auth.uid();
end $$;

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

-- Delete a room and everything in it, for everyone (host only). Removing the row cascades to
-- room_members, items, designs and design_placements, and frees the room code. The app removes the
-- room's Storage files first (see rooms_files_delete). Deleting a room that is already gone is a no-op.
create or replace function public.delete_room(p_room uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  delete from rooms where id = p_room and host_user_id = auth.uid();
end $$;

-- ───────────────────────── row level security ─────────────────────────

alter table public.rooms             enable row level security;
alter table public.room_members      enable row level security;
alter table public.items             enable row level security;
alter table public.designs           enable row level security;
alter table public.design_placements enable row level security;

drop policy if exists rooms_select on public.rooms;
drop policy if exists rooms_insert on public.rooms;
drop policy if exists rooms_update on public.rooms;
create policy rooms_select on public.rooms for select using (host_user_id = auth.uid() or public.is_room_member(id));
create policy rooms_insert on public.rooms for insert with check (host_user_id = auth.uid());
create policy rooms_update on public.rooms for update using (public.is_room_host(id));

drop policy if exists members_select on public.room_members;
create policy members_select on public.room_members for select using (public.is_room_member(room_id));

-- Both people can write items. "Only the owner decides" is enforced in the apps.
drop policy if exists items_select on public.items;
drop policy if exists items_insert on public.items;
drop policy if exists items_update on public.items;
create policy items_select on public.items for select using (public.is_room_member(room_id));
create policy items_insert on public.items for insert with check (public.is_room_member(room_id));
create policy items_update on public.items for update using (public.is_room_member(room_id));

-- Designs: everyone in the room can see them; only the host edits.
drop policy if exists designs_select on public.designs;
drop policy if exists designs_insert on public.designs;
drop policy if exists designs_update on public.designs;
create policy designs_select on public.designs for select using (public.is_room_member(room_id));
create policy designs_insert on public.designs for insert with check (public.is_room_host(room_id));
create policy designs_update on public.designs for update using (public.is_room_host(room_id));

drop policy if exists placements_select on public.design_placements;
drop policy if exists placements_insert on public.design_placements;
drop policy if exists placements_update on public.design_placements;
create policy placements_select on public.design_placements for select using (public.is_room_member(room_id));
create policy placements_insert on public.design_placements for insert with check (public.is_room_host(room_id));
create policy placements_update on public.design_placements for update using (public.is_room_host(room_id));

-- ───────────────────────── realtime ─────────────────────────

do $$
declare t text;
begin
  foreach t in array array['rooms', 'items', 'designs', 'design_placements'] loop
    if not exists (select 1 from pg_publication_tables
                   where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- ───────────────────────── storage ─────────────────────────
-- Bucket "rooms": <room_id>/geometry.json, <room_id>/photos/<n>.jpg and <room_id>/items/<item_id>.jpg

insert into storage.buckets (id, name, public)
values ('rooms', 'rooms', false)
on conflict (id) do nothing;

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
