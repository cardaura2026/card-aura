-- Card Aura · block generic guest names ("Aap", "You and your family", ...).
-- Same rule as the website (tools/guest-names.js): a name made ONLY of generic words is refused.
-- Paste into Supabase → SQL Editor → New query, then Run. Safe to run again.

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

-- RSVPs: refuse generic names.
create or replace function public.add_rsvp(p_id text, p_data jsonb)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_plan text;
  v_row  public.rsvps;
  v_bad  text;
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
  v_bad := public.name_problem(p_data ->> 'name');
  if v_bad is not null then
    raise exception 'generic_name: %', v_bad using errcode = 'P0001';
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

revoke execute on function public.add_rsvp(text, jsonb) from public;
grant execute on function public.add_rsvp(text, jsonb) to anon, authenticated;
