-- =====================================================================
-- Profile names: fix accounts that show "Learner" instead of their name.
-- Run in Supabase Dashboard -> SQL Editor. Safe to run more than once.
--
-- 0. (optional) See who is affected before fixing:
--
--   select u.id, u.email,
--          u.raw_user_meta_data ->> 'full_name' as full_name,
--          u.raw_user_meta_data ->> 'name'      as google_name,
--          p.id is null                         as missing_profile,
--          p.display_name, p.username
--     from auth.users u
--     left join public.profiles p on p.id = u.id
--    where p.id is null
--       or coalesce(trim(p.display_name), '') = ''
--       or coalesce(trim(p.username), '') = '';
-- =====================================================================

-- 1. Every account gets a profiles row (the app reads the name from it).
insert into public.profiles (id, display_name, username)
select u.id,
       coalesce(nullif(trim(u.raw_user_meta_data ->> 'full_name'), ''),
                nullif(trim(u.raw_user_meta_data ->> 'name'), ''),
                split_part(coalesce(u.email, 'learner'), '@', 1)),
       split_part(coalesce(u.email, 'learner'), '@', 1) || '_' || substr(u.id::text, 1, 4)
  from auth.users u
 where not exists (select 1 from public.profiles p where p.id = u.id)
on conflict do nothing;

-- 2. Fill blank names from what the account was signed up with.
update public.profiles p
   set display_name = coalesce(nullif(trim(u.raw_user_meta_data ->> 'full_name'), ''),
                               nullif(trim(u.raw_user_meta_data ->> 'name'), ''),
                               split_part(coalesce(u.email, 'learner'), '@', 1))
  from auth.users u
 where u.id = p.id
   and coalesce(trim(p.display_name), '') = '';

update public.profiles p
   set username = split_part(coalesce(u.email, 'learner'), '@', 1) || '_' || substr(u.id::text, 1, 4)
  from auth.users u
 where u.id = p.id
   and coalesce(trim(p.username), '') = ''
   and not exists (
     select 1 from public.profiles q
      where q.username = split_part(coalesce(u.email, 'learner'), '@', 1) || '_' || substr(u.id::text, 1, 4)
   );

-- 3. New sign-ups: also use Google's "name", and never fail the sign-up
--    if a row already exists.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name, username)
  values (
    new.id,
    coalesce(nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''),
             nullif(trim(new.raw_user_meta_data ->> 'name'), ''),
             split_part(coalesce(new.email, 'learner'), '@', 1)),
    split_part(coalesce(new.email, 'learner'), '@', 1) || '_' || substr(new.id::text, 1, 4)
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

revoke execute on function public.handle_new_user() from public, anon, authenticated;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- 4. Signed-in users must be able to read profiles (the app's own row,
--    leaderboard names). Recreated only if it went missing.
do $$
begin
  if not exists (
    select 1 from pg_policies
     where schemaname = 'public' and tablename = 'profiles'
       and policyname = 'profiles are readable by signed-in users'
  ) then
    create policy "profiles are readable by signed-in users"
      on public.profiles for select to authenticated
      using (true);
  end if;
end $$;

grant select on public.profiles to authenticated;
