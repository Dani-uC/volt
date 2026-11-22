-- =====================================================================
-- Volt: Supabase schema
-- Run this once in Supabase Dashboard -> SQL Editor -> New query.
-- =====================================================================

-- ---------- profiles ------------------------------------------------
create table public.profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  username     text unique,
  display_name text,
  xp           integer not null default 0,
  streak       integer not null default 0,
  level        integer not null default 1,
  created_at   timestamptz not null default now()
);

alter table public.profiles enable row level security;

-- Everyone signed in can read profiles (needed for the leaderboard).
-- Only public fields live here; email stays in auth.users.
create policy "profiles are readable by signed-in users"
  on public.profiles for select to authenticated
  using (true);

create policy "users can update their own profile"
  on public.profiles for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

-- Clients may only change their name fields. xp / streak / level are
-- written by server-side functions, so they can't be edited from the app.
revoke update on public.profiles from authenticated;
grant update (username, display_name) on public.profiles to authenticated;

create index profiles_xp_idx on public.profiles (xp desc);

-- Auto-create a profile whenever someone signs up.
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
    coalesce(nullif(new.raw_user_meta_data ->> 'full_name', ''),
             split_part(coalesce(new.email, 'learner'), '@', 1)),
    split_part(coalesce(new.email, 'learner'), '@', 1) || '_' || substr(new.id::text, 1, 4)
  );
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------- lessons (content, read-only for the app) ----------------
create table public.lessons (
  id       integer generated always as identity primary key,
  position integer not null unique,
  title    text not null,
  minutes  integer not null
);

alter table public.lessons enable row level security;

create policy "lessons are readable by signed-in users"
  on public.lessons for select to authenticated
  using (true);

insert into public.lessons (position, title, minutes) values
  (1, 'Voltage & Current',     6),
  (2, 'Ohm''s Law',            8),
  (3, 'Series Circuits',       7),
  (4, 'Parallel Circuits',     8),
  (5, 'Capacitors',           10),
  (6, 'Diodes & Rectifiers',   9),
  (7, 'Logic Gates',          12);

-- ---------- lesson_progress -----------------------------------------
create table public.lesson_progress (
  user_id      uuid    not null references auth.users (id) on delete cascade,
  lesson_id    integer not null references public.lessons (id) on delete cascade,
  completed_at timestamptz not null default now(),
  primary key (user_id, lesson_id)
);

alter table public.lesson_progress enable row level security;

-- Read-only from the client; rows are created by complete_lesson() below.
create policy "users can read their own progress"
  on public.lesson_progress for select to authenticated
  using (user_id = (select auth.uid()));

-- Marks a lesson done (in order) and awards XP. Call from the app with:
--   supabase.rpc('complete_lesson', params: {'p_lesson_id': id})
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

  select position into this_position from public.lessons where id = p_lesson_id;
  if this_position is null then
    raise exception 'unknown lesson';
  end if;

  -- every earlier lesson must already be completed
  if exists (
    select 1 from public.lessons l
    where l.position < this_position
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
    update public.profiles set xp = xp + 50 where id = uid;
  end if;
end;
$$;

revoke execute on function public.complete_lesson(integer) from public, anon;
grant  execute on function public.complete_lesson(integer) to authenticated;

-- ---------- badges ---------------------------------------------------
create table public.badges (
  id       integer generated always as identity primary key,
  key      text not null unique,
  label    text not null,
  icon_key text not null
);

create table public.user_badges (
  user_id   uuid    not null references auth.users (id) on delete cascade,
  badge_id  integer not null references public.badges (id) on delete cascade,
  earned_at timestamptz not null default now(),
  primary key (user_id, badge_id)
);

alter table public.badges      enable row level security;
alter table public.user_badges enable row level security;

create policy "badges are readable by signed-in users"
  on public.badges for select to authenticated using (true);

create policy "users can read their own badges"
  on public.user_badges for select to authenticated
  using (user_id = (select auth.uid()));

insert into public.badges (key, label, icon_key) values
  ('first_spark',  'First Spark',  'bolt'),
  ('streak_7',     '7-Day Streak', 'whatshot'),
  ('logic_master', 'Logic Master', 'memory');

-- ---------- circuits (saved from the simulator) ---------------------
create table public.circuits (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name            text not null,
  node_count      integer not null default 0,
  component_count integer not null default 0,
  data            jsonb not null default '{}'::jsonb,   -- the simulator's circuit graph
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

create index circuits_user_idx on public.circuits (user_id, created_at desc);

alter table public.circuits enable row level security;

create policy "users can read their own circuits"
  on public.circuits for select to authenticated
  using (user_id = (select auth.uid()));

create policy "users can insert their own circuits"
  on public.circuits for insert to authenticated
  with check (user_id = (select auth.uid()));

create policy "users can update their own circuits"
  on public.circuits for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "users can delete their own circuits"
  on public.circuits for delete to authenticated
  using (user_id = (select auth.uid()));
