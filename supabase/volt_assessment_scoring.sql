-- =====================================================================
-- Assessments are marked out of 100.
-- Run once in Supabase Dashboard -> SQL Editor. Safe to re-run.
--
-- Each circuit build is worth 15 marks; the questions share the rest. The
-- app works the marks out and sends them as p_correct with p_total = 100.
-- The pass mark is still read from the lesson on the server. An attempt
-- below it is recorded as failed, no lesson_progress row can be written for
-- the assessment (volt_assessment_gate), and since lessons unlock in order,
-- the next module stays locked until a passing attempt exists.
-- Old clients (p_total <> 100) keep the previous "questions right" maths.
-- =====================================================================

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
  total     integer;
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

  select count(*) into scored
    from jsonb_array_elements(coalesce(content -> 'steps', '[]'::jsonb)) s
   where s ->> 'type' in ('multiple_choice', 'fill_blank', 'multi_select',
                          'circuit_task');

  pass_mark := least(greatest(coalesce((content ->> 'passMark')::int, 70), 1), 100);

  if coalesce(p_total, 0) = 100 then
    -- Marks out of 100.
    correct := least(greatest(coalesce(p_correct, 0), 0), 100);
    total   := 100;
    pct     := correct;
  else
    correct := least(greatest(coalesce(p_correct, 0), 0), scored);
    total   := scored;
    pct     := case when scored = 0 then 100
                    else round(correct * 100.0 / scored)::int end;
  end if;
  ok := pct >= pass_mark;

  insert into public.volt_assessment_attempts
    (user_id, lesson_id, correct, total, percent, passed)
  values (uid, p_lesson_id, correct, total, pct, ok);

  return ok;
end;
$$;

revoke execute on function public.record_assessment_attempt(integer, integer, integer)
  from public, anon;
grant execute on function public.record_assessment_attempt(integer, integer, integer)
  to authenticated;
