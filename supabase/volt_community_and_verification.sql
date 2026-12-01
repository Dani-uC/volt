-- =====================================================================
-- Volt: Community + Instructor Verification + Admin approval
--
-- Run ONCE in Supabase Dashboard -> SQL Editor -> New query,
-- AFTER schema.sql and lessons_admin.sql. Safe to re-run.
--
-- Contents
--   0. Owner / role helper functions
--   1. profiles: role, is_verified_pro, professional_title, avatar_url
--   2. Minimal courses layer (courses, modules, enrollments, lessons.course_id)
--   3. Instructor applications + approval trigger + review RPC
--   4. Community tables (spaces, posts, comments, upvotes, reports, blocks)
--   5. Triggers (counters, solved flag, activity, auto-space)
--   6. Views (volt_feed_view, volt_comments_view)
--   7. RPCs (accept answer, block author, admin reports)
--   8. Row-Level Security
--   9. Storage buckets + policies
--  10. One-off data fixes (owner = admin)
--
-- OWNER EMAIL: volt.circuits@gmail.com   (search for it to change it; it
-- appears in is_owner() below and in lib/community/community_constants.dart)
-- =====================================================================


-- =====================================================================
-- 0. HELPERS
-- =====================================================================

-- True only for the app owner. Uses the email claim of the caller's JWT
-- (auth.jwt() ->> 'email') AND requires that email to be confirmed, so
-- nobody can claim the owner address by signing up with it unconfirmed.
-- (Also keep "Confirm email" enabled in Authentication -> Providers -> Email.)
create or replace function public.is_owner()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    lower((select auth.jwt() ->> 'email')) = 'volt.circuits@gmail.com'
    and exists (
      select 1 from auth.users u
      where u.id = (select auth.uid())
        and u.email_confirmed_at is not null
    ),
    false
  );
$$;

revoke execute on function public.is_owner() from public, anon;
grant  execute on function public.is_owner() to authenticated;


-- =====================================================================
-- 1. PROFILES
-- =====================================================================
alter table public.profiles
  add column if not exists role               text    not null default 'student',
  add column if not exists is_verified_pro    boolean not null default false,
  add column if not exists professional_title text,
  add column if not exists avatar_url         text;

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'profiles_role_check'
  ) then
    alter table public.profiles
      add constraint profiles_role_check
      check (role in ('student', 'instructor', 'admin'));
  end if;
end $$;

-- Existing is_admin accounts are admins in the new role column too.
update public.profiles set role = 'admin' where is_admin and role = 'student';

-- NOTE: clients only have UPDATE on (username, display_name) (see schema.sql),
-- so role / is_verified_pro / professional_title can only be changed by the
-- approval trigger below. Nothing to grant here.

-- Verified instructor = role 'instructor' AND verified flag.
create or replace function public.is_instructor()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select p.role = 'instructor' and p.is_verified_pro
       from public.profiles p where p.id = (select auth.uid())),
    false
  );
$$;

revoke execute on function public.is_instructor() from public, anon;
grant  execute on function public.is_instructor() to authenticated;


-- =====================================================================
-- 2. MINIMAL COURSES LAYER  (courses -> modules -> lessons, enrollments)
-- =====================================================================
create table if not exists public.courses (
  id          uuid primary key default gen_random_uuid(),
  title       text not null,
  description text not null default '',
  owner_id    uuid references auth.users (id) on delete set null,
  published   boolean not null default true,
  is_default  boolean not null default false,  -- every new user is enrolled
  created_at  timestamptz not null default now()
);
alter table public.courses alter column owner_id set default auth.uid();

