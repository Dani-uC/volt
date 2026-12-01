-- =====================================================================
-- Volt: Gemini moderation + VoltSim AI assistant (server side)
--
-- Run AFTER schema.sql, lessons_admin.sql and
-- volt_community_and_verification.sql. Safe to re-run.
--
-- What this does
--   1. volt_posts gets moderation columns (existing rows stay 'published').
--   2. Clients can NO LONGER insert into volt_posts directly. Posts are
--      created by the `moderate-post` Edge Function (service role), after
--      Gemini has classified them. This is what makes moderation
--      server-side and impossible to skip from the app.
--   3. volt_moderation_log: audit trail of every verdict + review queue.
--   4. volt_feed_view hides unpublished posts (authors still see their own).
--   5. volt_ai_usage: per-user daily/minute quota counters used by both
--      Edge Functions to protect the Gemini free-tier rate limits.
-- =====================================================================


-- =====================================================================
-- 1. POST MODERATION COLUMNS
-- =====================================================================
alter table public.volt_posts
  add column if not exists moderation_status text not null default 'published',
  add column if not exists moderation_tier   text,
  add column if not exists topic_area        text;

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'volt_posts_moderation_status_check'
  ) then
    alter table public.volt_posts
      add constraint volt_posts_moderation_status_check
      check (moderation_status in ('published', 'pending_review', 'rejected'));
  end if;
  if not exists (
    select 1 from pg_constraint where conname = 'volt_posts_moderation_tier_check'
  ) then
    alter table public.volt_posts
      add constraint volt_posts_moderation_tier_check
      check (moderation_tier is null
             or moderation_tier in ('core_technical', 'culture_adjacent', 'off_topic'));
  end if;
end $$;

create index if not exists volt_posts_moderation_idx
  on public.volt_posts (moderation_status) where moderation_status <> 'published';


-- =====================================================================
-- 2. CLIENTS CANNOT INSERT POSTS DIRECTLY ANY MORE
-- =====================================================================
drop policy if exists "enrolled users create posts" on public.volt_posts;
-- (no replacement policy: the Edge Function inserts with the service role,
--  which bypasses RLS. Authors can still read and delete their own posts.)

