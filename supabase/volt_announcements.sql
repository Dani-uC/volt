-- Volt: announcements that ONLY the owner can send to every user.
-- Run once in the Supabase SQL editor (needs is_owner() from
-- volt_community_and_verification.sql). Verified professionals and admins
-- cannot send; they keep their lesson and verification powers.

create table if not exists public.app_announcements (
  id         uuid primary key default gen_random_uuid(),
  title      text not null check (char_length(title) between 1 and 80),
  body       text not null check (char_length(body) between 1 and 400),
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references auth.users (id) on delete set null
);

create index if not exists app_announcements_created_idx
  on public.app_announcements (created_at desc);

alter table public.app_announcements enable row level security;

drop policy if exists announcements_read on public.app_announcements;
create policy announcements_read on public.app_announcements
  for select to authenticated using (true);

drop policy if exists announcements_admin_insert on public.app_announcements;
create policy announcements_admin_insert on public.app_announcements
  for insert to authenticated with check (public.is_owner());

drop policy if exists announcements_admin_delete on public.app_announcements;
create policy announcements_admin_delete on public.app_announcements
  for delete to authenticated using (public.is_owner());

-- Live delivery to apps that are open right now.
do $$
begin
  alter publication supabase_realtime add table public.app_announcements;
exception when duplicate_object then null;
end $$;
