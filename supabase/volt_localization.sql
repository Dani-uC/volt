-- =====================================================================
-- Volt: localized course / module / lesson content
--
-- Canonical rows (courses, modules, lessons) stay the single source of truth
-- and hold the ENGLISH content plus everything non-textual (VoltSim circuits,
-- correct answers, scoring, ordering, XP, progress). Translations live in
-- separate rows keyed by (parent id, locale), so:
--   * adding a language needs NO schema change (locale is validated by format,
--     the app's language list decides which ones are offered);
--   * progress, XP, badges and assessments keep pointing at the canonical row;
--   * a missing / unpublished translation silently falls back to English.
--
-- lesson_translations.content is an OVERLAY of translatable text only (see
-- lib/lessons/lesson_localizer.dart for the exact shape). Circuits, answer
-- indices and other engine data are never copied, so a translation cannot
-- change simulation or grading behaviour.
-- Safe to re-run.
-- =====================================================================

create table if not exists public.course_translations (
  course_id   uuid not null references public.courses (id) on delete cascade,
  locale      text not null check (locale ~ '^[a-z]{2,3}(-[A-Za-z0-9]{2,8})?$'),
  title       text not null,
  description text not null default '',
  status      text not null default 'draft' check (status in ('draft', 'published')),
  updated_at  timestamptz not null default now(),
  primary key (course_id, locale)
);

create table if not exists public.module_translations (
  module_id  uuid not null references public.modules (id) on delete cascade,
  locale     text not null check (locale ~ '^[a-z]{2,3}(-[A-Za-z0-9]{2,8})?$'),
  title      text not null,
  status     text not null default 'draft' check (status in ('draft', 'published')),
  updated_at timestamptz not null default now(),
  primary key (module_id, locale)
);

create table if not exists public.lesson_translations (
  lesson_id         integer not null references public.lessons (id) on delete cascade,
  locale            text not null check (locale ~ '^[a-z]{2,3}(-[A-Za-z0-9]{2,8})?$'),
  title             text not null,
  content           jsonb not null default '{}'::jsonb,  -- text overlay, see header
  status            text not null default 'draft' check (status in ('draft', 'published')),
  -- lessons.updated_at at the time this translation was written: when the
  -- English lesson changes afterwards, translated_from < lessons.updated_at
  -- marks the translation as possibly out of date.
  translated_from   timestamptz,
  translated_by     uuid references auth.users (id) on delete set null,
  updated_at        timestamptz not null default now(),
  primary key (lesson_id, locale)
);

create index if not exists lesson_translations_locale_idx
  on public.lesson_translations (locale, status);

-- ---- structure guard ---------------------------------------------------
-- A translation must keep the exact lesson structure: same number of steps,
-- and per step the same number of options / tokens / lines / items / adjust
-- sliders / readouts. Option ORDER matters because answers are stored as
-- indices in the canonical lesson.
create or replace function public.lesson_translation_matches(
  p_canonical jsonb, p_overlay jsonb)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  c_steps jsonb := coalesce(p_canonical -> 'steps', '[]'::jsonb);
  o_steps jsonb := coalesce(p_overlay   -> 'steps', '[]'::jsonb);
  i int; c jsonb; o jsonb; k text;
begin
  if jsonb_typeof(o_steps) <> 'array' then return false; end if;
  -- an overlay may be partial (fewer or no steps) but never longer
  if jsonb_array_length(o_steps) > jsonb_array_length(c_steps) then return false; end if;
  for i in 0 .. jsonb_array_length(o_steps) - 1 loop
    c := c_steps -> i;
    o := o_steps -> i;
    if o is null or jsonb_typeof(o) <> 'object' then continue; end if;
    foreach k in array array['body','options','tokens','lines','items'] loop
      if o ? k then
        if jsonb_typeof(o -> k) <> 'array' then return false; end if;
        if jsonb_array_length(o -> k) <>
           (case when jsonb_typeof(c -> k) = 'array' then jsonb_array_length(c -> k) else 0 end) then
          return false;
        end if;
      end if;
    end loop;
    if o #> '{window,adjust}' is not null then
      if jsonb_typeof(o #> '{window,adjust}') <> 'array' then return false; end if;
      if jsonb_array_length(o #> '{window,adjust}') <>
         (case when jsonb_typeof(c #> '{window,adjust}') = 'array'
               then jsonb_array_length(c #> '{window,adjust}') else 0 end) then
        return false;
      end if;
    end if;
    if o #> '{window,readouts}' is not null then
      if jsonb_typeof(o #> '{window,readouts}') <> 'array' then return false; end if;
      if jsonb_array_length(o #> '{window,readouts}') <>
         (case when jsonb_typeof(c #> '{window,readouts}') = 'array'
               then jsonb_array_length(c #> '{window,readouts}') else 0 end) then
        return false;
      end if;
    end if;
  end loop;
  return true;
end;
$$;

create or replace function public.lesson_translations_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare canon jsonb; canon_updated timestamptz;
begin
  select l.content, l.updated_at into canon, canon_updated
    from public.lessons l where l.id = new.lesson_id;
  if not public.lesson_translation_matches(coalesce(canon, '{}'::jsonb), new.content) then
    raise exception 'Translation does not match the lesson structure (step / option / token counts must equal the English lesson).'
      using errcode = '23514';
  end if;
  new.updated_at := now();
  new.translated_from := coalesce(canon_updated, now());
  if new.translated_by is null then new.translated_by := (select auth.uid()); end if;
  return new;
end;
$$;

drop trigger if exists lesson_translations_guard_trg on public.lesson_translations;
create trigger lesson_translations_guard_trg
  before insert or update on public.lesson_translations
  for each row execute function public.lesson_translations_guard();

-- ---- row level security --------------------------------------------------
alter table public.course_translations enable row level security;
alter table public.module_translations enable row level security;
alter table public.lesson_translations enable row level security;

-- Who may write a translation: admins/owner, or the author who owns the
-- course / lesson (same rule as editing the canonical row).
create or replace function public.can_edit_course(p_course uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_admin()
      or exists (select 1 from public.courses c
                  where c.id = p_course and c.owner_id = (select auth.uid()));
$$;
create or replace function public.can_edit_lesson(p_lesson integer)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_admin()
      or exists (select 1 from public.lessons l
                  where l.id = p_lesson and l.owner_id = (select auth.uid()));
$$;
revoke execute on function public.can_edit_course(uuid) from public, anon;
revoke execute on function public.can_edit_lesson(integer) from public, anon;
grant  execute on function public.can_edit_course(uuid) to authenticated;
grant  execute on function public.can_edit_lesson(integer) to authenticated;

-- READ: learners see published translations of content they can already see
-- (the EXISTS re-applies the parent table's own read policy); authors/admins
-- also see their drafts.
drop policy if exists "course_translations read" on public.course_translations;
create policy "course_translations read" on public.course_translations
  for select to authenticated
  using ((status = 'published' or public.can_edit_course(course_id))
         and exists (select 1 from public.courses c where c.id = course_id));

drop policy if exists "module_translations read" on public.module_translations;
create policy "module_translations read" on public.module_translations
  for select to authenticated
  using ((status = 'published'
          or exists (select 1 from public.modules m
                      where m.id = module_id and public.can_edit_course(m.course_id)))
         and exists (select 1 from public.modules m where m.id = module_id));

drop policy if exists "lesson_translations read" on public.lesson_translations;
create policy "lesson_translations read" on public.lesson_translations
  for select to authenticated
  using ((status = 'published' or public.can_edit_lesson(lesson_id))
         and exists (select 1 from public.lessons l where l.id = lesson_id));

-- WRITE
drop policy if exists "course_translations write" on public.course_translations;
create policy "course_translations write" on public.course_translations
  for all to authenticated
  using (public.can_edit_course(course_id))
  with check (public.can_edit_course(course_id));

drop policy if exists "module_translations write" on public.module_translations;
create policy "module_translations write" on public.module_translations
  for all to authenticated
  using (exists (select 1 from public.modules m
                  where m.id = module_id and public.can_edit_course(m.course_id)))
  with check (exists (select 1 from public.modules m
                       where m.id = module_id and public.can_edit_course(m.course_id)));

drop policy if exists "lesson_translations write" on public.lesson_translations;
create policy "lesson_translations write" on public.lesson_translations
  for all to authenticated
  using (public.can_edit_lesson(lesson_id))
  with check (public.can_edit_lesson(lesson_id));

grant select, insert, update, delete on public.course_translations,
  public.module_translations, public.lesson_translations to authenticated;

-- ---- progress helper -----------------------------------------------------
-- Which languages have a published translation for a lesson (admin screens).
create or replace function public.lesson_languages(p_lesson integer)
returns table (locale text, stale boolean)
language sql stable security invoker set search_path = '' as $$
  select t.locale,
         (t.translated_from is distinct from l.updated_at) as stale
    from public.lesson_translations t
    join public.lessons l on l.id = t.lesson_id
   where t.lesson_id = p_lesson and t.status = 'published';
$$;
grant execute on function public.lesson_languages(integer) to authenticated;