-- Same eligibility rule the old INSERT policy enforced, but taking an
-- explicit user id because the service role has no auth.uid().
create or replace function public.volt_can_post(p_user uuid, p_space uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select
    exists (
      select 1 from public.profiles pr
      where pr.id = p_user
        and (pr.is_admin or (pr.role = 'instructor' and pr.is_verified_pro))
    )
    or exists (
      select 1
      from public.volt_spaces s
      join public.enrollments e on e.course_id = s.course_id
      where s.id = p_space and e.user_id = p_user
    );
$$;

revoke execute on function public.volt_can_post(uuid, uuid) from public, anon, authenticated;
grant  execute on function public.volt_can_post(uuid, uuid) to service_role;


-- =====================================================================
-- 3. MODERATION LOG + REVIEW QUEUE
-- =====================================================================
create table if not exists public.volt_moderation_log (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references auth.users (id) on delete cascade,
  space_id      uuid references public.volt_spaces (id) on delete set null,
  post_id       uuid references public.volt_posts (id) on delete set null,
  -- what Gemini said (null when the call failed)
  tier          text check (tier is null
                  or tier in ('core_technical', 'culture_adjacent', 'off_topic')),
  is_allowed    boolean,
  confidence    text check (confidence is null or confidence in ('high', 'medium', 'low')),
  topic_area    text,
  reason        text,
  -- what we did about it
  decision      text not null check (decision in
                  ('published', 'pending_review', 'rejected', 'error_review')),
  error_detail  text,
  model         text,
  had_images    boolean not null default false,
  title_snippet text,                       -- first 140 chars, for the queue UI
  latency_ms    integer,
  -- human review of pending_review / error_review rows
  review_status text not null default 'none'
                  check (review_status in ('none', 'pending', 'approved', 'rejected')),
  reviewed_by   uuid references auth.users (id) on delete set null,
  reviewed_at   timestamptz,
  created_at    timestamptz not null default now()
);

create index if not exists volt_moderation_log_user_idx
  on public.volt_moderation_log (user_id, created_at desc);
create index if not exists volt_moderation_log_queue_idx
  on public.volt_moderation_log (created_at desc) where review_status = 'pending';

alter table public.volt_moderation_log enable row level security;

-- Users never read the log (it contains Gemini's reasoning); the owner does.
drop policy if exists "owner reads moderation log" on public.volt_moderation_log;
create policy "owner reads moderation log" on public.volt_moderation_log
  for select to authenticated
  using (public.is_owner());
-- no client INSERT/UPDATE/DELETE policies: written by the Edge Function only.

-- Owner: pending queue with the post content.
create or replace function public.volt_moderation_queue()
returns table (
  log_id        uuid,
  post_id       uuid,
  author_id     uuid,
  author_name   text,
  title         text,
  body          text,
  media_urls    text[],
  tier          text,
  confidence    text,
  topic_area    text,
  reason        text,
  decision      text,
  error_detail  text,
  created_at    timestamptz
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
    l.id, p.id, l.user_id,
    coalesce(nullif(pr.display_name, ''), nullif(pr.username, ''), 'Learner'),
    p.title, p.body, p.media_urls,
    l.tier, l.confidence, l.topic_area, l.reason, l.decision, l.error_detail,
    l.created_at
  from public.volt_moderation_log l
  join public.volt_posts p on p.id = l.post_id
  left join public.profiles pr on pr.id = l.user_id
  where l.review_status = 'pending'
    and p.moderation_status = 'pending_review'
  order by l.created_at asc
  limit 200;
end;
$$;

revoke execute on function public.volt_moderation_queue() from public, anon;
grant  execute on function public.volt_moderation_queue() to authenticated;

-- Owner: approve (publish) or reject a queued post.
create or replace function public.volt_moderation_review(p_log_id uuid, p_approve boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_post uuid;
begin
  if not public.is_owner() then
    raise exception 'forbidden';
  end if;

  select post_id into v_post
  from public.volt_moderation_log
  where id = p_log_id and review_status = 'pending';

  if not found then
    raise exception 'nothing to review';
  end if;

  update public.volt_posts
     set moderation_status = case when p_approve then 'published' else 'rejected' end,
         last_activity_at = case when p_approve then now() else last_activity_at end
   where id = v_post;

  update public.volt_moderation_log
     set review_status = case when p_approve then 'approved' else 'rejected' end,
         reviewed_by = (select auth.uid()),
         reviewed_at = now()
   where id = p_log_id;
end;
$$;

revoke execute on function public.volt_moderation_review(uuid, boolean) from public, anon;
grant  execute on function public.volt_moderation_review(uuid, boolean) to authenticated;


-- =====================================================================
-- 4. FEED VIEW: hide unpublished posts (authors / owner still see theirs)
--    Only trailing columns were added, so CREATE OR REPLACE is allowed.
-- =====================================================================
create or replace view public.volt_feed_view as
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
  exists (
    select 1 from public.volt_upvotes u
    where u.post_id = p.id and u.user_id = (select auth.uid())
  )                                                       as has_upvoted,
  exists (
    select 1 from public.enrollments e
    where e.course_id = s.course_id and e.user_id = (select auth.uid())
  )                                                       as is_enrolled,
  ((p.upvotes_count + p.comments_count * 2)::float8
     / power(extract(epoch from (now() - p.created_at)) / 3600.0 + 2, 1.5)::float8
  )                                                       as hot_score,
  -- new trailing columns
  p.moderation_status,
  p.moderation_tier
from public.volt_posts p
join public.volt_spaces s on s.id = p.space_id
join public.courses c     on c.id = s.course_id
left join public.lessons l   on l.id = p.lesson_id
left join public.profiles pr on pr.id = p.author_id
where (c.published or public.is_admin())
  and (
    p.moderation_status = 'published'
    or (p.moderation_status = 'pending_review' and p.author_id = (select auth.uid()))
  )
  and not exists (
    select 1 from public.volt_blocked_users b
    where b.blocker_id = (select auth.uid())
      and b.blocked_id = p.author_id
  );

grant select on public.volt_feed_view to authenticated;


-- =====================================================================
-- 5. AI QUOTA COUNTERS (used by both Edge Functions)
--    kind: 'moderation' | 'assistant' | 'assistant_image'
--    bucket: 'YYYY-MM-DD' (daily) or 'YYYY-MM-DDTHH24:MI' (per-minute)
-- =====================================================================
create table if not exists public.volt_ai_usage (
  user_id uuid not null references auth.users (id) on delete cascade,
  kind    text not null,
  bucket  text not null,
  count   integer not null default 0,
  primary key (user_id, kind, bucket)
);

alter table public.volt_ai_usage enable row level security;
-- no policies: service role only.

-- Atomically add 1 and report whether the caller is still under [p_limit].
create or replace function public.volt_ai_consume(
  p_user   uuid,
  p_kind   text,
  p_bucket text,
  p_limit  integer
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  insert into public.volt_ai_usage as u (user_id, kind, bucket, count)
  values (p_user, p_kind, p_bucket, 1)
  on conflict (user_id, kind, bucket)
  do update set count = u.count + 1
  returning u.count into v_count;

  return v_count <= p_limit;
end;
$$;

revoke execute on function public.volt_ai_consume(uuid, text, text, integer)
  from public, anon, authenticated;
grant  execute on function public.volt_ai_consume(uuid, text, text, integer)
  to service_role;

-- Housekeeping: drop counters older than 3 days (call from a cron if wanted).
create or replace function public.volt_ai_usage_cleanup()
returns void
language sql
security definer
set search_path = ''
as $$
  delete from public.volt_ai_usage
  where bucket < to_char(now() - interval '3 days', 'YYYY-MM-DD');
$$;

revoke execute on function public.volt_ai_usage_cleanup() from public, anon, authenticated;
grant  execute on function public.volt_ai_usage_cleanup() to service_role;
