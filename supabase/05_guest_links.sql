-- Card Aura · named guest links (customer dashboard → Guests & links).
-- Each guest gets a private link that shows only the functions the host picked for them.
-- Paste this whole file into Supabase → SQL Editor → New query, then click Run. Safe to run again.
-- Needs 01_setup.sql and 04_generic_names.sql to have been run first.

create table if not exists public.guest_links (
  id            uuid primary key default gen_random_uuid(),
  token         text not null unique check (token ~ '^[a-z0-9]{12,32}$'),
  invitation_id text not null references public.invitations (id) on delete cascade,
  name          text not null check (length(name) between 2 and 60),
  fns           text[] not null default '{}',
  created_at    timestamptz not null default now(),
  opened_at     timestamptz
);
create index if not exists guest_links_invitation_idx on public.guest_links (invitation_id);
alter table public.guest_links enable row level security;

-- Only the invitation's host (or an admin) can see and manage its guest links.
drop policy if exists "host or admin can read links" on public.guest_links;
create policy "host or admin can read links" on public.guest_links
  for select to authenticated using (
    public.is_admin()
    or exists (select 1 from public.invitations i where i.id = invitation_id and i.owner = auth.uid())
  );

drop policy if exists "host can add links" on public.guest_links;
create policy "host can add links" on public.guest_links
  for insert to authenticated with check (
    exists (select 1 from public.invitations i where i.id = invitation_id and i.owner = auth.uid() and i.plan <> 'free')
    and public.name_problem(name) is null
  );

drop policy if exists "host can change links" on public.guest_links;
create policy "host can change links" on public.guest_links
  for update to authenticated
  using (exists (select 1 from public.invitations i where i.id = invitation_id and i.owner = auth.uid()))
  with check (
    exists (select 1 from public.invitations i where i.id = invitation_id and i.owner = auth.uid())
    and public.name_problem(name) is null
  );

drop policy if exists "host or admin can delete links" on public.guest_links;
create policy "host or admin can delete links" on public.guest_links
  for delete to authenticated using (
    public.is_admin()
    or exists (select 1 from public.invitations i where i.id = invitation_id and i.owner = auth.uid())
  );

-- A host can't move a link to another invitation, change its token, or fake when it was opened.
-- New links are capped at the number of guests on the invitation (its paid link count).
create or replace function public.guest_links_guard()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_cap  int;
  v_used int;
begin
  if tg_op = 'UPDATE' then
    new.id := old.id;
    new.token := old.token;
    new.invitation_id := old.invitation_id;
    new.created_at := old.created_at;
    if coalesce(current_setting('cardaura.opening', true), '') <> 'yes' then
      new.opened_at := old.opened_at;
    end if;
    return new;
  end if;
  select greatest(coalesce((i.data ->> 'guests')::int, 50), 1) into v_cap
    from public.invitations i where i.id = new.invitation_id;
  select count(*) into v_used from public.guest_links where invitation_id = new.invitation_id;
  if v_used >= v_cap then
    raise exception 'All % invitation links on this card are used', v_cap using errcode = 'P0001';
  end if;
  new.opened_at := null;
  return new;
end;
$$;
drop trigger if exists guest_links_guard on public.guest_links;
create trigger guest_links_guard before insert or update on public.guest_links
  for each row execute function public.guest_links_guard();

-- What a guest's link opens. Functions the host switched off, or didn't pick for this guest,
-- are removed here on the server, so the guest never receives them. The invitation's code is
-- not sent either, so the guest can't open the full invitation with it.
create or replace function public.get_guest_invitation(p_token text)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  l public.guest_links;
  i public.invitations;
  v_fns jsonb;
begin
  select * into l from public.guest_links where token = lower(p_token);
  if not found then return null; end if;
  select * into i from public.invitations where id = l.invitation_id;
  if not found then return null; end if;
  if l.opened_at is null then
    perform set_config('cardaura.opening', 'yes', true);
    update public.guest_links set opened_at = now() where id = l.id;
    perform set_config('cardaura.opening', '', true);
  end if;
  select coalesce(jsonb_agg(f), '[]'::jsonb) into v_fns
    from jsonb_array_elements(coalesce(i.data -> 'fns', '[]'::jsonb)) f
    where coalesce((f ->> 'off')::boolean, false) = false
      and (cardinality(l.fns) = 0 or (f ->> 'n') = any (l.fns));
  return jsonb_build_object(
    'data', i.data || jsonb_build_object(
      'fns', v_fns, 'plan', i.plan, 'createdBy', i.owner,
      'guest', jsonb_build_object('id', l.id, 'name', l.name, 'fns', to_jsonb(l.fns))),
    'rsvps', coalesce((
      select jsonb_agg(r.data || jsonb_build_object('id', r.id) order by r.created_at)
      from public.rsvps r where r.invitation_id = i.id
    ), '[]'::jsonb)
  );
end;
$$;
-- A guest replies through their own link. The reply is tied to the link on the server.
create or replace function public.add_guest_rsvp(p_token text, p_data jsonb)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  l public.guest_links;
  v jsonb;
begin
  select * into l from public.guest_links where token = lower(p_token);
  if not found then
    raise exception 'invitation_not_found' using errcode = 'P0002';
  end if;
  if jsonb_typeof(p_data) <> 'object' then
    raise exception 'rsvp_too_large' using errcode = 'P0001';
  end if;
  v := public.add_rsvp(l.invitation_id, (p_data - 'glid') || jsonb_build_object('glid', l.id));
  return v - 'inviteId';
end;
$$;

-- Access for the website (auto-grant is off, so grant exactly what's needed).
revoke all on public.guest_links from anon, authenticated;
grant select, insert, update, delete on public.guest_links to authenticated;
revoke all on function public.get_guest_invitation(text), public.add_guest_rsvp(text, jsonb), public.guest_links_guard() from public, anon, authenticated;
grant execute on function public.get_guest_invitation(text) to anon, authenticated;
grant execute on function public.add_guest_rsvp(text, jsonb) to anon, authenticated;
