-- =====================================================================
-- Circuit simulation clips on community posts.
-- Run AFTER volt_community_bookmarks_crops_shares.sql. Safe to re-run.
--
--   * volt_post_extras.media_clip - public URL of a short, compressed GIF of
--     a shared circuit running (recorded in VoltSim). Its still poster frame
--     is media_urls[0], which the moderate-post function checks as usual
--     (Gemini can't read GIFs, so the clip itself is never sent to it).
--   * volt-attachments bucket - now also accepts image/gif.
--   * volt_feed_view - same columns as before + media_clip (appended).
--
-- The clip URL must point into the author's OWN folder of volt-attachments
-- and the post must already have a picture (the poster frame).
-- =====================================================================

alter table public.volt_post_extras
  add column if not exists media_clip text;

alter table public.volt_post_extras
  drop constraint if exists volt_post_extras_clip_chk;
alter table public.volt_post_extras
  add constraint volt_post_extras_clip_chk check (
    media_clip is null
    or media_clip ~ '^https://[^/]+/storage/v1/object/public/volt-attachments/[0-9a-f-]{36}/[0-9]+_[0-9]+\.gif$');

create or replace function public.volt_post_extras_clip_check()
 returns trigger
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  author uuid;
  pics   integer;
begin
  if new.media_clip is null then
    return new;
  end if;
  select p.author_id, coalesce(array_length(p.media_urls, 1), 0)
    into author, pics
    from public.volt_posts p where p.id = new.post_id;
  if author is null
     or position('/volt-attachments/' || author::text || '/' in new.media_clip) = 0 then
    raise exception 'The clip must be one of your own uploads.' using errcode = '42501';
  end if;
  if pics = 0 then
    raise exception 'A clip needs its poster picture on the post.' using errcode = '23514';
  end if;
  return new;
end;
$function$;

revoke execute on function public.volt_post_extras_clip_check() from public, anon, authenticated;

drop trigger if exists volt_post_extras_clip_trg on public.volt_post_extras;
create trigger volt_post_extras_clip_trg
  before insert on public.volt_post_extras
  for each row execute function public.volt_post_extras_clip_check();

-- ---- storage: allow GIF clips (5 MB file limit unchanged) -------------
update storage.buckets
   set allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp', 'image/gif']
 where id = 'volt-attachments';

-- ---- feed view (media_clip appended at the end) -----------------------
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
      where b.post_id = p.id and b.user_id = (select auth.uid())) as bookmarked_at,
    x.media_clip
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
