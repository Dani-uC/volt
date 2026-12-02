-- =====================================================================
-- Applied to the live "volt" project (Dec 2026).
--   * volt_bookmarks   - saved posts, private to each user
--   * volt_post_extras - per-image crop rectangles + a shared lesson/module/course
--   * volt_feed_view   - same columns as before + media_crops, share_kind,
--                        share_ref, share_title, share_subtitle, bookmarked_at
--
-- A share stores only a REFERENCE (kind + id). The title shown in the feed is
-- looked up from lessons/modules/courses, so clients can never write free text
-- into the feed through this table (it would bypass the moderation function).
-- A trigger also verifies the author really completed what they share.
-- =====================================================================

-- ---- bookmarks ------------------------------------------------------
create table if not exists public.volt_bookmarks (
  user_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  post_id    uuid not null references public.volt_posts(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, post_id)
);
create index if not exists volt_bookmarks_post_idx on public.volt_bookmarks (post_id);
create index if not exists volt_bookmarks_user_recent_idx on public.volt_bookmarks (user_id, created_at desc);

alter table public.volt_bookmarks enable row level security;
create policy "bookmarks: read own" on public.volt_bookmarks
  for select to authenticated using (user_id = (select auth.uid()));
create policy "bookmarks: add own" on public.volt_bookmarks
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy "bookmarks: remove own" on public.volt_bookmarks
  for delete to authenticated using (user_id = (select auth.uid()));

revoke all on table public.volt_bookmarks from anon, public;
revoke all on table public.volt_bookmarks from authenticated;
grant select, insert, delete on table public.volt_bookmarks to authenticated;

-- ---- post extras ----------------------------------------------------
create table if not exists public.volt_post_extras (
  post_id     uuid primary key references public.volt_posts(id) on delete cascade,
  media_crops jsonb,   -- [{x,y,w,h,ar} | null, ...] parallel to volt_posts.media_urls
  share_kind  text,    -- 'lesson' | 'module' | 'course'
  share_ref   text,    -- lesson id / module uuid / course uuid
  created_at  timestamptz not null default now(),
  constraint volt_post_extras_crops_chk check (
    media_crops is null
    or (jsonb_typeof(media_crops) = 'array' and jsonb_array_length(media_crops) <= 4)),
  constraint volt_post_extras_share_chk check (
    (share_kind is null and share_ref is null)
    or (share_kind = 'lesson' and share_ref ~ '^[0-9]{1,9}$')
    or (share_kind in ('module','course')
        and share_ref ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'))
);

alter table public.volt_post_extras enable row level security;
create policy "extras: readable by signed-in users" on public.volt_post_extras
  for select to authenticated using (true);
create policy "extras: author adds to own post" on public.volt_post_extras
  for insert to authenticated
  with check (exists (select 1 from public.volt_posts p
                       where p.id = post_id and p.author_id = (select auth.uid())));

revoke all on table public.volt_post_extras from anon, public;
revoke all on table public.volt_post_extras from authenticated;
grant select, insert on table public.volt_post_extras to authenticated;

create or replace function public.volt_post_extras_check()
 returns trigger
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  author uuid;
  n      integer;
  done   integer;
begin
  if new.share_kind is null then
    return new;
  end if;

  select p.author_id into author from public.volt_posts p where p.id = new.post_id;

  if new.share_kind = 'lesson' then
    -- Completed AND currently published (a draft lesson's title must never reach the feed).
    if author is null or not exists (
      select 1
        from public.lesson_progress lp
        join public.lessons l on l.id = lp.lesson_id
       where lp.user_id = author
         and lp.lesson_id = new.share_ref::integer
         and l.published
    ) then
      raise exception 'You can only share lessons you have completed.' using errcode = '42501';
    end if;
  else
    select count(*), count(lp.lesson_id)
      into n, done
      from public.lessons l
      left join public.lesson_progress lp
             on lp.lesson_id = l.id and lp.user_id = author
     where l.published
       and ((new.share_kind = 'module' and l.module_id = new.share_ref::uuid)
         or (new.share_kind = 'course' and l.course_id = new.share_ref::uuid));
    if author is null or n = 0 or done < n then
      raise exception 'You can only share a % you have fully completed.', new.share_kind
        using errcode = '42501';
    end if;
  end if;
  return new;
end;
$function$;

revoke execute on function public.volt_post_extras_check() from public, anon, authenticated;

drop trigger if exists volt_post_extras_check_trg on public.volt_post_extras;
create trigger volt_post_extras_check_trg
  before insert on public.volt_post_extras
  for each row execute function public.volt_post_extras_check();

-- ---- feed view (new columns appended at the end) ----------------------
create or replace view public.volt_feed_view as
 select p.id,
    p.space_id,
    s.course_id,
    c.title as course_title,
    p.lesson_id,
    l.title as lesson_title,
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
    case when p.is_anonymous then null::uuid else p.author_id end as author_id,
    p.author_id = (select auth.uid()) as is_mine,
    case when p.is_anonymous then 'Anonymous Student'::text
         else coalesce(nullif(pr.display_name, ''::text), nullif(pr.username, ''::text), 'Learner'::text) end as author_name,
    case when p.is_anonymous then null::text else pr.avatar_url end as avatar_url,
    case when p.is_anonymous then false else coalesce(pr.is_verified_pro, false) end as author_is_verified_pro,
    case when p.is_anonymous then null::text else pr.professional_title end as author_professional_title,
    (exists (select 1 from public.volt_upvotes u
              where u.post_id = p.id and u.user_id = (select auth.uid()))) as has_upvoted,
    (exists (select 1 from public.enrollments e
              where e.course_id = s.course_id and e.user_id = (select auth.uid()))) as is_enrolled,
    (p.upvotes_count + p.comments_count * 2)::double precision
      / power(extract(epoch from now() - p.created_at) / 3600.0 + 2::numeric, 1.5)::double precision as hot_score,
    p.moderation_status,
    p.moderation_tier,
    x.media_crops,
    x.share_kind,
    x.share_ref,
    case x.share_kind
      when 'lesson' then (select l2.title from public.lessons l2 where l2.id = x.share_ref::integer)
      when 'module' then (select m2.title from public.modules m2 where m2.id = x.share_ref::uuid)
      when 'course' then (select c2.title from public.courses c2 where c2.id = x.share_ref::uuid)
    end as share_title,
    case x.share_kind
      when 'lesson' then (select c3.title from public.lessons l3
                            join public.courses c3 on c3.id = l3.course_id
                           where l3.id = x.share_ref::integer)
      when 'module' then (select c4.title from public.modules m4
                            join public.courses c4 on c4.id = m4.course_id
                           where m4.id = x.share_ref::uuid)
      when 'course' then (select count(*)::text || ' lessons' from public.lessons l5
                           where l5.course_id = x.share_ref::uuid and l5.published)
    end as share_subtitle,
    (select b.created_at from public.volt_bookmarks b
      where b.post_id = p.id and b.user_id = (select auth.uid())) as bookmarked_at
   from public.volt_posts p
     join public.volt_spaces s on s.id = p.space_id
     join public.courses c on c.id = s.course_id
     left join public.lessons l on l.id = p.lesson_id
     left join public.profiles pr on pr.id = p.author_id
     left join public.volt_post_extras x on x.post_id = p.id
  where (c.published or public.is_admin())
    and (p.moderation_status = 'published'::text
         or (p.moderation_status = 'pending_review'::text and p.author_id = (select auth.uid())))
    and not (exists (select 1 from public.volt_blocked_users b2
                      where b2.blocker_id = (select auth.uid()) and b2.blocked_id = p.author_id));
