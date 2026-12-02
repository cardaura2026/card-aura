-- Card Aura · named invitations (stage 2).
-- Personal guest links, 50 per pack, open tracking, and generic-name blocking.
-- Paste into Supabase → SQL Editor → New query, then Run. Safe to run again.
-- Run 01_setup.sql first (already done).

-- ─────────────────────────────────────────────────────────────
-- Name rules (same as the website's tools/guest-names.js)
-- ─────────────────────────────────────────────────────────────
create or replace function public.name_problem(p_name text)
returns text
language plpgsql immutable set search_path = public
as $fn$
declare
  v_norm  text;
  v_words text[];
  v_w     text;
  v_generic constant text[] := array['+','a','aap','aapka','aapke','aapki','ahal','ahl','ahle','all','along','am','an','and','anyone','ap','apa','apka','apke','apki','app','aunt','auntie','aunties','aunty','aur','bahen','baji','begum','behen','behn','beloved','bhai','bhaijan','cousins','dear','doctor','dost','dostain','doston','dr','e','eng','engr','esteemed','everybody','everyone','fam','families','familly','family','famly','fmly','for','friend','friends','ghar','gharwalay','gharwale','gharwalon','guest','guests','ham','hamare','home','hon','honorable','honored','honourable','honoured','house','household','hum','invitee','invitees','jaan','janab','jee','ji','jnab','k','ka','kay','ke','key','khana','khanah','ki','kind','ky','log','logon','ma','maam','madam','madame','mehmaan','mehman','mehmanan','member','members','miss','mister','mohtaram','mohtarma','mr','mrs','ms','muhtaram','muhtarma','n','o','of','or','people','plus','prof','professor','relatives','respectable','respected','rishtedaar','rishtedar','s','saab','saaray','saath','sab','sabhi','sahab','sahib','sahiba','sahiban','saray','sare','sath','sb','sbhi','sir','sirs','someone','sub','tamaam','tamam','the','to','u','uncle','uncles','ur','w','walay','wale','wali','waly','with','y','ya','yall','you','your','youre','yours','yourself','yourselves','آنٹی','آپ','احباب','انکل','اور','اپ','اہل','باجی','بھائی','بہن','بیگم','تمام','جناب','جی','خانہ','دار','دوست','رشتہ','ساتھ','سب','سبھی','صاحب','صاحبہ','عزیز','فیملی','فیملیز','لوگ','محترم','محترمہ','مع','مہمان','مہمانان','والے','کا','کی','کے','گھر','گھروالے'];
begin
  v_norm := lower(normalize(coalesce(p_name, ''), NFKC));
  v_norm := regexp_replace(v_norm, '[\u200c\u200d\u064b-\u065f]', '', 'g');
  v_norm := replace(v_norm, '&', ' & ');
  v_norm := regexp_replace(v_norm, '[.,;:!?"()\[\]{}/\\|_*~`^''-]+', ' ', 'g');
  v_norm := btrim(regexp_replace(v_norm, '\s+', ' ', 'g'));
  if v_norm = '' then
    return 'Add a guest name';
  end if;
  if length(regexp_replace(v_norm, '[^[:alpha:]]', '', 'g')) < 2 then
    return 'Name is too short';
  end if;
  v_words := string_to_array(v_norm, ' ');
  foreach v_w in array v_words loop
    if not (v_w = any (v_generic) or regexp_replace(v_w, 's$', '') = any (v_generic) or v_w in ('&', '+')) then
      return null;  -- at least one real name word
    end if;
  end loop;
  return 'Generic names like Aap or You and your family are not allowed. Write the guest or household name.';
end;
$fn$;


grant execute on function public.name_problem(text) to anon, authenticated;

-- Normalised form used to stop the same name being added twice ("Ayesha & Family" = "ayesha  & family").
create or replace function public.name_key(p_name text)
returns text
language sql immutable set search_path = public
as $$
  select btrim(regexp_replace(regexp_replace(replace(
           regexp_replace(lower(normalize(coalesce(p_name, ''), NFKC)), '[‌‍ً-ٟ]', '', 'g'),
           '&', ' & '), '[.,;:!?"()\[\]{}/\\|_*~`^''-]+', ' ', 'g'), '\s+', ' ', 'g'));
$$;

-- ─────────────────────────────────────────────────────────────
-- Link limit per invitation: 50 for one pack. Only admins can change it.
-- ─────────────────────────────────────────────────────────────
alter table public.invitations add column if not exists link_limit int not null default 0;
alter table public.invitations drop constraint if exists invitations_link_limit_check;
alter table public.invitations add constraint invitations_link_limit_check check (link_limit between 0 and 100000);

create or replace function public.invitations_before_insert()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if not public.is_admin() then
    new.link_limit := case when new.plan = 'free' then 0 else 50 end;
  end if;
  return new;
end;
$$;
drop trigger if exists invitations_before_insert on public.invitations;
create trigger invitations_before_insert before insert on public.invitations
  for each row execute function public.invitations_before_insert();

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
    new.link_limit := old.link_limit;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

-- Invitations published before this script get one pack.
update public.invitations set link_limit = 50 where plan <> 'free' and link_limit = 0;

-- ─────────────────────────────────────────────────────────────
-- Guests: one row per named invitation link.
-- ─────────────────────────────────────────────────────────────
create table if not exists public.guests (
  id              uuid primary key default gen_random_uuid(),
  invitation_id   text not null references public.invitations (id) on delete cascade,
  token           text not null unique default substr(replace(gen_random_uuid()::text, '-', ''), 1, 16),
  name            text not null check (char_length(name) between 1 and 80),
  name_key        text not null,
  phone           text check (phone is null or char_length(phone) <= 30),
  party_size      int check (party_size is null or party_size between 1 and 50),
  side            text check (side is null or char_length(side) <= 40),
  created_at      timestamptz not null default now(),
  first_opened_at timestamptz,
  last_opened_at  timestamptz,
  open_count      int not null default 0,
  ever_opened     boolean not null default false,
  unique (invitation_id, name_key)
);
create index if not exists guests_invitation_idx on public.guests (invitation_id);
alter table public.guests enable row level security;

drop policy if exists "host or admin can read" on public.guests;
create policy "host or admin can read" on public.guests
  for select to authenticated using (
    public.is_admin()
    or exists (select 1 from public.invitations i where i.id = invitation_id and i.owner = auth.uid())
  );
revoke all on public.guests from anon, authenticated;
grant select on public.guests to authenticated;

alter table public.rsvps add column if not exists guest_id uuid references public.guests (id) on delete set null;
create index if not exists rsvps_guest_idx on public.rsvps (guest_id);

-- Helper: may the signed-in user manage this invitation?
create or replace function public.can_manage(p_invitation text)
returns boolean
language sql stable security definer set search_path = public
as $$
  select public.is_admin() or exists (
    select 1 from public.invitations where id = lower(p_invitation) and owner = auth.uid()
  );
$$;

-- Add many guests at once (from the Excel upload). Creates links up to the invitation's limit;
-- returns which rows got a link and which were refused, with the reason.
create or replace function public.add_guests(p_invitation text, p_rows jsonb)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_inv     public.invitations;
  v_used    int;
  v_row     jsonb;
  v_i       int := 0;
  v_name    text;
  v_key     text;
  v_bad     text;
  v_phone   text;
  v_size    int;
  v_guest   public.guests;
  v_created jsonb := '[]'::jsonb;
  v_refused jsonb := '[]'::jsonb;
begin
  if not public.can_manage(p_invitation) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select * into v_inv from public.invitations where id = lower(p_invitation) for update;
  if v_inv.plan = 'free' then
    raise exception 'named_links_not_included' using errcode = 'P0001';
  end if;
  if jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 2000 then
    raise exception 'too_many_rows' using errcode = 'P0001';
  end if;
  select count(*) into v_used from public.guests where invitation_id = v_inv.id;

  for v_row in select * from jsonb_array_elements(p_rows) loop
    v_i := v_i + 1;
    v_name := btrim(regexp_replace(coalesce(v_row ->> 'name', ''), '\s+', ' ', 'g'));
    v_bad := public.name_problem(v_name);
    if v_bad is null and char_length(v_name) > 80 then v_bad := 'Name is too long (80 characters at most)'; end if;
    v_key := public.name_key(v_name);
    if v_bad is null and exists (select 1 from public.guests where invitation_id = v_inv.id and name_key = v_key) then
      v_bad := 'Already on your guest list';
    end if;
    if v_bad is null and v_used >= v_inv.link_limit then
      v_bad := 'Over your limit of ' || v_inv.link_limit || ' links';
    end if;
    if v_bad is not null then
      v_refused := v_refused || jsonb_build_object('row', coalesce((v_row ->> 'row')::int, v_i), 'name', left(v_name, 80), 'reason', v_bad);
      continue;
    end if;
    v_phone := nullif(left(regexp_replace(coalesce(v_row ->> 'phone', ''), '[^0-9+]', '', 'g'), 30), '');
    v_size := case when (v_row ->> 'size') ~ '^[0-9]{1,2}$' and (v_row ->> 'size')::int between 1 and 50 then (v_row ->> 'size')::int end;
    insert into public.guests (invitation_id, name, name_key, phone, party_size, side)
    values (v_inv.id, v_name, v_key, v_phone, v_size, nullif(left(btrim(coalesce(v_row ->> 'side', '')), 40), ''))
    returning * into v_guest;
    v_used := v_used + 1;
    v_created := v_created || jsonb_build_object('row', coalesce((v_row ->> 'row')::int, v_i), 'id', v_guest.id, 'token', v_guest.token, 'name', v_guest.name);
  end loop;

  return jsonb_build_object('created', v_created, 'refused', v_refused, 'used', v_used, 'limit', v_inv.link_limit);
end;
$$;

-- Fix a guest's name or number. The link stays the same.
create or replace function public.update_guest(p_id uuid, p_name text, p_phone text, p_size int)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_g   public.guests;
  v_bad text;
  v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
begin
  select * into v_g from public.guests where id = p_id;
  if v_g.id is null or not public.can_manage(v_g.invitation_id) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  v_bad := public.name_problem(v_name);
  if v_bad is not null then raise exception 'bad_name: %', v_bad using errcode = 'P0001'; end if;
  if exists (select 1 from public.guests where invitation_id = v_g.invitation_id and name_key = public.name_key(v_name) and id <> p_id) then
    raise exception 'bad_name: Already on your guest list' using errcode = 'P0001';
  end if;
  update public.guests set
    name = left(v_name, 80), name_key = public.name_key(v_name),
    phone = nullif(left(regexp_replace(coalesce(p_phone, ''), '[^0-9+]', '', 'g'), 30), ''),
    party_size = case when p_size between 1 and 50 then p_size end
  where id = p_id;
end;
$$;

-- Delete a guest and get the link back, only if the link was never opened.
create or replace function public.delete_guest(p_id uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare v_g public.guests;
begin
  select * into v_g from public.guests where id = p_id;
  if v_g.id is null or not public.can_manage(v_g.invitation_id) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if v_g.ever_opened or exists (select 1 from public.rsvps where guest_id = p_id) then
    raise exception 'guest_already_opened' using errcode = 'P0001';
  end if;
  delete from public.guests where id = p_id;
end;
$$;

-- Clear "opened" after the host opened a guest's link by mistake while signed out.
-- The link still counts as used, so it can't be deleted and reused.
create or replace function public.reset_guest_open(p_id uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare v_g public.guests;
begin
  select * into v_g from public.guests where id = p_id;
  if v_g.id is null or not public.can_manage(v_g.invitation_id) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  update public.guests set first_opened_at = null, last_opened_at = null, open_count = 0 where id = p_id;
end;
$$;

-- A guest opens their personal link: returns their invitation and their name.
create or replace function public.open_guest(p_token text)
returns jsonb
language sql stable security definer set search_path = public
as $$
  select jsonb_build_object(
    'guest', jsonb_build_object('id', g.id, 'token', g.token, 'name', g.name, 'size', g.party_size),
    'invite', jsonb_build_object(
      'id', i.id,
      'data', i.data || jsonb_build_object('plan', i.plan, 'createdBy', i.owner),
      'rsvps', coalesce((
        select jsonb_agg(r.data || jsonb_build_object('id', r.id, 'inviteId', r.invitation_id, 'guestId', r.guest_id) order by r.created_at)
        from public.rsvps r where r.invitation_id = i.id
      ), '[]'::jsonb)
    )
  )
  from public.guests g join public.invitations i on i.id = g.invitation_id
  where g.token = lower(p_token);
$$;

-- Called when the guest taps the wax seal. Opens by the host or an admin aren't counted.
create or replace function public.mark_guest_opened(p_token text)
returns text
language plpgsql security definer set search_path = public
as $$
declare v_g public.guests;
begin
  select * into v_g from public.guests where token = lower(p_token);
  if v_g.id is null then return 'not_found'; end if;
  if auth.uid() is not null and public.can_manage(v_g.invitation_id) then return 'preview'; end if;
  update public.guests set
    first_opened_at = coalesce(first_opened_at, now()),
    last_opened_at = now(),
    open_count = open_count + 1,
    ever_opened = true
  where id = v_g.id;
  return 'counted';
end;
$$;

-- Invitations on a paid plan open only through personal links (or for the host and admins).
-- Free invitations keep one shareable link.
create or replace function public.get_invitation(p_id text)
returns jsonb
language sql stable security definer set search_path = public
as $$
  select jsonb_build_object(
    'id', i.id,
    'data', i.data || jsonb_build_object('plan', i.plan, 'createdBy', i.owner, 'linkLimit', i.link_limit),
    'rsvps', coalesce((
      select jsonb_agg(r.data || jsonb_build_object('id', r.id, 'inviteId', r.invitation_id, 'guestId', r.guest_id) order by r.created_at)
      from public.rsvps r where r.invitation_id = i.id
    ), '[]'::jsonb)
  )
  from public.invitations i
  where i.id = lower(p_id)
    and (i.plan = 'free' or i.owner = auth.uid() or public.is_admin());
$$;

-- RSVPs: from a personal link the name is the guest's own, and a new reply replaces the old one.
drop function if exists public.add_rsvp(text, jsonb);
create or replace function public.add_rsvp(p_id text, p_data jsonb, p_token text default null)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_inv  public.invitations;
  v_g    public.guests;
  v_row  public.rsvps;
  v_bad  text;
  v_data jsonb;
begin
  select * into v_inv from public.invitations where id = lower(p_id);
  if v_inv.id is null then
    raise exception 'invitation_not_found' using errcode = 'P0002';
  end if;
  if v_inv.plan = 'free' then
    raise exception 'rsvp_not_included' using errcode = 'P0001';
  end if;
  if jsonb_typeof(p_data) <> 'object' or pg_column_size(p_data) >= 8000 then
    raise exception 'rsvp_too_large' using errcode = 'P0001';
  end if;
  v_data := (p_data - 'id' - 'inviteId' - 'guestId' - 'guestToken') || jsonb_build_object('at', (extract(epoch from now()) * 1000)::bigint);
  if p_token is not null then
    select * into v_g from public.guests where token = lower(p_token) and invitation_id = v_inv.id;
    if v_g.id is null then
      raise exception 'guest_not_found' using errcode = 'P0002';
    end if;
    v_data := v_data || jsonb_build_object('name', v_g.name);
    delete from public.rsvps where guest_id = v_g.id;
  else
    if not (auth.uid() is not null and public.can_manage(v_inv.id)) then
      raise exception 'personal_link_required' using errcode = 'P0001';
    end if;
    v_bad := public.name_problem(p_data ->> 'name');
    if v_bad is not null then
      raise exception 'generic_name: %', v_bad using errcode = 'P0001';
    end if;
  end if;
  if (select count(*) from public.rsvps where invitation_id = v_inv.id) >= 5000 then
    raise exception 'rsvp_limit' using errcode = 'P0001';
  end if;
  insert into public.rsvps (invitation_id, data, guest_id)
  values (v_inv.id, v_data, v_g.id)
  returning * into v_row;
  return v_row.data || jsonb_build_object('id', v_row.id, 'inviteId', v_row.invitation_id, 'guestId', v_row.guest_id);
end;
$$;

-- ─────────────────────────────────────────────────────────────
-- Access
-- ─────────────────────────────────────────────────────────────
revoke execute on function public.add_guests(text, jsonb), public.update_guest(uuid, text, text, int),
  public.delete_guest(uuid), public.reset_guest_open(uuid), public.open_guest(text),
  public.mark_guest_opened(text), public.add_rsvp(text, jsonb, text), public.can_manage(text),
  public.get_invitation(text), public.invitations_before_insert(), public.name_key(text) from public;
grant execute on function public.add_guests(text, jsonb), public.update_guest(uuid, text, text, int),
  public.delete_guest(uuid), public.reset_guest_open(uuid), public.can_manage(text) to authenticated;
grant execute on function public.open_guest(text), public.mark_guest_opened(text),
  public.add_rsvp(text, jsonb, text), public.get_invitation(text), public.name_key(text) to anon, authenticated;
