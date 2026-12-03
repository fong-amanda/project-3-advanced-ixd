-- One name per person (Dec 2026). For an existing project: SQL Editor -> New query -> paste -> Run.
-- Safe to run more than once. schema.sql already contains this for new projects.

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
