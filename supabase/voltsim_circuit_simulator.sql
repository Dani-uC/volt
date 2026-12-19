-- Run once in the Supabase SQL editor.
-- The merged "Circuit" simulator saves circuits tagged 'circuit'. Shared
-- (community) circuits had a check that only allowed analog / digital.
alter table public.shared_circuits
  drop constraint if exists shared_circuits_simulator_check;
alter table public.shared_circuits
  add constraint shared_circuits_simulator_check
  check (simulator in ('analog', 'digital', 'circuit'));
