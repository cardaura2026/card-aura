-- Card Aura · admin dashboard support.
-- Paste into Supabase → SQL Editor → New query, then Run. Safe to run again.

-- Hosts' account details (email, joined, last sign-in) for the admin dashboard.
-- Only admins get rows; everyone else gets an error.
create or replace function public.admin_users()
returns table (id uuid, email text, created_at timestamptz, last_sign_in_at timestamptz)
language plpgsql stable security definer set search_path = public, auth
as $$
begin
  if not public.is_admin() then
    raise exception 'admins_only' using errcode = '42501';
  end if;
  return query
    select u.id, u.email::text, u.created_at, u.last_sign_in_at
    from auth.users u
    order by u.created_at desc;
end;
$$;

revoke execute on function public.admin_users() from public, anon;
grant execute on function public.admin_users() to authenticated;
