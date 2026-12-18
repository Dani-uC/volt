-- Volt AI plans and monthly allowances. Safe to run more than once.
-- Run AFTER ai_moderation_and_assistant.sql and volt_ai_cost_control.sql.

do $$
begin
  if to_regclass('public.volt_ai_usage') is null or to_regclass('public.volt_ai_budget') is null then
    raise exception 'Run ai_moderation_and_assistant.sql and volt_ai_cost_control.sql first.';
  end if;
end $$;

-- Who is on Plus. No row = Free. Only the server (or you, in the SQL editor)
-- can write here, so a user can never upgrade themselves.
create table if not exists public.volt_plans (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  plan       text not null default 'plus' check (plan in ('plus')),
  expires_at timestamptz,                    -- null = no end date
  updated_at timestamptz not null default now()
);
alter table public.volt_plans enable row level security;
revoke all on public.volt_plans from anon, authenticated;
grant select on public.volt_plans to authenticated;
grant all on public.volt_plans to service_role;
drop policy if exists "read own plan" on public.volt_plans;
create policy "read own plan" on public.volt_plans
  for select to authenticated using (user_id = auth.uid());

-- Gives a unit back when a request fails or did not build a circuit.
create or replace function public.volt_ai_refund(p_user uuid, p_kind text, p_bucket text)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.volt_ai_usage set count = greatest(count - 1, 0)
  where user_id = p_user and kind = p_kind and bucket = p_bucket;
$$;
revoke execute on function public.volt_ai_refund(uuid, text, text) from public, anon, authenticated;
grant  execute on function public.volt_ai_refund(uuid, text, text) to service_role;

-- The old cleanup would also delete this month's counters ('2026-12' sorts
-- before any day in December), which would reset everyone's monthly limit.
create or replace function public.volt_ai_usage_cleanup()
returns void
language sql
security definer
set search_path = ''
as $$
  delete from public.volt_ai_usage
  where (length(bucket) = 7 and bucket < to_char(now() at time zone 'utc', 'YYYY-MM'))
     or (length(bucket) > 7 and bucket < to_char((now() at time zone 'utc') - interval '3 days', 'YYYY-MM-DD'));
$$;

-- Launch spending caps (USD).
update public.volt_ai_budget
   set daily_limit_usd = 3, monthly_limit_usd = 10
 where id = 1;
