-- Card Aura · add the team's admin accounts.
-- Replace the four example emails with your own (lowercase), then Run in Supabase → SQL Editor.
-- Each admin then creates an account on the website with that same email.

insert into public.admins (email) values
  ('admin1@example.com'),
  ('admin2@example.com'),
  ('admin3@example.com'),
  ('admin4@example.com')
on conflict (email) do nothing;

-- To remove someone later:
-- delete from public.admins where email = 'name@example.com';

-- To see the current list:
-- select * from public.admins;
