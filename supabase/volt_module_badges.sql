-- =====================================================================
-- Module / course / lesson-count badges, always re-checked.
-- Run once in Supabase Dashboard -> SQL Editor. Safe to re-run.
--
-- The badges below are not "given once and kept". Whenever the facts can
-- have changed, the server recomputes what a learner should hold and syncs
-- user_badges to it: missing badges are added, badges whose condition no
-- longer holds are TAKEN AWAY.
--
-- Re-checked when:
--   * a learner completes a lesson (lesson_progress insert / delete);
--   * you add, remove, publish, unpublish or move a lesson (so adding
--     lessons to a finished module or course removes that badge until the
--     learner completes the new lesson; completing it restores the badge).
--
-- Managed badges:
--   first_spark / curious_mind / knowledge_seeker / dedicated_learner /
--   bookworm      1 / 5 / 20 / 50 / 100 completed lessons
--   module_master  at least one fully completed module
--   course_graduate  at least one fully completed course
--   analog_virtuoso / digital_architect  the Analog / Digital course complete
--   double_graduate  both of those
--   resistance_rookie, diode_specialist, transistor_tactician,
--   op_amp_architect, waveform_wizard, boolean_brain, logic_legend,
--   flip_flop_fanatic, memory_master  that module complete, matched on its
--   title (edit the patterns in volt_desired_badges to fit your titles).
-- "Complete" = every PUBLISHED lesson in it is completed; an assessment only
-- counts once passed (volt_assessment_gate).
-- Other badges (streaks, circuits, community...) are untouched.
-- =====================================================================

insert into public.badges (key, label, icon_key) values
  ('first_spark', 'First Spark', 'bolt'),
  ('curious_mind', 'Curious Mind', 'bulb'),
  ('knowledge_seeker', 'Knowledge Seeker', 'book'),
  ('dedicated_learner', 'Dedicated Learner', 'trophy'),
  ('bookworm', 'Bookworm', 'stack'),
  ('module_master', 'Module Master', 'grid'),
  ('course_graduate', 'Course Graduate', 'cap'),
  ('double_graduate', 'Double Graduate', 'caps'),
  ('resistance_rookie', 'Resistance Rookie', 'resistor'),
  ('diode_specialist', 'Diode Specialist', 'diode'),
  ('transistor_tactician', 'Transistor Tactician', 'transistor'),
  ('op_amp_architect', 'Op-Amp Architect', 'opamp'),
  ('waveform_wizard', 'Waveform Wizard', 'wave'),
  ('analog_virtuoso', 'Analog Virtuoso', 'omega'),
  ('boolean_brain', 'Boolean Brain', 'boolean'),
  ('logic_legend', 'Logic Legend', 'nand'),
  ('flip_flop_fanatic', 'Flip-Flop Fanatic', 'flipflop'),
  ('memory_master', 'Memory Master', 'memory'),
  ('digital_architect', 'Digital Architect', 'chip')
on conflict (key) do nothing;

-- Old versions of these helpers.
drop trigger if exists volt_award_badges on public.lesson_progress;
drop function if exists public.volt_award_trg();
drop function if exists public.volt_award_for(uuid, integer);
drop function if exists public.volt_give_badge(uuid, text);

-- True when the user completed every published lesson matching the filter
-- (and there is at least one).
create or replace function public.volt_all_done(
  p_user uuid, p_module uuid, p_course uuid
) returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select count(*) > 0 and bool_and(exists (
           select 1 from public.lesson_progress p
            where p.user_id = p_user and p.lesson_id = l.id))
    from public.lessons l
   where l.published
     and (p_module is null or l.module_id = p_module)
     and (p_course is null or l.course_id = p_course);
$$;

-- The managed badge keys this user should hold right now.
create or replace function public.volt_desired_badges(p_user uuid)
returns text[]
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  keys    text[] := '{}';
  n       integer;
  m       record;
  c       record;
  analog  boolean := false;
  digital boolean := false;
  mt      text;
