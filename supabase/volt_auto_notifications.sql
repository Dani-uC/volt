-- Volt: automatic, personal notifications.
--   * "<name> just passed you on the leaderboard"  (trigger on XP change)
--   * "We miss you"                                 (daily job, 3+ days away)
--   * "Your N-day streak ends tonight"              (daily job)
-- Run once in the Supabase SQL editor, after schema.sql and
-- volt_streak_level_hardening.sql.

create table if not exists public.user_notifications (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users (id) on delete cascade,
  kind       text not null,
  title      text not null,
  body       text not null,
  created_at timestamptz not null default now(),
  read_at    timestamptz
);

create index if not exists user_notifications_user_idx
  on public.user_notifications (user_id, created_at desc);

alter table public.user_notifications enable row level security;

drop policy if exists un_read_own on public.user_notifications;
create policy un_read_own on public.user_notifications
  for select to authenticated using (user_id = (select auth.uid()));

-- Users may only mark their own as read (nothing else is writable).
drop policy if exists un_update_own on public.user_notifications;
create policy un_update_own on public.user_notifications
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
revoke update on public.user_notifications from authenticated;
grant update (read_at) on public.user_notifications to authenticated;

do $$
begin
  alter publication supabase_realtime add table public.user_notifications;
exception when duplicate_object then null;
end $$;

-- ---- 1. someone overtook you -----------------------------------------
create or replace function public.volt_notify_overtaken()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  who text;
begin
  if new.xp <= old.xp then return new; end if;
  who := coalesce(nullif(new.display_name, ''), nullif(new.username, ''), 'Someone');

  insert into public.user_notifications (user_id, kind, title, body)
  select p.id,
         'overtaken',
         who || ' just passed you!',
         who || ' is now ahead of you on the leaderboard. A lesson or two '
           || 'will put you back in front.'
    from public.profiles p
   where p.id <> new.id
     and p.xp >= old.xp          -- was ahead of or level with the climber...
     and p.xp < new.xp           -- ...and is now behind
     and not exists (            -- at most one of these every 6 hours
           select 1 from public.user_notifications n
            where n.user_id = p.id
              and n.kind = 'overtaken'
              and n.created_at > now() - interval '6 hours');
  return new;
end;
$$;

drop trigger if exists volt_overtaken on public.profiles;
create trigger volt_overtaken
  after update of xp on public.profiles
  for each row execute function public.volt_notify_overtaken();

-- ---- 2 + 3. daily nudges ---------------------------------------------
create or replace function public.volt_send_nudges()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Streak about to break: practised yesterday, nothing yet today.
  insert into public.user_notifications (user_id, kind, title, body)
  select p.id, 'streak',
         'Your ' || p.streak || '-day streak ends tonight',
         'One quick lesson keeps it alive. You have worked hard for this!'
    from public.profiles p
   where p.streak >= 3
     and p.last_active_date = current_date - 1
     and not exists (
           select 1 from public.user_notifications n
            where n.user_id = p.id and n.kind = 'streak'
              and n.created_at > now() - interval '20 hours');

  -- Away for 3+ days: a warm nudge, then not again for 4 days.
  insert into public.user_notifications (user_id, kind, title, body)
  select p.id, 'inactive',
         'We miss you at Volt',
         'It has been a few days. Pick up where you left off, even 5 minutes counts.'
    from public.profiles p
   where p.last_active_date is not null
     and p.last_active_date <= current_date - 3
     and not exists (
           select 1 from public.user_notifications n
            where n.user_id = p.id and n.kind = 'inactive'
              and n.created_at > now() - interval '4 days');

  -- Keep the table small.
  delete from public.user_notifications
   where created_at < now() - interval '60 days';
end;
$$;

revoke execute on function public.volt_send_nudges() from public, anon, authenticated;

-- Run every day at 16:00 UTC (17:00 in Lagos). Needs the pg_cron extension:
-- Supabase dashboard > Database > Extensions > pg_cron (enable), then re-run.
do $$
begin
  create extension if not exists pg_cron;
  perform cron.unschedule('volt-daily-nudges')
    where exists (select 1 from cron.job where jobname = 'volt-daily-nudges');
  perform cron.schedule('volt-daily-nudges', '0 16 * * *',
                        'select public.volt_send_nudges()');
exception when others then
  raise notice 'pg_cron not available: enable it, then run this block again. (%)', sqlerrm;
end $$;
