-- Lets AI feedback be saved from the Mixed simulator tab.
alter table public.voltsim_ai_feedback
  drop constraint if exists voltsim_ai_feedback_simulator_check;
alter table public.voltsim_ai_feedback
  add constraint voltsim_ai_feedback_simulator_check
  check (simulator in ('analog', 'digital', 'mixed'));
