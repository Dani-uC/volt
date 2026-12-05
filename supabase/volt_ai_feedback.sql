-- VoltSim AI: thumbs up / down on assistant answers.
-- Run once in the Supabase SQL editor. Safe to run again.
--
-- Each row keeps the question, the answer, the circuit it proposed and what
-- the in-app simulator test found, so bad answers can be replayed when you
-- change the prompt or the model. Users can only add and read their own rows;
-- read everything yourself from the dashboard (service role).

create table if not exists public.voltsim_ai_feedback (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null default auth.uid()
               references auth.users (id) on delete cascade,
  session_id   uuid references public.voltsim_chat_sessions (id) on delete set null,
  rating       smallint not null check (rating in (-1, 1)),
  prompt       text check (char_length(prompt) <= 4000),
  reply        text not null check (char_length(reply) <= 8000),
  comment      text check (char_length(comment) <= 1000),
  circuit      jsonb,
  sim_problems text[] not null default '{}',
  model        text,
  simulator    text not null default 'analog'
               check (simulator in ('analog', 'digital')),
  created_at   timestamptz not null default now()
);

create index if not exists voltsim_ai_feedback_created_idx
  on public.voltsim_ai_feedback (created_at desc);
create index if not exists voltsim_ai_feedback_bad_idx
  on public.voltsim_ai_feedback (created_at desc) where rating = -1;

alter table public.voltsim_ai_feedback enable row level security;

drop policy if exists "feedback: insert own" on public.voltsim_ai_feedback;
create policy "feedback: insert own" on public.voltsim_ai_feedback
  for insert to authenticated
  with check (user_id = auth.uid());

drop policy if exists "feedback: read own" on public.voltsim_ai_feedback;
create policy "feedback: read own" on public.voltsim_ai_feedback
  for select to authenticated
  using (user_id = auth.uid());

grant select, insert on public.voltsim_ai_feedback to authenticated;

-- Handy view for reviewing bad answers (dashboard / service role only).
create or replace view public.voltsim_ai_feedback_bad
with (security_invoker = true) as
  select created_at, model, simulator, prompt, comment, sim_problems, reply, circuit
  from public.voltsim_ai_feedback
  where rating = -1
  order by created_at desc;

revoke all on public.voltsim_ai_feedback_bad from anon, authenticated;
