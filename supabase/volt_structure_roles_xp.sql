-- =====================================================================
-- Volt: course/module enforcement, owner vs professional roles, XP fix,
--       student posting fix.
--
-- Run in Supabase -> SQL Editor AFTER:
--   schema.sql, lessons_admin.sql, volt_community_and_verification.sql,
--   ai_moderation_and_assistant.sql   (this file replaces volt_can_post()
--   from that one, so run THIS file last; if you ever re-run the AI file,
--   run this one again afterwards)
-- Safe to re-run.
--
-- WHO CAN DO WHAT (after this file)
--   OWNER         volt.circuits@gmail.com (confirmed email). Everything:
--                 all courses / modules / lessons, Admin Panel (instructor
--                 applications + reports), approves professionals.
--   PROFESSIONAL  an approved, verified instructor (role = 'instructor' and
--                 is_verified_pro). Can create courses, modules and lessons
--                 and edit / publish / delete ONLY their own. Cannot see the
--                 Admin Panel and cannot touch other people's lessons.
--   STUDENT       everyone else.
--   (profiles.is_admin = true is kept for compatibility: owner-level lesson
--    rights, but no Admin Panel. Leave it false for everyone but yourself.)
-- =====================================================================


-- =====================================================================
-- 0. The owner automatically has admin rights
-- =====================================================================
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
           (select p.is_admin from public.profiles p
             where p.id = (select auth.uid())),
           false
         )
         or public.is_owner();
$$;

revoke execute on function public.is_admin() from public, anon;
grant  execute on function public.is_admin() to authenticated;


-- =====================================================================
-- 1. HEAL DATA (this is what usually breaks student posting)
-- =====================================================================

-- 1a. Every auth user must have a profile (xp, enrollments hang off it).
insert into public.profiles (id, display_name, username)
select u.id,
       coalesce(nullif(u.raw_user_meta_data ->> 'full_name', ''),
                split_part(coalesce(u.email, 'learner'), '@', 1)),
       split_part(coalesce(u.email, 'learner'), '@', 1) || '_' || substr(u.id::text, 1, 4)
from auth.users u
where not exists (select 1 from public.profiles p where p.id = u.id)
on conflict do nothing;

-- 1b. The default course exists, has a community space, and everyone is in it.
insert into public.courses (title, description, owner_id, published, is_default)
select 'Volt Fundamentals',
       'Voltage, current, circuits and logic: the core Volt learning path.',
       null, true, true
where not exists (select 1 from public.courses where is_default);

insert into public.volt_spaces (course_id, name, slug, description)
select c.id,
       c.title,
       trim(both '-' from lower(regexp_replace(c.title, '[^a-zA-Z0-9]+', '-', 'g')))
         || '-' || substr(c.id::text, 1, 6),
       c.description
from public.courses c
where not exists (select 1 from public.volt_spaces s where s.course_id = c.id);

insert into public.enrollments (user_id, course_id)
select p.id, c.id
from public.profiles p cross join public.courses c
where c.is_default
on conflict do nothing;

-- 1c. Every course that has lessons (and the default course) gets a first
--     module, so no lesson is left outside a module.
insert into public.modules (course_id, title, position)
select c.id,
       case when c.is_default then 'Getting started' else 'Module 1' end,
       0
from public.courses c
where not exists (select 1 from public.modules m where m.course_id = c.id)
  and (c.is_default
       or exists (select 1 from public.lessons l where l.course_id = c.id));

-- 1d. Link every lesson to a course and a module of that course.
update public.lessons
   set course_id = (select id from public.courses
                     where is_default order by created_at limit 1)
 where course_id is null;

update public.lessons l
   set module_id = (select m.id from public.modules m
                     where m.course_id = l.course_id
                     order by m.position, m.created_at limit 1)
 where l.module_id is null
    or not exists (select 1 from public.modules m
                    where m.id = l.module_id and m.course_id = l.course_id);

-- 1e. Level was never updated. Recompute it from XP (600 XP per level, the
--     same curve the "Lesson completed" XP bar draws).
update public.profiles set level = 1 + xp / 600;


-- =====================================================================
-- 2. ENFORCE: a lesson always lives in a module inside a course
-- =====================================================================

-- No more silent "default course": the author must choose.
drop trigger  if exists lessons_default_course_trg on public.lessons;
drop function if exists public.lessons_default_course();

