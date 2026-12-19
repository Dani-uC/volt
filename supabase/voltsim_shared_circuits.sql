-- Shared circuits: a circuit a student attaches to a community post.
-- Run once in Supabase -> SQL Editor (safe to re-run).
--
-- The post body carries a marker  [[voltsim:<uuid>]]  that the app turns into
-- an "Open in VoltSim" card. The circuit itself lives here (the image-only
-- `volt-attachments` bucket cannot hold JSON).

create table if not exists public.shared_circuits (
  id              uuid primary key default gen_random_uuid(),
  owner_id        uuid not null default auth.uid() references auth.users(id) on delete cascade,
  name            text not null check (char_length(name) between 1 and 120),
  simulator       text not null default 'analog' check (simulator in ('analog', 'digital', 'circuit')),
  component_count integer not null default 0,
  data            jsonb not null,
  created_at      timestamptz not null default now(),
  constraint shared_circuits_size check (octet_length(data::text) <= 262144)
);

create index if not exists shared_circuits_owner_idx
  on public.shared_circuits (owner_id, created_at desc);

alter table public.shared_circuits enable row level security;

-- Anyone signed in can open a shared circuit (they need the id from a post).
drop policy if exists "shared_circuits: read" on public.shared_circuits;
create policy "shared_circuits: read" on public.shared_circuits
  for select to authenticated using (true);

drop policy if exists "shared_circuits: insert own" on public.shared_circuits;
create policy "shared_circuits: insert own" on public.shared_circuits
  for insert to authenticated with check (owner_id = auth.uid());

drop policy if exists "shared_circuits: delete own" on public.shared_circuits;
create policy "shared_circuits: delete own" on public.shared_circuits
  for delete to authenticated using (owner_id = auth.uid());
