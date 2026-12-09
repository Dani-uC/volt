-- =====================================================================
-- Module assessments always come last in their module.
-- Run once in Supabase Dashboard -> SQL Editor. Safe to re-run.
--
-- complete_lesson unlocks lessons by `position` inside a course. The Learn
-- screen now shows each module's assessment at the end, so the positions
-- must agree or the lessons after it could never unlock. This renumbers a
-- course so that, inside every module, assessments sit after the other
-- lessons (modules keep the order of their first lesson), and keeps doing
-- so whenever a lesson is added or edited.
-- =====================================================================

create or replace function public.volt_assessments_last(p_course uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_course is null then return; end if;
  set constraints all deferred;
  with mod_start as (
    select module_id, min(position) as start_pos
      from public.lessons
     where course_id = p_course
     group by module_id
  ),
  ranked as (
    select l.id,
           row_number() over (
             order by ms.start_pos,
                      l.module_id,
                      coalesce((l.content->>'assessment')::boolean, false),
                      l.position,
                      l.id
           ) as new_pos
      from public.lessons l
      join mod_start ms on ms.module_id is not distinct from l.module_id
     where l.course_id = p_course
  )
  update public.lessons l
     set position = r.new_pos
    from ranked r
   where l.id = r.id and l.position is distinct from r.new_pos;
end;
$$;

create or replace function public.volt_assessments_last_trg()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- The renumbering update below fires this trigger again; skip that.
  if pg_trigger_depth() > 1 then return null; end if;
  perform public.volt_assessments_last(new.course_id);
  return null;
end;
$$;

drop trigger if exists volt_assessments_last on public.lessons;
create trigger volt_assessments_last
  after insert or update of content, module_id, position, course_id
  on public.lessons
  for each row execute function public.volt_assessments_last_trg();

-- One-off pass over every existing course.
do $$
declare c uuid;
begin
  for c in select distinct course_id from public.lessons where course_id is not null loop
    perform public.volt_assessments_last(c);
  end loop;
end $$;