-- Deleting a course/module that still has lessons is refused (move or
-- delete the lessons first) instead of orphaning them.
alter table public.lessons drop constraint if exists lessons_course_id_fkey;
alter table public.lessons
  add constraint lessons_course_id_fkey
  foreign key (course_id) references public.courses (id) on delete restrict;

alter table public.lessons drop constraint if exists lessons_module_id_fkey;
alter table public.lessons
  add constraint lessons_module_id_fkey
  foreign key (module_id) references public.modules (id) on delete restrict;

alter table public.lessons alter column course_id set not null;
alter table public.lessons alter column module_id set not null;

-- Lesson order is now per course (it used to be global, so two authors
-- picking the same "next order" collided).
alter table public.lessons drop constraint if exists lessons_position_key;
alter table public.lessons drop constraint if exists lessons_course_position_key;
alter table public.lessons
  add constraint lessons_course_position_key
  unique (course_id, position) deferrable initially deferred;

-- Friendly errors + the module must belong to the course.
create or replace function public.lessons_check_structure()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.course_id is null or new.module_id is null then
    raise exception 'A lesson must belong to a course and a module.'
      using errcode = '23502';
  end if;
  if not exists (
    select 1 from public.modules m
    where m.id = new.module_id and m.course_id = new.course_id
  ) then
    raise exception 'The chosen module does not belong to the chosen course.'
      using errcode = '23514';
  end if;
  return new;
end;
$$;

drop trigger if exists lessons_check_structure_trg on public.lessons;
create trigger lessons_check_structure_trg
  before insert or update of course_id, module_id on public.lessons
  for each row execute function public.lessons_check_structure();


-- =====================================================================
-- 3. PROFESSIONALS cannot grant themselves owner-level powers
-- =====================================================================
-- Only the owner/admin may mark a course "default" (= auto-enrol everyone),
-- and a professional can only create courses in their own name.
-- (auth.uid() is null in the SQL editor, so your own migrations still work.)
create or replace function public.courses_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is not null and not public.is_admin() then
    if new.is_default then
      raise exception 'Only the owner can make a course the default course.'
        using errcode = '42501';
    end if;
    if tg_op = 'INSERT' then
      new.owner_id := (select auth.uid());
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists courses_guard_trg on public.courses;
create trigger courses_guard_trg
  before insert or update on public.courses
  for each row execute function public.courses_guard();


-- =====================================================================
-- 4. STUDENT POSTING: join the course automatically
-- =====================================================================
-- The insert policy requires enrollment. This runs BEFORE the policy check,
-- so a student who simply is not enrolled yet (new course, old account) can
-- still post in any published course space.
create or replace function public.volt_posts_autoenroll()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.enrollments (user_id, course_id)
  select new.author_id, s.course_id
  from public.volt_spaces s
  join public.courses c on c.id = s.course_id and c.published
  where s.id = new.space_id
  on conflict do nothing;
  return new;
end;
$$;

drop trigger if exists volt_posts_autoenroll_trg on public.volt_posts;
create trigger volt_posts_autoenroll_trg
  before insert on public.volt_posts
  for each row execute function public.volt_posts_autoenroll();


