-- Card Aura · database setup, stage 1
-- Accounts, invitations and RSVPs stored in Supabase.
-- Paste this whole file into Supabase → SQL Editor → New query, then click Run.
-- It is safe to run again: it only creates what is missing and replaces functions.

-- ─────────────────────────────────────────────────────────────
-- Admins: the Card Aura team. Add your 4 emails with 02_admins.sql.
-- ─────────────────────────────────────────────────────────────
create table if not exists public.admins (
  email    text primary key check (email = lower(email)),
  added_at timestamptz not null default now()
);
alter table public.admins enable row level security;
-- No policies on purpose: nobody can read or change this table from the website.

create or replace function public.is_admin()
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.admins
    where email = lower(coalesce(auth.jwt() ->> 'email', ''))
  );
$$;

-- ─────────────────────────────────────────────────────────────
-- Invitations: one row per published invitation.
-- `data` holds the card design and details exactly as the website builds them.
-- ─────────────────────────────────────────────────────────────
create table if not exists public.invitations (
  id         text primary key check (id ~ '^[a-z0-9]{6,24}$'),
  owner      uuid not null default auth.uid() references auth.users (id) on delete cascade,
  plan       text not null default 'free' check (plan in ('free', 'silver', 'gold', 'platinum')),
  data       jsonb not null check (jsonb_typeof(data) = 'object' and pg_column_size(data) < 60000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists invitations_owner_idx on public.invitations (owner);
alter table public.invitations enable row level security;

drop policy if exists "owner or admin can read" on public.invitations;
create policy "owner or admin can read" on public.invitations
  for select to authenticated using (owner = auth.uid() or public.is_admin());

drop policy if exists "signed-in users create their own" on public.invitations;
create policy "signed-in users create their own" on public.invitations
  for insert to authenticated with check (owner = auth.uid());

drop policy if exists "owner can update" on public.invitations;
create policy "owner can update" on public.invitations
  for update to authenticated using (owner = auth.uid() or public.is_admin())
  with check (owner = auth.uid() or public.is_admin());

drop policy if exists "owner or admin can delete" on public.invitations;
create policy "owner or admin can delete" on public.invitations
  for delete to authenticated using (owner = auth.uid() or public.is_admin());

-- Hosts can't change who owns an invitation, its code or its plan. Only admins can change a plan.
create or replace function public.invitations_guard()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  new.id := old.id;
  new.owner := old.owner;
  new.created_at := old.created_at;
  if not public.is_admin() then
    new.plan := old.plan;
  end if;
  new.updated_at := now();
  return new;
end;
$$;
drop trigger if exists invitations_guard on public.invitations;
create trigger invitations_guard before update on public.invitations
  for each row execute function public.invitations_guard();

-- ─────────────────────────────────────────────────────────────
-- RSVPs: guests reply without an account, through add_rsvp() below.
-- ─────────────────────────────────────────────────────────────
create table if not exists public.rsvps (
  id            uuid primary key default gen_random_uuid(),
  invitation_id text not null references public.invitations (id) on delete cascade,
  data          jsonb not null check (jsonb_typeof(data) = 'object' and pg_column_size(data) < 8000),
  created_at    timestamptz not null default now()
);
create index if not exists rsvps_invitation_idx on public.rsvps (invitation_id);
alter table public.rsvps enable row level security;

drop policy if exists "host or admin can read" on public.rsvps;
create policy "host or admin can read" on public.rsvps
  for select to authenticated using (
    public.is_admin()
    or exists (select 1 from public.invitations i where i.id = invitation_id and i.owner = auth.uid())
  );

drop policy if exists "host or admin can delete" on public.rsvps;
create policy "host or admin can delete" on public.rsvps
  for delete to authenticated using (
    public.is_admin()
    or exists (select 1 from public.invitations i where i.id = invitation_id and i.owner = auth.uid())
  );

-- ─────────────────────────────────────────────────────────────
-- Functions the website calls.
-- Guests can open one invitation by its code, but can't list or search invitations.
-- ─────────────────────────────────────────────────────────────
create or replace function public.get_invitation(p_id text)
returns jsonb
language sql stable security definer set search_path = public
as $$
  select jsonb_build_object(
    'id', i.id,
    'data', i.data || jsonb_build_object('plan', i.plan, 'createdBy', i.owner),
    'rsvps', coalesce((
      select jsonb_agg(r.data || jsonb_build_object('id', r.id, 'inviteId', r.invitation_id) order by r.created_at)
      from public.rsvps r where r.invitation_id = i.id
    ), '[]'::jsonb)
  )
  from public.invitations i
  where i.id = lower(p_id);
$$;

create or replace function public.add_rsvp(p_id text, p_data jsonb)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_plan text;
  v_row  public.rsvps;
begin
  select plan into v_plan from public.invitations where id = lower(p_id);
  if v_plan is null then
    raise exception 'invitation_not_found' using errcode = 'P0002';
  end if;
  if v_plan = 'free' then
    raise exception 'rsvp_not_included' using errcode = 'P0001';
  end if;
  if jsonb_typeof(p_data) <> 'object' or pg_column_size(p_data) >= 8000 then
    raise exception 'rsvp_too_large' using errcode = 'P0001';
  end if;
  if (select count(*) from public.rsvps where invitation_id = lower(p_id)) >= 5000 then
    raise exception 'rsvp_limit' using errcode = 'P0001';
  end if;
  insert into public.rsvps (invitation_id, data)
  values (lower(p_id), (p_data - 'id' - 'inviteId') || jsonb_build_object('at', (extract(epoch from now()) * 1000)::bigint))
  returning * into v_row;
  return v_row.data || jsonb_build_object('id', v_row.id, 'inviteId', v_row.invitation_id);
end;
$$;

-- Numbers for the public "impact" counter on the home page. No personal data.
create or replace function public.public_stats()
returns jsonb
language sql stable security definer set search_path = public
as $$
  select jsonb_build_object(
    'invites', count(*),
    'cards', coalesce(sum(greatest(
      case when i.data ->> 'guests' ~ '^[0-9]{1,6}$' then (i.data ->> 'guests')::int else 0 end,
      (select count(*) from public.rsvps r where r.invitation_id = i.id)
    )), 0)
  )
  from public.invitations i;
$$;

-- ─────────────────────────────────────────────────────────────
-- Access for the website (auto-grant is off, so grant exactly what's needed).
-- ─────────────────────────────────────────────────────────────
revoke all on public.admins, public.invitations, public.rsvps from anon, authenticated;
grant select, insert, update, delete on public.invitations to authenticated;
grant select, delete on public.rsvps to authenticated;

revoke execute on function public.get_invitation(text), public.add_rsvp(text, jsonb),
  public.public_stats(), public.is_admin(), public.invitations_guard() from public;
grant execute on function public.get_invitation(text) to anon, authenticated;
grant execute on function public.add_rsvp(text, jsonb) to anon, authenticated;
grant execute on function public.public_stats() to anon, authenticated;
grant execute on function public.is_admin() to anon, authenticated;
