-- =====================================================================
-- Volt: lessons + admin migration
-- Run once in Supabase Dashboard -> SQL Editor -> New query, AFTER schema.sql.
-- Safe to re-run.
-- =====================================================================

-- ---------- admin flag ----------------------------------------------
-- Only you. The app can never set this: clients only have UPDATE on
-- (username, display_name), see schema.sql.
alter table public.profiles
  add column if not exists is_admin boolean not null default false;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select p.is_admin from public.profiles p where p.id = (select auth.uid())),
    false
  );
$$;

revoke execute on function public.is_admin() from public, anon;
grant  execute on function public.is_admin() to authenticated;

-- ---------- lesson content columns ----------------------------------
do $$
begin
  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'lessons' and column_name = 'published'
  ) then
    alter table public.lessons
      add column published boolean not null default false;
    -- Lessons that existed before this migration stay visible.
    update public.lessons set published = true;
  end if;
end $$;

alter table public.lessons
  add column if not exists summary    text  not null default '',
  add column if not exists content    jsonb not null default '[]'::jsonb,
  add column if not exists updated_at timestamptz not null default now();

-- `position` was UNIQUE NOT NULL; make it deferrable so reordering can swap
-- two lessons inside one statement/transaction.
alter table public.lessons drop constraint if exists lessons_position_key;
alter table public.lessons
  add constraint lessons_position_key unique (position) deferrable initially deferred;

-- ---------- policies -------------------------------------------------
drop policy if exists "lessons are readable by signed-in users" on public.lessons;

create policy "published lessons are readable, admin reads all"
  on public.lessons for select to authenticated
  using (published or public.is_admin());

create policy "admin can insert lessons"
  on public.lessons for insert to authenticated
  with check (public.is_admin());

create policy "admin can update lessons"
  on public.lessons for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

create policy "admin can delete lessons"
  on public.lessons for delete to authenticated
  using (public.is_admin());

-- ---------- completion ignores unpublished drafts -------------------
create or replace function public.complete_lesson(p_lesson_id integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  this_position integer;
begin
  if uid is null then
    raise exception 'not authenticated';
  end if;

  select position into this_position
  from public.lessons where id = p_lesson_id and published;
  if this_position is null then
    raise exception 'unknown lesson';
  end if;

  if exists (
    select 1 from public.lessons l
    where l.position < this_position
      and l.published
      and not exists (
        select 1 from public.lesson_progress p
        where p.user_id = uid and p.lesson_id = l.id
      )
  ) then
    raise exception 'previous lessons are not complete';
  end if;

  insert into public.lesson_progress (user_id, lesson_id)
  values (uid, p_lesson_id)
  on conflict do nothing;

  if found then
    update public.profiles
       set xp = xp + coalesce(
         (select nullif(l.content ->> 'xp', '')::integer
            from public.lessons l where l.id = p_lesson_id),
         10)
     where id = uid;
  end if;
end;
$$;

revoke execute on function public.complete_lesson(integer) from public, anon;
grant  execute on function public.complete_lesson(integer) to authenticated;

-- ---------- make yourself the admin ----------------------------------
-- 1. Sign up / log in once in the app with your real account.
-- 2. Run this with your own email (Dashboard -> SQL Editor):
--
--    update public.profiles
--       set is_admin = true
--     where id = (select id from auth.users where email = 'YOUR_EMAIL_HERE');
--
-- Nobody else is ever admin unless you run the same statement for them.