-- Students now post ONLY through the `moderate-post` Edge Function (the AI
-- file removed the direct INSERT policy), and that function refuses anyone
-- volt_can_post() says no to. The original version said no to every student
-- who was not enrolled yet, which is the "Join this course space before
-- posting" error. This version enrols the student in a published course on
-- the spot (they could already do that themselves), then answers.
create or replace function public.volt_can_post(p_user uuid, p_space uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  -- admins and verified professionals may post in any space
  if exists (
    select 1 from public.profiles pr
    where pr.id = p_user
      and (pr.is_admin or (pr.role = 'instructor' and pr.is_verified_pro))
  ) then
    return true;
  end if;

  insert into public.enrollments (user_id, course_id)
  select p_user, s.course_id
  from public.volt_spaces s
  join public.courses c on c.id = s.course_id and c.published
  where s.id = p_space
  on conflict do nothing;

  return exists (
    select 1
    from public.volt_spaces s
    join public.enrollments e on e.course_id = s.course_id
    where s.id = p_space and e.user_id = p_user
  );
end;
$$;

revoke execute on function public.volt_can_post(uuid, uuid) from public, anon, authenticated;
grant  execute on function public.volt_can_post(uuid, uuid) to service_role;


-- =====================================================================
-- 5. XP: award what the lesson says, level up, and don't let drafts block
-- =====================================================================
-- Old version: always +50 XP (the app promised the lesson's own XP), never
-- touched `level`, and required EVERY lower-position lesson (drafts and
-- other courses included) to be done first.
drop function if exists public.complete_lesson(integer);

create or replace function public.complete_lesson(p_lesson_id integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid        uuid := (select auth.uid());
  l          record;
  reward     integer;
  n          integer;
  inserted   boolean;
  total_xp   integer;
  new_level  integer;
begin
  if uid is null then
    raise exception 'not authenticated';
  end if;

  select id, position, course_id, published, content
    into l
    from public.lessons
   where id = p_lesson_id;
  if not found then
    raise exception 'unknown lesson';
  end if;
  if not l.published then
    raise exception 'this lesson is not published';
  end if;

  -- Earlier PUBLISHED lessons of the SAME course must be done first.
  if exists (
    select 1
    from public.lessons x
    where x.course_id = l.course_id
      and x.published
      and x.position < l.position
      and not exists (
        select 1 from public.lesson_progress p
        where p.user_id = uid and p.lesson_id = x.id
      )
  ) then
    raise exception 'previous lessons are not complete';
  end if;

  -- XP comes from the lesson itself (content.xp, default 10), capped at 100
  -- so an author can't mint unlimited XP.
  reward := case
    when (l.content ->> 'xp') ~ '^[0-9]{1,4}$'
      then least((l.content ->> 'xp')::integer, 100)
    else 10
  end;

  insert into public.profiles (id) values (uid) on conflict (id) do nothing;

  insert into public.lesson_progress (user_id, lesson_id)
  values (uid, p_lesson_id)
  on conflict do nothing;
  get diagnostics n = row_count;
  inserted := n > 0;

  -- Doing a lesson makes you a member of its course (and its community).
  insert into public.enrollments (user_id, course_id)
  values (uid, l.course_id)
  on conflict do nothing;

  if inserted then
    update public.profiles
       set xp    = xp + reward,
           level = 1 + (xp + reward) / 600
     where id = uid
    returning xp, level into total_xp, new_level;
  else
    reward := 0;  -- replaying a finished lesson earns nothing
    select xp, level into total_xp, new_level
      from public.profiles where id = uid;
  end if;

  return jsonb_build_object(
    'awarded',           reward,
    'already_completed', not inserted,
    'total_xp',          coalesce(total_xp, 0),
    'level',             coalesce(new_level, 1)
  );
end;
$$;

revoke execute on function public.complete_lesson(integer) from public, anon;
grant  execute on function public.complete_lesson(integer) to authenticated;


-- =====================================================================
-- 6. PROFILE PICTURES
-- =====================================================================
-- Clients may now also set avatar_url (they still cannot touch xp, role...).
grant update (avatar_url) on public.profiles to authenticated;

-- The picture must live in the caller's own folder of the public
-- volt-attachments bucket (no hot-linked / someone else's images).
create or replace function public.profiles_check_avatar()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.avatar_url is distinct from old.avatar_url
     and new.avatar_url is not null
     and (select auth.uid()) is not null
     and new.avatar_url !~ (
           '/storage/v1/object/public/volt-attachments/'
           || (select auth.uid())::text || '/'
         ) then
    raise exception 'Profile picture must be uploaded through the app.'
      using errcode = '23514';
  end if;
  return new;
end;
$$;

drop trigger if exists profiles_check_avatar_trg on public.profiles;
create trigger profiles_check_avatar_trg
  before update of avatar_url on public.profiles
  for each row execute function public.profiles_check_avatar();


-- =====================================================================
-- 7. LESSON PICTURES (bucket for images shown inside lessons)
-- =====================================================================
-- Public read (the lesson player loads them by URL). Only the owner, admins
-- and verified professionals may upload, each into their own <uid>/ folder.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('lesson-media', 'lesson-media', true, 2097152,
        array['image/jpeg', 'image/png', 'image/webp', 'image/svg+xml'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "lesson-media: authors upload" on storage.objects;
create policy "lesson-media: authors upload" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'lesson-media'
    and (public.is_admin() or public.is_instructor())
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "lesson-media: authors delete own" on storage.objects;
create policy "lesson-media: authors delete own" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'lesson-media'
    and ((storage.foldername(name))[1] = (select auth.uid())::text
         or public.is_admin())
  );


-- Make the API pick up the new foreign keys / function signature.
notify pgrst, 'reload schema';
