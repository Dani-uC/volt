-- Volt Plus store subscriptions. Run AFTER volt_ai_plans.sql. Safe to re-run.
-- source = 'manual' is a row you added yourself (test accounts, gifts); the
-- store sync never removes an active one.

alter table public.volt_plans
  add column if not exists source     text not null default 'manual',
  add column if not exists product_id text;

alter table public.volt_plans drop constraint if exists volt_plans_source_check;
alter table public.volt_plans add constraint volt_plans_source_check
  check (source in ('manual', 'play_store', 'app_store', 'other'));
