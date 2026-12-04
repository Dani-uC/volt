-- =====================================================================
-- Module assessments (lessons with "assessment": true in their content).
-- Run once in Supabase Dashboard -> SQL Editor. Safe to re-run.
--
--  * volt_assessment_attempts: every finished attempt with its score.
--  * record_assessment_attempt(): the app calls this at the end of an
--    assessment; the server works out the pass mark and the number of
--    scored steps from the lesson itself.
--  * A lesson_progress row (= "completed", XP) for an assessment is only
--    accepted after a passed attempt, so complete_lesson can't be used to
--    skip it.
-- =====================================================================

create table if not exists public.volt_assessment_attempts (
  id         bigint generated always as identity primary key,
  user_id    uuid    not null default auth.uid()
                     references auth.users (id) on delete cascade,
  lesson_id  integer not null references public.lessons (id) on delete cascade,
  correct    integer not null,
  total      integer not null,
  percent    integer not null,
  passed     boolean not null,
  created_at timestamptz not null default now()
);

create index if not exists volt_assessment_attempts_user_lesson
  on public.volt_assessment_attempts (user_id, lesson_id);

alter table public.volt_assessment_attempts enable row level security;

drop policy if exists "own assessment attempts are readable"
  on public.volt_assessment_attempts;
create policy "own assessment attempts are readable"
  on public.volt_assessment_attempts for select to authenticated
  using (user_id = (select auth.uid()));

-- Writes only through the function below.
revoke insert, update, delete on public.volt_assessment_attempts
  from anon, authenticated;
grant select on public.volt_assessment_attempts to authenticated;

-- ---------------------------------------------------------------------
create or replace function public.record_assessment_attempt(
  p_lesson_id integer,
  p_correct   integer,
  p_total     integer
)
returns boolean
language plpgsql
security definer
set search_path to ''
as $$
declare
  uid       uuid := (select auth.uid());
  content   jsonb;
  scored    integer;
  pass_mark integer;
  correct   integer;
  pct       integer;
  ok        boolean;
begin
  if uid is null then
    raise exception 'not authenticated';
  end if;

  select l.content into content
    from public.lessons l
   where l.id = p_lesson_id and l.published;
  if not found then
    raise exception 'unknown lesson';
  end if;
  if coalesce((content ->> 'assessment')::boolean, false) is not true then
    raise exception 'this lesson is not an assessment';
  end if;

  -- Scored steps, counted from the lesson (not trusted from the app).
  select count(*) into scored
    from jsonb_array_elements(coalesce(content -> 'steps', '[]'::jsonb)) s
   where s ->> 'type' in ('multiple_choice', 'fill_blank', 'multi_select',
                          'circuit_task');

  pass_mark := least(greatest(coalesce((content ->> 'passMark')::int, 70), 1), 100);
  correct   := least(greatest(coalesce(p_correct, 0), 0), scored);
  pct       := case when scored = 0 then 100
                    else round(correct * 100.0 / scored)::int end;
  ok        := pct >= pass_mark;

  insert into public.volt_assessment_attempts
    (user_id, lesson_id, correct, total, percent, passed)
  values (uid, p_lesson_id, correct, scored, pct, ok);

  return ok;
end;
$$;

revoke execute on function public.record_assessment_attempt(integer, integer, integer)
  from public, anon;
grant execute on function public.record_assessment_attempt(integer, integer, integer)
  to authenticated;

-- ---------------------------------------------------------------------
-- Completing an assessment needs a passed attempt.
create or replace function public.volt_assessment_gate()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
begin
  if exists (
    select 1 from public.lessons l
     where l.id = new.lesson_id
       and coalesce((l.content ->> 'assessment')::boolean, false)
  ) and not exists (
    select 1 from public.volt_assessment_attempts a
     where a.user_id = new.user_id
       and a.lesson_id = new.lesson_id
       and a.passed
  ) then
    raise exception 'assessment not passed yet';
  end if;
  return new;
end;
$$;

revoke execute on function public.volt_assessment_gate() from public, anon, authenticated;

drop trigger if exists volt_assessment_gate_trg on public.lesson_progress;
create trigger volt_assessment_gate_trg
  before insert on public.lesson_progress
  for each row execute function public.volt_assessment_gate();
