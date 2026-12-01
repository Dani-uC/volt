-- =====================================================================
-- Volt: persistent VoltSim AI chat history
-- Run once in the Supabase SQL Editor (safe to re-run).
--
-- Who writes what:
--   * The `voltsim-assistant` Edge Function (service role) creates sessions
--     and inserts messages. Clients have NO insert policy, so nobody can
--     forge a 'model' turn into their own history.
--   * The app (authenticated) can read, rename (sessions) and delete its own
--     sessions / messages through RLS.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Sessions
-- ---------------------------------------------------------------------
create table if not exists public.voltsim_chat_sessions (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users (id) on delete cascade,
  -- Optional link to a saved circuit; the chat survives if it is deleted.
  circuit_id uuid references public.circuits (id) on delete set null,
  title      text not null default 'New chat'
             check (char_length(title) between 1 and 120),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists voltsim_chat_sessions_user_idx
  on public.voltsim_chat_sessions (user_id, updated_at desc);
create index if not exists voltsim_chat_sessions_circuit_idx
  on public.voltsim_chat_sessions (circuit_id)
  where circuit_id is not null;

-- ---------------------------------------------------------------------
-- 2. Messages
--    tool_actions:
--      model rows : {"action": "replace_circuit"|"modify_circuit",
--                    "circuit": {...validated circuit JSON...},
--                    "warnings": [...], "assumptions": [...]}
--      user rows  : {"images": N, "intent": "image_to_circuit"}  (only when
--                    images were attached; the images themselves are NEVER
--                    stored)
-- ---------------------------------------------------------------------
create table if not exists public.voltsim_chat_messages (
  id           uuid primary key default gen_random_uuid(),
  session_id   uuid not null
               references public.voltsim_chat_sessions (id) on delete cascade,
  user_id      uuid not null references auth.users (id) on delete cascade,
  role         text not null check (role in ('user', 'model')),
  content      text not null check (char_length(content) <= 32000),
  tool_actions jsonb,
  created_at   timestamptz not null default now()
);

create index if not exists voltsim_chat_messages_session_idx
  on public.voltsim_chat_messages (session_id, created_at);

-- ---------------------------------------------------------------------
-- 3. Keep sessions.updated_at fresh whenever a message lands
-- ---------------------------------------------------------------------
create or replace function public.voltsim_chat_touch_session()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.voltsim_chat_sessions
     set updated_at = now()
   where id = new.session_id;
  return new;
end;
$$;

revoke execute on function public.voltsim_chat_touch_session()
  from public, anon, authenticated;

drop trigger if exists voltsim_chat_messages_touch
  on public.voltsim_chat_messages;
create trigger voltsim_chat_messages_touch
  after insert on public.voltsim_chat_messages
  for each row execute function public.voltsim_chat_touch_session();

-- ---------------------------------------------------------------------
-- 4. Row-Level Security
-- ---------------------------------------------------------------------
alter table public.voltsim_chat_sessions enable row level security;
alter table public.voltsim_chat_messages enable row level security;

drop policy if exists "own chat sessions: select" on public.voltsim_chat_sessions;
create policy "own chat sessions: select" on public.voltsim_chat_sessions
  for select to authenticated
  using (user_id = (select auth.uid()));

-- Rename only (title); ownership and links cannot be moved to someone else.
drop policy if exists "own chat sessions: update" on public.voltsim_chat_sessions;
create policy "own chat sessions: update" on public.voltsim_chat_sessions
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists "own chat sessions: delete" on public.voltsim_chat_sessions;
create policy "own chat sessions: delete" on public.voltsim_chat_sessions
  for delete to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists "own chat messages: select" on public.voltsim_chat_messages;
create policy "own chat messages: select" on public.voltsim_chat_messages
  for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists "own chat messages: delete" on public.voltsim_chat_messages;
create policy "own chat messages: delete" on public.voltsim_chat_messages
  for delete to authenticated
  using (user_id = (select auth.uid()));

-- (No INSERT policies on purpose: the Edge Function writes with the service
--  role, which bypasses RLS. Messages are immutable: no UPDATE policy.)

-- Column-level guard: the app may only rename a session.
revoke update on public.voltsim_chat_sessions from authenticated;
grant  update (title) on public.voltsim_chat_sessions to authenticated;