create table if not exists public.modules (
  id         uuid primary key default gen_random_uuid(),
  course_id  uuid not null references public.courses (id) on delete cascade,
  title      text not null,
  position   integer not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists modules_course_idx on public.modules (course_id, position);

create table if not exists public.enrollments (
  user_id    uuid not null references auth.users (id) on delete cascade,
  course_id  uuid not null references public.courses (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, course_id)
);
create index if not exists enrollments_course_idx on public.enrollments (course_id);

alter table public.lessons
  add column if not exists course_id uuid references public.courses (id) on delete set null,
  add column if not exists module_id uuid references public.modules (id) on delete set null,
  add column if not exists owner_id  uuid references auth.users (id) on delete set null;
alter table public.lessons alter column owner_id set default auth.uid();
create index if not exists lessons_course_idx on public.lessons (course_id);

-- Seed the course that holds today's flat learning path.
insert into public.courses (title, description, owner_id, published, is_default)
select 'Volt Fundamentals',
       'Voltage, current, circuits and logic: the core Volt learning path.',
       null, true, true
where not exists (select 1 from public.courses where is_default);

update public.lessons
   set course_id = (select id from public.courses where is_default limit 1)
 where course_id is null;

-- Enroll everyone who already exists in the default course(s).
insert into public.enrollments (user_id, course_id)
select p.id, c.id
from public.profiles p cross join public.courses c
where c.is_default
on conflict do nothing;

-- Lessons saved from your existing admin screens (no course given) land in
-- the default course automatically, so nothing in the app has to change.
create or replace function public.lessons_default_course()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.course_id is null then
    select c.id into new.course_id
    from public.courses c where c.is_default limit 1;
  end if;
  return new;
end;
$$;

drop trigger if exists lessons_default_course_trg on public.lessons;
create trigger lessons_default_course_trg
  before insert on public.lessons
  for each row execute function public.lessons_default_course();

-- New users are enrolled in every default course.
create or replace function public.profiles_enroll_defaults()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.enrollments (user_id, course_id)
  select new.id, c.id from public.courses c where c.is_default
  on conflict do nothing;
  return new;
end;
$$;

drop trigger if exists profiles_enroll_defaults_trg on public.profiles;
create trigger profiles_enroll_defaults_trg
  after insert on public.profiles
  for each row execute function public.profiles_enroll_defaults();

-- Can the caller manage (create lessons/modules in) this course?
create or replace function public.can_manage_course(p_course uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.is_admin()
      or (
        public.is_instructor()
        and exists (
          select 1 from public.courses c
          where c.id = p_course and c.owner_id = (select auth.uid())
        )
      );
$$;

revoke execute on function public.can_manage_course(uuid) from public, anon;
grant  execute on function public.can_manage_course(uuid) to authenticated;


-- =====================================================================
-- 3. INSTRUCTOR APPLICATIONS
-- =====================================================================
create table if not exists public.instructor_applications (
  id                        uuid primary key default gen_random_uuid(),
  user_id                   uuid not null unique references auth.users (id) on delete cascade,
  full_legal_name           text not null check (char_length(full_legal_name) between 2 and 120),
  professional_title        text not null check (char_length(professional_title) between 2 and 120),
  linkedin_or_portfolio_url text not null check (char_length(linkedin_or_portfolio_url) between 4 and 300),
  credential_doc_path       text not null,           -- path inside bucket instructor-docs
  status                    text not null default 'pending'
                              check (status in ('pending', 'approved', 'rejected')),
  reviewer_notes            text,
  reviewed_at               timestamptz,
  created_at                timestamptz not null default now()
);
create index if not exists instructor_applications_status_idx
  on public.instructor_applications (status, created_at);

-- On resubmission after a rejection, clear the old review.
create or replace function public.instructor_applications_before_update()
returns trigger
language plpgsql
as $$
begin
  if old.status = 'rejected' and new.status = 'pending' then
    new.reviewer_notes := null;
    new.reviewed_at := null;
    new.created_at := now();
  end if;
  return new;
end;
$$;

drop trigger if exists instructor_applications_before_update_trg on public.instructor_applications;
create trigger instructor_applications_before_update_trg
  before update on public.instructor_applications
  for each row execute function public.instructor_applications_before_update();

-- APPROVAL TRIGGER: approved -> profile becomes a verified instructor.
-- (Moving away from 'approved' later revokes it again; admins keep 'admin'.)
create or replace function public.instructor_application_status_changed()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status = 'approved' and old.status is distinct from 'approved' then
    update public.profiles
       set role = case when role = 'admin' then role else 'instructor' end,
           is_verified_pro = true,
           professional_title = new.professional_title
     where id = new.user_id;
  elsif old.status = 'approved' and new.status is distinct from 'approved' then
    update public.profiles
       set role = case when role = 'admin' then role else 'student' end,
           is_verified_pro = false,
           professional_title = null
     where id = new.user_id;
  end if;
  return new;
end;
$$;

drop trigger if exists instructor_application_status_changed_trg on public.instructor_applications;
create trigger instructor_application_status_changed_trg
  after update of status on public.instructor_applications
  for each row execute function public.instructor_application_status_changed();

-- Owner decision. The only way a status becomes approved/rejected.
create or replace function public.review_instructor_application(
  p_id     uuid,
  p_status text,
  p_notes  text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.is_owner() then
    raise exception 'forbidden';
  end if;
  if p_status not in ('approved', 'rejected') then
    raise exception 'status must be approved or rejected';
  end if;
  update public.instructor_applications
     set status = p_status,
         reviewer_notes = nullif(btrim(coalesce(p_notes, '')), ''),
         reviewed_at = now()
   where id = p_id;
  if not found then
    raise exception 'application not found';
  end if;
end;
$$;

revoke execute on function public.review_instructor_application(uuid, text, text) from public, anon;
grant  execute on function public.review_instructor_application(uuid, text, text) to authenticated;


-- =====================================================================
-- 4. COMMUNITY TABLES
-- =====================================================================
create table if not exists public.volt_spaces (
  id          uuid primary key default gen_random_uuid(),
  course_id   uuid not null unique references public.courses (id) on delete cascade,
  name        text not null,
  slug        text not null unique,
  description text not null default '',
  created_at  timestamptz not null default now()
);

create table if not exists public.volt_posts (
  id               uuid primary key default gen_random_uuid(),
  space_id         uuid not null references public.volt_spaces (id) on delete cascade,
  lesson_id        integer references public.lessons (id) on delete set null,
  author_id        uuid not null default auth.uid() references auth.users (id) on delete cascade,
  post_type        text not null check (post_type in ('question', 'discussion', 'note', 'milestone')),
  title            text not null check (char_length(btrim(title)) between 3 and 140),
  body             text not null default '' check (char_length(body) <= 5000),
  media_urls       text[] not null default '{}' check (cardinality(media_urls) <= 4),
  is_anonymous     boolean not null default false,
  is_solved        boolean not null default false,
  upvotes_count    integer not null default 0,
  comments_count   integer not null default 0,
  last_activity_at timestamptz not null default now(),
  created_at       timestamptz not null default now()
);
create index if not exists volt_posts_space_activity_idx on public.volt_posts (space_id, last_activity_at desc);
create index if not exists volt_posts_unanswered_idx     on public.volt_posts (created_at desc) where post_type = 'question' and not is_solved;
create index if not exists volt_posts_lesson_idx         on public.volt_posts (lesson_id);
create index if not exists volt_posts_author_idx         on public.volt_posts (author_id);

create table if not exists public.volt_comments (
  id                 uuid primary key default gen_random_uuid(),
  post_id            uuid not null references public.volt_posts (id) on delete cascade,
  parent_id          uuid references public.volt_comments (id) on delete cascade,
  author_id          uuid not null default auth.uid() references auth.users (id) on delete cascade,
  body               text not null check (char_length(btrim(body)) between 1 and 3000),
  is_accepted_answer boolean not null default false,
  created_at         timestamptz not null default now()
);
create index if not exists volt_comments_post_idx   on public.volt_comments (post_id, created_at);
create index if not exists volt_comments_author_idx on public.volt_comments (author_id);

create table if not exists public.volt_upvotes (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  post_id uuid not null references public.volt_posts (id) on delete cascade,
  primary key (user_id, post_id)
);
create index if not exists volt_upvotes_post_idx on public.volt_upvotes (post_id);

-- App Store / Play Store safety: report + block.
create table if not exists public.volt_reports (
  id          uuid primary key default gen_random_uuid(),
  reporter_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  target_type text not null check (target_type in ('post', 'comment', 'user')),
  target_id   uuid not null,
  reason      text not null check (char_length(btrim(reason)) between 1 and 500),
  created_at  timestamptz not null default now(),
  unique (reporter_id, target_type, target_id)
);
create index if not exists volt_reports_created_idx on public.volt_reports (created_at desc);

create table if not exists public.volt_blocked_users (
  blocker_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  blocked_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);


-- =====================================================================
-- 5. TRIGGERS
-- =====================================================================

-- Auto-create a space for every course, and backfill existing courses.
create or replace function public.create_space_for_course()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.volt_spaces (course_id, name, slug, description)
  values (
    new.id,
    new.title,
    trim(both '-' from lower(regexp_replace(new.title, '[^a-zA-Z0-9]+', '-', 'g')))
      || '-' || substr(new.id::text, 1, 6),
    new.description
  )
  on conflict (course_id) do nothing;
  return new;
end;
$$;

drop trigger if exists create_space_for_course_trg on public.courses;
create trigger create_space_for_course_trg
  after insert on public.courses
  for each row execute function public.create_space_for_course();

insert into public.volt_spaces (course_id, name, slug, description)
select c.id,
       c.title,
       trim(both '-' from lower(regexp_replace(c.title, '[^a-zA-Z0-9]+', '-', 'g')))
         || '-' || substr(c.id::text, 1, 6),
       c.description
from public.courses c
where not exists (select 1 from public.volt_spaces s where s.course_id = c.id);

-- A post may only be tagged with a lesson that belongs to its course.
create or replace function public.volt_posts_validate()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.lesson_id is not null and not exists (
    select 1
    from public.lessons l
    join public.volt_spaces s on s.id = new.space_id
    where l.id = new.lesson_id and l.course_id = s.course_id
  ) then
    raise exception 'lesson does not belong to this course space';
  end if;
  return new;
end;
$$;

drop trigger if exists volt_posts_validate_trg on public.volt_posts;
create trigger volt_posts_validate_trg
  before insert on public.volt_posts
  for each row execute function public.volt_posts_validate();

-- upvotes_count
create or replace function public.volt_upvotes_count()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    update public.volt_posts set upvotes_count = upvotes_count + 1 where id = new.post_id;
  else
    update public.volt_posts set upvotes_count = greatest(upvotes_count - 1, 0) where id = old.post_id;
  end if;
  return null;
end;
$$;

drop trigger if exists volt_upvotes_count_trg on public.volt_upvotes;
create trigger volt_upvotes_count_trg
  after insert or delete on public.volt_upvotes
  for each row execute function public.volt_upvotes_count();

-- comments_count + last_activity_at
create or replace function public.volt_comments_count()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    update public.volt_posts
       set comments_count = comments_count + 1,
           last_activity_at = now()
     where id = new.post_id;
  else
    update public.volt_posts
       set comments_count = greatest(comments_count - 1, 0)
     where id = old.post_id;
  end if;
  return null;
end;
$$;

drop trigger if exists volt_comments_count_trg on public.volt_comments;
create trigger volt_comments_count_trg
  after insert or delete on public.volt_comments
  for each row execute function public.volt_comments_count();

-- is_solved follows accepted answers (set when one is accepted, cleared when
-- the accepted comment is removed or un-accepted).
create or replace function public.volt_sync_solved()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_post uuid := coalesce(new.post_id, old.post_id);
begin
  update public.volt_posts
     set is_solved = exists (
       select 1 from public.volt_comments c
       where c.post_id = v_post and c.is_accepted_answer
     )
   where id = v_post;
  return null;
end;
$$;

drop trigger if exists volt_sync_solved_trg on public.volt_comments;
create trigger volt_sync_solved_trg
  after insert or delete or update of is_accepted_answer on public.volt_comments
  for each row execute function public.volt_sync_solved();


-- =====================================================================
-- 6. VIEWS
--
-- The base tables volt_posts / volt_comments are NOT readable by clients
-- (see RLS below, except for your own rows). Everyone reads through these
-- views, which run with the view owner's rights on purpose, so that
-- author_id / name / avatar of anonymous posts never leave the database.
-- =====================================================================
drop view if exists public.volt_feed_view;
create view public.volt_feed_view as
select
  p.id,
  p.space_id,
  s.course_id,
  c.title                       as course_title,
  p.lesson_id,
  l.title                       as lesson_title,
  p.post_type,
  p.title,
  p.body,
  p.media_urls,
  p.is_anonymous,
  p.is_solved,
  p.upvotes_count,
  p.comments_count,
  p.last_activity_at,
  p.created_at,
  -- identity (masked for anonymous posts)
  case when p.is_anonymous then null else p.author_id end as author_id,
  (p.author_id = (select auth.uid()))                     as is_mine,
  case when p.is_anonymous then 'Anonymous Student'
       else coalesce(nullif(pr.display_name, ''), nullif(pr.username, ''), 'Learner')
  end                                                     as author_name,
  case when p.is_anonymous then null else pr.avatar_url end as avatar_url,
  case when p.is_anonymous then false
       else coalesce(pr.is_verified_pro, false)
  end                                                     as author_is_verified_pro,
  case when p.is_anonymous then null else pr.professional_title end as author_professional_title,
  -- per-viewer flags
  exists (
    select 1 from public.volt_upvotes u
    where u.post_id = p.id and u.user_id = (select auth.uid())
  )                                                       as has_upvoted,
  exists (
    select 1 from public.enrollments e
    where e.course_id = s.course_id and e.user_id = (select auth.uid())
  )                                                       as is_enrolled,
  -- "Top Helpful": gravity decay
  ((p.upvotes_count + p.comments_count * 2)::float8
     / power(extract(epoch from (now() - p.created_at)) / 3600.0 + 2, 1.5)::float8
  )                                                       as hot_score
from public.volt_posts p
join public.volt_spaces s on s.id = p.space_id
join public.courses c     on c.id = s.course_id
left join public.lessons l   on l.id = p.lesson_id
left join public.profiles pr on pr.id = p.author_id
where (c.published or public.is_admin())
  and not exists (
    select 1 from public.volt_blocked_users b
    where b.blocker_id = (select auth.uid())
      and b.blocked_id = p.author_id
  );

drop view if exists public.volt_comments_view;
create view public.volt_comments_view as
select
  cm.id,
  cm.post_id,
  cm.parent_id,
  cm.body,
  cm.is_accepted_answer,
  cm.created_at,
  -- the author of an anonymous post stays anonymous when replying in it
  (p.is_anonymous and cm.author_id = p.author_id)         as is_anonymous_author,
  (cm.author_id = p.author_id)                            as is_post_author,
  case when p.is_anonymous and cm.author_id = p.author_id
       then null else cm.author_id end                    as author_id,
  (cm.author_id = (select auth.uid()))                    as is_mine,
  case when p.is_anonymous and cm.author_id = p.author_id then 'Anonymous Student'
       else coalesce(nullif(pr.display_name, ''), nullif(pr.username, ''), 'Learner')
  end                                                     as author_name,
  case when p.is_anonymous and cm.author_id = p.author_id then null
       else pr.avatar_url end                             as avatar_url,
  case when p.is_anonymous and cm.author_id = p.author_id then false
       else coalesce(pr.is_verified_pro, false) end       as author_is_verified_pro,
  case when p.is_anonymous and cm.author_id = p.author_id then null
       else pr.professional_title end                     as author_professional_title
from public.volt_comments cm
join public.volt_posts p     on p.id = cm.post_id
left join public.profiles pr on pr.id = cm.author_id
where not exists (
  select 1 from public.volt_blocked_users b
  where b.blocker_id = (select auth.uid())
    and b.blocked_id = cm.author_id
);

revoke all on public.volt_feed_view     from anon, public;
revoke all on public.volt_comments_view from anon, public;
grant select on public.volt_feed_view     to authenticated;
grant select on public.volt_comments_view to authenticated;


-- =====================================================================
-- 7. RPCs
-- =====================================================================

-- Accept / un-accept an answer. Verified instructors (or admins) only.
create or replace function public.volt_set_accepted_answer(
  p_comment_id uuid,
  p_accepted   boolean default true
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_post uuid;
begin
  if not (public.is_instructor() or public.is_admin() or public.is_owner()) then
    raise exception 'only verified instructors can accept answers';
  end if;

  select post_id into v_post from public.volt_comments where id = p_comment_id;
  if v_post is null then
    raise exception 'comment not found';
  end if;

  if p_accepted then
    -- one verified answer per post
    update public.volt_comments
       set is_accepted_answer = false
     where post_id = v_post and is_accepted_answer and id <> p_comment_id;
  end if;

  update public.volt_comments
     set is_accepted_answer = p_accepted
   where id = p_comment_id;
end;
$$;

revoke execute on function public.volt_set_accepted_answer(uuid, boolean) from public, anon;
grant  execute on function public.volt_set_accepted_answer(uuid, boolean) to authenticated;

-- Block the author of a post without revealing who it is (anonymous posts).
create or replace function public.volt_block_post_author(p_post_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_author uuid;
begin
  select author_id into v_author from public.volt_posts where id = p_post_id;
  if v_author is null then
    raise exception 'post not found';
  end if;
  if v_author = (select auth.uid()) then
    raise exception 'you cannot block yourself';
  end if;
  insert into public.volt_blocked_users (blocker_id, blocked_id)
  values ((select auth.uid()), v_author)
  on conflict do nothing;
end;
$$;

revoke execute on function public.volt_block_post_author(uuid) from public, anon;
grant  execute on function public.volt_block_post_author(uuid) to authenticated;

-- Same for comments.
create or replace function public.volt_block_comment_author(p_comment_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_author uuid;
begin
  select author_id into v_author from public.volt_comments where id = p_comment_id;
  if v_author is null then
    raise exception 'comment not found';
  end if;
  if v_author = (select auth.uid()) then
    raise exception 'you cannot block yourself';
  end if;
  insert into public.volt_blocked_users (blocker_id, blocked_id)
  values ((select auth.uid()), v_author)
  on conflict do nothing;
end;
$$;

revoke execute on function public.volt_block_comment_author(uuid) from public, anon;
grant  execute on function public.volt_block_comment_author(uuid) to authenticated;

-- Owner-only: reports joined with the reported content (shows real authors).
create or replace function public.volt_admin_reports()
returns table (
  report_id           uuid,
  target_type         text,
  target_id           uuid,
  reason              text,
  created_at          timestamptz,
  reporter_name       text,
  content_title       text,
  content_body        text,
  content_author_id   uuid,
  content_author_name text,
  content_exists      boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.is_owner() then
    raise exception 'forbidden';
  end if;

  return query
  select
    r.id,
    r.target_type,
    r.target_id,
    r.reason,
    r.created_at,
    coalesce(nullif(rp.display_name, ''), nullif(rp.username, ''), 'unknown'),
    p.title,
    coalesce(p.body, cm.body),
    ap.id,
    coalesce(nullif(ap.display_name, ''), nullif(ap.username, ''), 'unknown'),
    (p.id is not null or cm.id is not null or
       (r.target_type = 'user' and ap.id is not null))
  from public.volt_reports r
  left join public.profiles rp    on rp.id = r.reporter_id
  left join public.volt_posts p   on r.target_type = 'post'    and p.id = r.target_id
  left join public.volt_comments cm on r.target_type = 'comment' and cm.id = r.target_id
  left join public.profiles ap
    on ap.id = case r.target_type
                 when 'post'    then p.author_id
                 when 'comment' then cm.author_id
                 else r.target_id
               end
  order by r.created_at desc;
end;
$$;

revoke execute on function public.volt_admin_reports() from public, anon;
grant  execute on function public.volt_admin_reports() to authenticated;

-- Owner-only: delete the reported post/comment and close all its reports.
create or replace function public.volt_admin_delete_target(p_report_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.volt_reports;
begin
  if not public.is_owner() then
    raise exception 'forbidden';
  end if;

  select * into r from public.volt_reports where id = p_report_id;
  if not found then
    raise exception 'report not found';
  end if;

  if r.target_type = 'post' then
    delete from public.volt_posts where id = r.target_id;
  elsif r.target_type = 'comment' then
    delete from public.volt_comments where id = r.target_id;
  else
    raise exception 'user reports cannot be deleted; dismiss the report instead';
  end if;

  delete from public.volt_reports
   where target_type = r.target_type and target_id = r.target_id;
end;
$$;

revoke execute on function public.volt_admin_delete_target(uuid) from public, anon;
grant  execute on function public.volt_admin_delete_target(uuid) to authenticated;


-- =====================================================================
-- 8. ROW-LEVEL SECURITY
-- =====================================================================
alter table public.courses                enable row level security;
alter table public.modules                enable row level security;
alter table public.enrollments            enable row level security;
alter table public.instructor_applications enable row level security;
alter table public.volt_spaces            enable row level security;
alter table public.volt_posts             enable row level security;
alter table public.volt_comments          enable row level security;
alter table public.volt_upvotes           enable row level security;
alter table public.volt_reports           enable row level security;
alter table public.volt_blocked_users     enable row level security;

-- ---- courses ------------------------------------------------------
drop policy if exists "courses readable" on public.courses;
create policy "courses readable" on public.courses
  for select to authenticated
  using (published or owner_id = (select auth.uid()) or public.is_admin());

drop policy if exists "admin or instructor creates courses" on public.courses;
create policy "admin or instructor creates courses" on public.courses
  for insert to authenticated
  with check (
    public.is_admin()
    or (public.is_instructor() and owner_id = (select auth.uid()))
  );

drop policy if exists "admin or owning instructor updates courses" on public.courses;
create policy "admin or owning instructor updates courses" on public.courses
  for update to authenticated
  using (public.is_admin()
         or (public.is_instructor() and owner_id = (select auth.uid())))
  with check (public.is_admin()
         or (public.is_instructor() and owner_id = (select auth.uid())));

drop policy if exists "admin or owning instructor deletes courses" on public.courses;
create policy "admin or owning instructor deletes courses" on public.courses
  for delete to authenticated
  using (public.is_admin()
         or (public.is_instructor() and owner_id = (select auth.uid())));

-- ---- modules ------------------------------------------------------
drop policy if exists "modules readable" on public.modules;
create policy "modules readable" on public.modules
  for select to authenticated
  using (exists (select 1 from public.courses c where c.id = course_id));

drop policy if exists "managers write modules" on public.modules;
create policy "managers insert modules" on public.modules
  for insert to authenticated
  with check (public.can_manage_course(course_id));

drop policy if exists "managers update modules" on public.modules;
create policy "managers update modules" on public.modules
  for update to authenticated
  using (public.can_manage_course(course_id))
  with check (public.can_manage_course(course_id));

drop policy if exists "managers delete modules" on public.modules;
create policy "managers delete modules" on public.modules
  for delete to authenticated
  using (public.can_manage_course(course_id));

-- ---- enrollments --------------------------------------------------
drop policy if exists "read own enrollments" on public.enrollments;
create policy "read own enrollments" on public.enrollments
  for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists "enroll self in published course" on public.enrollments;
create policy "enroll self in published course" on public.enrollments
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (select 1 from public.courses c where c.id = course_id and c.published)
  );

drop policy if exists "leave course" on public.enrollments;
create policy "leave course" on public.enrollments
  for delete to authenticated
  using (user_id = (select auth.uid()));

-- ---- lessons: instructors (own) OR admin may write ------------------
drop policy if exists "published lessons are readable, admin reads all" on public.lessons;
drop policy if exists "admin can insert lessons" on public.lessons;
drop policy if exists "admin can update lessons" on public.lessons;
drop policy if exists "admin can delete lessons" on public.lessons;
drop policy if exists "lessons readable" on public.lessons;
drop policy if exists "admin or instructor inserts lessons" on public.lessons;
drop policy if exists "admin or owning instructor updates lessons" on public.lessons;
drop policy if exists "admin or owning instructor deletes lessons" on public.lessons;

create policy "lessons readable" on public.lessons
  for select to authenticated
  using (published or public.is_admin() or owner_id = (select auth.uid()));

create policy "admin or instructor inserts lessons" on public.lessons
  for insert to authenticated
  with check (
    public.is_admin()
    or (
      public.is_instructor()
      and owner_id = (select auth.uid())
      and (course_id is null or public.can_manage_course(course_id))
    )
  );

create policy "admin or owning instructor updates lessons" on public.lessons
  for update to authenticated
  using (
    public.is_admin()
    or (public.is_instructor() and owner_id = (select auth.uid()))
  )
  with check (
    public.is_admin()
    or (
      public.is_instructor()
      and owner_id = (select auth.uid())
      and (course_id is null or public.can_manage_course(course_id))
    )
  );

create policy "admin or owning instructor deletes lessons" on public.lessons
  for delete to authenticated
  using (
    public.is_admin()
    or (public.is_instructor() and owner_id = (select auth.uid()))
  );

-- ---- instructor_applications --------------------------------------
drop policy if exists "read own application" on public.instructor_applications;
create policy "read own application" on public.instructor_applications
  for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists "owner reads all applications" on public.instructor_applications;
create policy "owner reads all applications" on public.instructor_applications
  for select to authenticated
  using (public.is_owner());

drop policy if exists "apply as instructor" on public.instructor_applications;
create policy "apply as instructor" on public.instructor_applications
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and status = 'pending'
    and reviewer_notes is null
    and reviewed_at is null
    and credential_doc_path like (select auth.uid())::text || '/%'
  );

drop policy if exists "resubmit after rejection" on public.instructor_applications;
create policy "resubmit after rejection" on public.instructor_applications
  for update to authenticated
  using (user_id = (select auth.uid()) and status = 'rejected')
  with check (
    user_id = (select auth.uid())
    and status = 'pending'
    and credential_doc_path like (select auth.uid())::text || '/%'
  );

-- Applicants may only touch their own form fields + the resubmit flip.
revoke update on public.instructor_applications from authenticated;
grant update (full_legal_name, professional_title, linkedin_or_portfolio_url,
              credential_doc_path, status)
  on public.instructor_applications to authenticated;
-- The owner decides through review_instructor_application() (section 3).

-- ---- spaces -------------------------------------------------------
drop policy if exists "spaces readable" on public.volt_spaces;
create policy "spaces readable" on public.volt_spaces
  for select to authenticated
  using (exists (select 1 from public.courses c where c.id = course_id));
-- no client writes: spaces are created by the trigger in section 5.

-- ---- posts --------------------------------------------------------
-- Clients read posts through volt_feed_view. The table itself is only
-- visible for your own rows (and to the owner for moderation).
drop policy if exists "read own posts" on public.volt_posts;
create policy "read own posts" on public.volt_posts
  for select to authenticated
  using (author_id = (select auth.uid()) or public.is_owner());

drop policy if exists "enrolled users create posts" on public.volt_posts;
create policy "enrolled users create posts" on public.volt_posts
  for insert to authenticated
  with check (
    author_id = (select auth.uid())
    and is_solved = false
    and upvotes_count = 0
    and comments_count = 0
    and (
      public.is_instructor() or public.is_admin()
      or exists (
        select 1
        from public.volt_spaces s
        join public.enrollments e on e.course_id = s.course_id
        where s.id = space_id and e.user_id = (select auth.uid())
      )
    )
  );

drop policy if exists "author or owner deletes post" on public.volt_posts;
create policy "author or owner deletes post" on public.volt_posts
  for delete to authenticated
  using (author_id = (select auth.uid()) or public.is_owner());
-- no UPDATE policy: counters / is_solved are trigger-managed.

-- ---- comments -----------------------------------------------------
drop policy if exists "read own comments" on public.volt_comments;
create policy "read own comments" on public.volt_comments
  for select to authenticated
  using (author_id = (select auth.uid()) or public.is_owner());

drop policy if exists "create comments" on public.volt_comments;
create policy "create comments" on public.volt_comments
  for insert to authenticated
  with check (
    author_id = (select auth.uid())
    and is_accepted_answer = false      -- only instructors can accept (RPC)
  );

drop policy if exists "author or owner deletes comment" on public.volt_comments;
create policy "author or owner deletes comment" on public.volt_comments
  for delete to authenticated
  using (author_id = (select auth.uid()) or public.is_owner());
-- no UPDATE policy: is_accepted_answer only changes through
-- volt_set_accepted_answer(), which requires role = 'instructor'.

-- ---- upvotes ------------------------------------------------------
drop policy if exists "read own upvotes" on public.volt_upvotes;
create policy "read own upvotes" on public.volt_upvotes
  for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists "upvote as self" on public.volt_upvotes;
create policy "upvote as self" on public.volt_upvotes
  for insert to authenticated
  with check (user_id = (select auth.uid()));

drop policy if exists "remove own upvote" on public.volt_upvotes;
create policy "remove own upvote" on public.volt_upvotes
  for delete to authenticated
  using (user_id = (select auth.uid()));

-- ---- reports ------------------------------------------------------
drop policy if exists "file a report" on public.volt_reports;
create policy "file a report" on public.volt_reports
  for insert to authenticated
  with check (reporter_id = (select auth.uid()));

drop policy if exists "owner reads reports" on public.volt_reports;
create policy "owner reads reports" on public.volt_reports
  for select to authenticated
  using (public.is_owner());

drop policy if exists "owner dismisses reports" on public.volt_reports;
create policy "owner dismisses reports" on public.volt_reports
  for delete to authenticated
  using (public.is_owner());

-- ---- blocked users ------------------------------------------------
drop policy if exists "read own blocks" on public.volt_blocked_users;
create policy "read own blocks" on public.volt_blocked_users
  for select to authenticated
  using (blocker_id = (select auth.uid()));

drop policy if exists "block as self" on public.volt_blocked_users;
create policy "block as self" on public.volt_blocked_users
  for insert to authenticated
  with check (blocker_id = (select auth.uid()));

drop policy if exists "unblock" on public.volt_blocked_users;
create policy "unblock" on public.volt_blocked_users
  for delete to authenticated
  using (blocker_id = (select auth.uid()));


-- =====================================================================
-- 9. STORAGE
-- =====================================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('volt-attachments', 'volt-attachments', true, 5242880,
   array['image/jpeg', 'image/png', 'image/webp']),
  ('instructor-docs', 'instructor-docs', false, 10485760,
   array['image/jpeg', 'image/png', 'image/webp', 'application/pdf'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- volt-attachments (public read via URL): users write only in their own folder.
drop policy if exists "attachments: upload to own folder" on storage.objects;
create policy "attachments: upload to own folder" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'volt-attachments'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "attachments: delete own files" on storage.objects;
create policy "attachments: delete own files" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'volt-attachments'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

-- instructor-docs (private): INSERT only into your own <uid>/ folder,
-- SELECT only for the owner email.
drop policy if exists "docs: upload to own folder" on storage.objects;
create policy "docs: upload to own folder" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'instructor-docs'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "docs: owner reads" on storage.objects;
create policy "docs: owner reads" on storage.objects
  for select to authenticated
  using (bucket_id = 'instructor-docs' and public.is_owner());


-- =====================================================================
-- 10. ONE-OFF: make the owner an admin (only if already signed up AND
--     email confirmed). Re-run this block if you sign up later.
-- =====================================================================
update public.profiles
   set role = 'admin', is_admin = true
 where id in (
   select id from auth.users
   where lower(email) = 'volt.circuits@gmail.com'
     and email_confirmed_at is not null
 );
