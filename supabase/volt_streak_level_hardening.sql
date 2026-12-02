-- =====================================================================
-- Applied to the live "volt" project (Dec 2026). Idempotent where possible.
--   1. Daily streak (profiles.last_active_date + complete_lesson)
--   2. Level always follows XP (trigger), 600 XP per level
--   3. Least-privilege grants found by the Supabase advisor
-- =====================================================================

-- ---- 1. streak -------------------------------------------------------
alter table public.profiles add column if not exists last_active_date date;

create or replace function public.complete_lesson(p_lesson_id integer)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  uid        uuid := (select auth.uid());
  today      date := (now() at time zone 'utc')::date;
  l          record;
  reward     integer;
  n          integer;
  inserted   boolean;
  total_xp   integer;
  new_level  integer;
  new_streak integer;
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

  -- XP comes from the lesson itself (content.xp, default 10), capped at 100.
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
    -- Same day keeps the streak, consecutive day extends it, a gap restarts at 1.
    update public.profiles
       set xp    = xp + reward,
           level = 1 + (xp + reward) / 600,
           streak = case
                      when last_active_date = today     then greatest(streak, 1)
                      when last_active_date = today - 1 then streak + 1
                      else 1
                    end,
           last_active_date = today
     where id = uid
    returning xp, level, streak into total_xp, new_level, new_streak;
  else
    reward := 0;  -- replaying a finished lesson earns nothing
    select xp, level, streak into total_xp, new_level, new_streak
      from public.profiles where id = uid;
  end if;

  return jsonb_build_object(
    'awarded',           reward,
    'already_completed', not inserted,
    'total_xp',          coalesce(total_xp, 0),
    'level',             coalesce(new_level, 1),
    'streak',            coalesce(new_streak, 0)
  );
end;
$function$;

-- ---- 2. level follows XP however XP changes --------------------------
create or replace function public.profiles_sync_level()
 returns trigger
 language plpgsql
 set search_path to ''
as $function$
begin
  new.level := 1 + greatest(coalesce(new.xp, 0), 0) / 600;
  return new;
end;
$function$;

revoke execute on function public.profiles_sync_level() from public, anon, authenticated;

drop trigger if exists profiles_sync_level_trg on public.profiles;
create trigger profiles_sync_level_trg
  before insert or update of xp on public.profiles
  for each row execute function public.profiles_sync_level();

update public.profiles
   set level = 1 + greatest(coalesce(xp, 0), 0) / 600
 where level is distinct from 1 + greatest(coalesce(xp, 0), 0) / 600;

-- ---- 3. hardening ----------------------------------------------------
-- The feed/comment views are SECURITY DEFINER ON PURPOSE (they mask anonymous
-- authors; the base tables only let users read their own rows). Read-only for users:
revoke insert, update, delete, truncate, references, trigger
  on public.volt_feed_view, public.volt_comments_view
  from authenticated, anon;

-- Trigger / event-trigger functions never need to be callable through the REST API.
revoke execute on function public.courses_guard() from public, anon, authenticated;
revoke execute on function public.create_space_for_course() from public, anon, authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
revoke execute on function public.instructor_application_status_changed() from public, anon, authenticated;
revoke execute on function public.instructor_applications_before_update() from public, anon, authenticated;
revoke execute on function public.lessons_check_structure() from public, anon, authenticated;
revoke execute on function public.profiles_check_avatar() from public, anon, authenticated;
revoke execute on function public.profiles_enroll_defaults() from public, anon, authenticated;
revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
revoke execute on function public.volt_comments_count() from public, anon, authenticated;
revoke execute on function public.volt_posts_autoenroll() from public, anon, authenticated;
revoke execute on function public.volt_posts_validate() from public, anon, authenticated;
revoke execute on function public.volt_sync_solved() from public, anon, authenticated;
revoke execute on function public.volt_upvotes_count() from public, anon, authenticated;

alter function public.instructor_applications_before_update() set search_path = '';