begin
  select count(*) into n from public.lesson_progress where user_id = p_user;
  if n >= 1   then keys := array_append(keys, 'first_spark'::text); end if;
  if n >= 5   then keys := array_append(keys, 'curious_mind'::text); end if;
  if n >= 20  then keys := array_append(keys, 'knowledge_seeker'::text); end if;
  if n >= 50  then keys := array_append(keys, 'dedicated_learner'::text); end if;
  if n >= 100 then keys := array_append(keys, 'bookworm'::text); end if;

  for m in select id, title from public.modules loop
    if public.volt_all_done(p_user, m.id, null) then
      keys := array_append(keys, 'module_master'::text);
      mt := lower(coalesce(m.title, ''));
      if mt like '%passive%'     then keys := array_append(keys, 'resistance_rookie'::text); end if;
      if mt like '%diode%'       then keys := array_append(keys, 'diode_specialist'::text); end if;
      if mt like '%transistor%'  then keys := array_append(keys, 'transistor_tactician'::text); end if;
      if mt like '%operational%' or mt like '%op-amp%' or mt like '%op amp%'
                                  then keys := array_append(keys, 'op_amp_architect'::text); end if;
      if mt like '%oscillator%'  then keys := array_append(keys, 'waveform_wizard'::text); end if;
      if mt like '%boolean%'     then keys := array_append(keys, 'boolean_brain'::text); end if;
      if mt like '%logic gate%'  then keys := array_append(keys, 'logic_legend'::text); end if;
      if mt like '%sequential%'  then keys := array_append(keys, 'flip_flop_fanatic'::text); end if;
      if mt like '%memory%'      then keys := array_append(keys, 'memory_master'::text); end if;
    end if;
  end loop;

  for c in select id, title from public.courses loop
    if public.volt_all_done(p_user, null, c.id) then
      keys := array_append(keys, 'course_graduate'::text);
      if c.title ilike '%analog%'  then keys := array_append(keys, 'analog_virtuoso'::text);  analog  := true; end if;
      if c.title ilike '%digital%' then keys := array_append(keys, 'digital_architect'::text); digital := true; end if;
    end if;
  end loop;
  if analog and digital then keys := array_append(keys, 'double_graduate'::text); end if;

  return keys;
end;
$$;

-- Brings user_badges in line with volt_desired_badges: adds what is earned,
-- removes what is no longer earned (managed badges only).
create or replace function public.volt_sync_badges(p_user uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  want    text[] := public.volt_desired_badges(p_user);
  managed text[] := array[
    'first_spark','curious_mind','knowledge_seeker','dedicated_learner','bookworm',
    'module_master','course_graduate','double_graduate','analog_virtuoso',
    'digital_architect','resistance_rookie','diode_specialist',
    'transistor_tactician','op_amp_architect','waveform_wizard',
    'boolean_brain','logic_legend','flip_flop_fanatic','memory_master'];
begin
  delete from public.user_badges ub
   using public.badges b
   where ub.user_id = p_user
     and ub.badge_id = b.id
     and b.key = any (managed)
     and not (b.key = any (want));

  insert into public.user_badges (user_id, badge_id)
  select p_user, b.id
    from public.badges b
   where b.key = any (want)
  on conflict do nothing;
end;
$$;

revoke execute on function public.volt_all_done(uuid, uuid, uuid) from public, anon, authenticated;
revoke execute on function public.volt_desired_badges(uuid) from public, anon, authenticated;
revoke execute on function public.volt_sync_badges(uuid) from public, anon, authenticated;

-- A learner's progress changed.
create or replace function public.volt_progress_badges_trg()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.volt_sync_badges(coalesce(new.user_id, old.user_id));
  return null;
end;
$$;
revoke execute on function public.volt_progress_badges_trg() from public, anon, authenticated;

drop trigger if exists volt_badges_on_progress on public.lesson_progress;
create trigger volt_badges_on_progress
  after insert or delete on public.lesson_progress
  for each row execute function public.volt_progress_badges_trg();

-- A lesson was added, removed, (un)published or moved: re-check everyone who
-- has progress in the course(s) involved.
create or replace function public.volt_lesson_badges_trg()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  u uuid;
begin
  for u in
    select distinct p.user_id
      from public.lesson_progress p
      join public.lessons l on l.id = p.lesson_id
     where l.course_id is not null
       and l.course_id in (
             coalesce(new.course_id, old.course_id),
             coalesce(old.course_id, new.course_id))
  loop
    perform public.volt_sync_badges(u);
  end loop;
  return null;
end;
$$;
revoke execute on function public.volt_lesson_badges_trg() from public, anon, authenticated;

drop trigger if exists volt_badges_on_lesson on public.lessons;
create trigger volt_badges_on_lesson
  after insert or delete or update of published, module_id, course_id
  on public.lessons
  for each row execute function public.volt_lesson_badges_trg();

-- Other learners' earned badges are visible on their profile (leaderboard).
drop policy if exists "earned badges are readable by signed-in users"
  on public.user_badges;
create policy "earned badges are readable by signed-in users"
  on public.user_badges for select to authenticated
  using (true);

-- Sync everyone now (awards what is earned, removes what is not).
do $$
declare u uuid;
begin
  for u in select distinct user_id from public.lesson_progress loop
    perform public.volt_sync_badges(u);
  end loop;
end $$;
