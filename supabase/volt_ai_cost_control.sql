-- AI cost control: per-request usage log, daily rollup, spending limits and
-- alerts. Used by the voltsim-assistant and moderate-post Edge Functions.
-- Run once in the Supabase SQL editor. Safe to run again.
--
-- PREREQUISITES (checked by the block below; it stops with a clear message):
--   run order: schema.sql -> lessons_admin.sql -> volt_community_and_verification.sql
--              -> ai_moderation_and_assistant.sql -> THIS FILE.
--   needs: auth.users, public.is_owner() [community], public.volt_ai_usage and
--          public.volt_ai_consume() [ai_moderation_and_assistant.sql].
-- Everything is written by the service role (Edge Functions); only the app
-- owner can read it, and only the owner can change the budget row.

-- ---------------------------------------------------------------- preflight
do $$
declare
  missing text := '';
begin
  if to_regclass('auth.users') is null then missing := missing || ' auth.users;'; end if;
  if to_regprocedure('public.is_owner()') is null then
    missing := missing || ' public.is_owner() (volt_community_and_verification.sql);';
  end if;
  if to_regclass('public.volt_ai_usage') is null then
    missing := missing || ' public.volt_ai_usage (ai_moderation_and_assistant.sql);';
  end if;
  if to_regprocedure('public.volt_ai_consume(uuid,text,text,integer)') is null then
    missing := missing || ' public.volt_ai_consume() (ai_moderation_and_assistant.sql);';
  end if;
  if missing <> '' then
    raise exception 'volt_ai_cost_control.sql: missing prerequisites:%', missing;
  end if;
end $$;

-- ---------------------------------------------------------------- request log
create table if not exists public.volt_ai_request_log (
  id                bigint generated always as identity primary key,
  created_at        timestamptz not null default now(),
  user_id           uuid references auth.users (id) on delete set null,
  feature           text not null,             -- 'assistant' | 'moderation'
  tier              text,                      -- 'lite' | 'standard' | 'pro'
  complexity        text,                      -- 'low' | 'medium' | 'high'
  model             text,                      -- model that produced the answer
  input_tokens      integer not null default 0,
  output_tokens     integer not null default 0,
  thinking_tokens   integer not null default 0,
  cached_tokens     integer not null default 0,
  cost_usd          numeric(12, 6) not null default 0,
  calls             integer not null default 1,  -- billed Gemini responses
  success           boolean not null,
  error_kind        text,
  escalated         boolean not null default false,
  escalation_reason text,
  fell_back         boolean not null default false,  -- answered by a fallback model
  requested_model   text,                            -- model first asked
  latency_ms        integer
);

create index if not exists volt_ai_request_log_time_idx
  on public.volt_ai_request_log (created_at desc);
create index if not exists volt_ai_request_log_user_idx
  on public.volt_ai_request_log (user_id, created_at desc);

-- ---------------------------------------------------------------- per-model usage
-- One row per (request, model). A request that started on Lite and escalated
-- to Standard has two rows, each with its own tokens and cost; the request row
-- above keeps the total, so request-level reports are unchanged.
create table if not exists public.volt_ai_model_usage (
  id              bigint generated always as identity primary key,
  request_id      bigint not null references public.volt_ai_request_log (id) on delete cascade,
  created_at      timestamptz not null default now(),
  user_id         uuid,
  feature         text not null,
  model           text not null,
  tier            text,            -- 'lite' | 'standard' | 'pro' | 'other'
  calls           integer not null default 0,
  input_tokens    integer not null default 0,
  output_tokens   integer not null default 0,
  thinking_tokens integer not null default 0,
  cached_tokens   integer not null default 0,
  cost_usd        numeric(12, 6) not null default 0
);
create index if not exists volt_ai_model_usage_request_idx on public.volt_ai_model_usage (request_id);
create index if not exists volt_ai_model_usage_time_idx on public.volt_ai_model_usage (created_at desc);

-- ---------------------------------------------------------------- daily rollup
create table if not exists public.volt_ai_spend (
  day        date not null,
  feature    text not null,
  requests   integer not null default 0,
  failures   integer not null default 0,
  escalations integer not null default 0,
  cost_usd   numeric(12, 6) not null default 0,
  primary key (day, feature)
);

-- ---------------------------------------------------------------- holds
-- A hold reserves the estimated cost of a request that is in flight, so many
-- simultaneous requests cannot all pass a limit that only counts finished
-- spend. Holds are deleted when the request is recorded (same transaction as
-- the spend), or after 10 minutes if a request crashed.
create table if not exists public.volt_ai_holds (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null,
  feature    text not null,
  amount_usd numeric(12, 6) not null check (amount_usd >= 0),
  created_at timestamptz not null default now()
);
create index if not exists volt_ai_holds_created_idx on public.volt_ai_holds (created_at);

-- ---------------------------------------------------------------- budget
-- One row. Edit it from the dashboard to change limits without a redeploy.
create table if not exists public.volt_ai_budget (
  id                 integer primary key default 1 check (id = 1),
  enabled            boolean not null default true,
  daily_limit_usd    numeric(10, 2) not null default 10,
  monthly_limit_usd  numeric(10, 2) not null default 150,
  warn_ratio         numeric(3, 2) not null default 0.80
                     check (warn_ratio > 0 and warn_ratio <= 1),
  -- Optional cap per user per day (0 = off). Off by default: the existing
  -- per-user request limits stay the entitlement.
  per_user_daily_usd numeric(10, 4) not null default 0,
  constraint volt_ai_budget_nonneg check (
    daily_limit_usd >= 0 and monthly_limit_usd >= 0 and per_user_daily_usd >= 0
  )
);
insert into public.volt_ai_budget (id) values (1) on conflict (id) do nothing;

-- ---------------------------------------------------------------- alerts
create table if not exists public.volt_ai_alerts (
  id         bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  level      text not null check (level in ('warn', 'limit')),
  period     text not null check (period in ('day', 'month')),
  period_key text not null,          -- '2026-12-14' or '2026-12'
  spent_usd  numeric(12, 4) not null,
  limit_usd  numeric(10, 2) not null,
  unique (level, period, period_key)
);

alter table public.volt_ai_request_log enable row level security;
alter table public.volt_ai_spend       enable row level security;
alter table public.volt_ai_budget      enable row level security;
alter table public.volt_ai_alerts      enable row level security;
alter table public.volt_ai_holds       enable row level security;
alter table public.volt_ai_model_usage enable row level security;

-- Supabase grants table privileges to anon/authenticated by default; RLS then
-- decides. Remove everything first, then give back only what is needed:
-- the owner may READ usage and READ/UPDATE the budget. Nobody else, and nobody
-- at all may insert/update/delete usage rows (only the service role, which the
-- Edge Functions use, can).
revoke all on public.volt_ai_request_log, public.volt_ai_spend,
              public.volt_ai_budget, public.volt_ai_alerts, public.volt_ai_holds,
              public.volt_ai_model_usage
  from anon, authenticated;
grant select on public.volt_ai_request_log, public.volt_ai_spend,
                public.volt_ai_alerts, public.volt_ai_budget,
                public.volt_ai_model_usage to authenticated;
grant update (enabled, daily_limit_usd, monthly_limit_usd, warn_ratio, per_user_daily_usd)
  on public.volt_ai_budget to authenticated;
-- volt_ai_holds: no policy, no grant => unreachable except by the service role.

drop policy if exists "owner reads ai log" on public.volt_ai_request_log;
create policy "owner reads ai log" on public.volt_ai_request_log
  for select to authenticated using (public.is_owner());
drop policy if exists "owner reads ai model usage" on public.volt_ai_model_usage;
create policy "owner reads ai model usage" on public.volt_ai_model_usage
  for select to authenticated using (public.is_owner());
drop policy if exists "owner reads ai spend" on public.volt_ai_spend;
create policy "owner reads ai spend" on public.volt_ai_spend
  for select to authenticated using (public.is_owner());
drop policy if exists "owner reads ai alerts" on public.volt_ai_alerts;
create policy "owner reads ai alerts" on public.volt_ai_alerts
  for select to authenticated using (public.is_owner());
drop policy if exists "owner reads ai budget" on public.volt_ai_budget;
create policy "owner reads ai budget" on public.volt_ai_budget
  for select to authenticated using (public.is_owner());
drop policy if exists "owner edits ai budget" on public.volt_ai_budget;
create policy "owner edits ai budget" on public.volt_ai_budget
  for update to authenticated
  using (public.is_owner()) with check (public.is_owner());

-- ---------------------------------------------------------------- record one request
drop function if exists public.volt_ai_record(uuid, text, text, text, text, integer, integer, integer, integer, numeric, integer, boolean, text, boolean, text, integer);
drop function if exists public.volt_ai_record(uuid, text, text, text, text, integer, integer, integer, integer, numeric, integer, boolean, text, boolean, text, integer, boolean, text, uuid);
create or replace function public.volt_ai_record(
  p_user       uuid,
  p_feature    text,
  p_tier       text,
  p_complexity text,
  p_model      text,
  p_input      integer,
  p_output     integer,
  p_thinking   integer,
  p_cached     integer,
  p_cost       numeric,
  p_calls      integer,
  p_success    boolean,
  p_error      text,
  p_escalated  boolean,
  p_reason     text,
  p_latency    integer,
  p_fell_back  boolean default false,
  p_requested  text default null,
  p_hold       uuid default null,
  p_models     jsonb default '[]'::jsonb  -- [{model,tier,calls,input,output,thinking,cached,cost}]
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_req bigint;
begin
  insert into public.volt_ai_request_log (
    user_id, feature, tier, complexity, model, input_tokens, output_tokens,
    thinking_tokens, cached_tokens, cost_usd, calls, success, error_kind,
    escalated, escalation_reason, latency_ms, fell_back, requested_model
  ) values (
    p_user, p_feature, p_tier, p_complexity, p_model, greatest(p_input, 0),
    greatest(p_output, 0), greatest(p_thinking, 0), greatest(p_cached, 0),
    greatest(p_cost, 0), greatest(p_calls, 0), p_success, p_error, p_escalated,
    left(p_reason, 200), p_latency, coalesce(p_fell_back, false), p_requested
  ) returning id into v_req;

  -- Per-model breakdown (tokens and cost per model, same transaction).
  if jsonb_typeof(p_models) = 'array' then
    insert into public.volt_ai_model_usage
      (request_id, user_id, feature, model, tier, calls, input_tokens,
       output_tokens, thinking_tokens, cached_tokens, cost_usd)
    select v_req, p_user, p_feature,
           left(coalesce(m->>'model', 'unknown'), 100), left(m->>'tier', 20),
           greatest(coalesce((m->>'calls')::integer, 0), 0),
           greatest(coalesce((m->>'input')::integer, 0), 0),
           greatest(coalesce((m->>'output')::integer, 0), 0),
           greatest(coalesce((m->>'thinking')::integer, 0), 0),
           greatest(coalesce((m->>'cached')::integer, 0), 0),
           greatest(coalesce((m->>'cost')::numeric, 0), 0)
    from jsonb_array_elements(p_models) as m;
  end if;
  -- Release the hold in the same transaction that books the real spend, so
  -- there is no moment where the cost is counted twice or not at all.
  if p_hold is not null then
    delete from public.volt_ai_holds where id = p_hold;
  end if;

  insert into public.volt_ai_spend as s
    (day, feature, requests, failures, escalations, cost_usd)
  values (
    (now() at time zone 'utc')::date, p_feature, 1,
    case when p_success then 0 else 1 end,
    case when p_escalated then 1 else 0 end,
    greatest(p_cost, 0)
  )
  on conflict (day, feature) do update set
    requests    = s.requests + 1,
    failures    = s.failures + excluded.failures,
    escalations = s.escalations + excluded.escalations,
    cost_usd    = s.cost_usd + excluded.cost_usd;
end;
$$;

-- ---------------------------------------------------------------- budget status
create or replace function public.volt_ai_budget_status(p_user uuid default null)
returns table (
  enabled            boolean,
  day_spent          numeric,
  month_spent        numeric,
  daily_limit        numeric,
  monthly_limit      numeric,
  warn_ratio         numeric,
  user_day_spent     numeric,
  per_user_daily_usd numeric
)
language sql
stable
security definer
set search_path = ''
as $$
  select
    b.enabled,
    coalesce((select sum(s.cost_usd) from public.volt_ai_spend s
              where s.day = (now() at time zone 'utc')::date), 0),
    coalesce((select sum(s.cost_usd) from public.volt_ai_spend s
              where s.day >= date_trunc('month', now() at time zone 'utc')::date), 0),
    b.daily_limit_usd,
    b.monthly_limit_usd,
    b.warn_ratio,
    case when p_user is null then 0 else coalesce((
      select sum(l.cost_usd) from public.volt_ai_request_log l
      where l.user_id = p_user
        and l.created_at >= date_trunc('day', now() at time zone 'utc') at time zone 'utc'
    ), 0) end,
    b.per_user_daily_usd
  from public.volt_ai_budget b
  where b.id = 1;
$$;

-- ---------------------------------------------------------------- reserve
-- Atomic admission check. A global advisory lock serialises concurrent calls,
-- so two requests can never both see "room for one more" and both go ahead.
-- Counts: finished spend + holds of requests still running + this estimate.
create or replace function public.volt_ai_reserve(
  p_user     uuid,
  p_feature  text,
  p_estimate numeric
)
returns table (
  ok            boolean,
  scope         text,     -- 'day' | 'month' | 'user' | 'config' when denied
  hold_id       uuid,
  day_spent     numeric,  -- finished spend + running holds
  month_spent   numeric,
  daily_limit   numeric,
  monthly_limit numeric,
  warn_ratio    numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  b          public.volt_ai_budget%rowtype;
  v_day      numeric;
  v_month    numeric;
  v_held     numeric;
  v_user     numeric;
  v_user_held numeric;
  v_est      numeric := greatest(coalesce(p_estimate, 0), 0);
  v_scope    text;
  v_hold     uuid;
begin
  perform pg_advisory_xact_lock(hashtext('volt_ai_budget'));

  delete from public.volt_ai_holds where created_at < now() - interval '10 minutes';

  select * into b from public.volt_ai_budget where id = 1;
  if not found then
    -- Missing budget row = broken configuration: refuse (fail closed).
    return query select false, 'config'::text, null::uuid, 0::numeric, 0::numeric,
                        0::numeric, 0::numeric, 0.8::numeric;
    return;
  end if;
  if not b.enabled then
    -- The owner switched limits off on purpose: admit, with no hold.
    return query select true, null::text, null::uuid, 0::numeric, 0::numeric,
                        0::numeric, 0::numeric, 0.8::numeric;
    return;
  end if;

  select coalesce(sum(s.cost_usd), 0) into v_day from public.volt_ai_spend s
   where s.day = (now() at time zone 'utc')::date;
  select coalesce(sum(s.cost_usd), 0) into v_month from public.volt_ai_spend s
   where s.day >= date_trunc('month', now() at time zone 'utc')::date;
  select coalesce(sum(h.amount_usd), 0) into v_held from public.volt_ai_holds h;
  select coalesce(sum(h.amount_usd), 0) into v_user_held from public.volt_ai_holds h
   where h.user_id = p_user;
  select coalesce(sum(l.cost_usd), 0) into v_user from public.volt_ai_request_log l
   where l.user_id = p_user
     and l.created_at >= date_trunc('day', now() at time zone 'utc') at time zone 'utc';

  if b.daily_limit_usd > 0 and v_day + v_held + v_est > b.daily_limit_usd then
    v_scope := 'day';
  elsif b.monthly_limit_usd > 0 and v_month + v_held + v_est > b.monthly_limit_usd then
    v_scope := 'month';
  elsif b.per_user_daily_usd > 0 and v_user + v_user_held + v_est > b.per_user_daily_usd then
    v_scope := 'user';
  end if;

  if v_scope is null then
    insert into public.volt_ai_holds (user_id, feature, amount_usd)
    values (p_user, p_feature, v_est)
    returning id into v_hold;
  end if;

  return query select v_scope is null, v_scope, v_hold,
                      v_day + v_held, v_month + v_held,
                      b.daily_limit_usd, b.monthly_limit_usd, b.warn_ratio;
end;
$$;

-- Raises an existing hold to [p_total] (never lowers it). Used before each
-- further Gemini call of the same request (repair, escalation, second opinion),
-- so the reservation follows what the request could really cost. Same lock and
-- same limit checks as volt_ai_reserve; the hold's own current amount is not
-- counted twice.
create or replace function public.volt_ai_topup(p_hold uuid, p_total numeric)
returns table (ok boolean, scope text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  b        public.volt_ai_budget%rowtype;
  h        public.volt_ai_holds%rowtype;
  v_day    numeric;
  v_month  numeric;
  v_held   numeric;
  v_user   numeric;
  v_uheld  numeric;
  v_delta  numeric;
  v_scope  text;
begin
  perform pg_advisory_xact_lock(hashtext('volt_ai_budget'));

  select * into b from public.volt_ai_budget where id = 1;
  if not found then return query select false, 'config'::text; return; end if;
  if not b.enabled then return query select true, null::text; return; end if;

  select * into h from public.volt_ai_holds where id = p_hold;
  if not found then
    -- The hold expired or never existed: refuse rather than spend unreserved.
    return query select false, 'hold'::text;
    return;
  end if;

  v_delta := greatest(coalesce(p_total, 0) - h.amount_usd, 0);
  if v_delta = 0 then return query select true, null::text; return; end if;

  select coalesce(sum(s.cost_usd), 0) into v_day from public.volt_ai_spend s
   where s.day = (now() at time zone 'utc')::date;
  select coalesce(sum(s.cost_usd), 0) into v_month from public.volt_ai_spend s
   where s.day >= date_trunc('month', now() at time zone 'utc')::date;
  select coalesce(sum(x.amount_usd), 0) into v_held from public.volt_ai_holds x;
  select coalesce(sum(x.amount_usd), 0) into v_uheld from public.volt_ai_holds x
   where x.user_id = h.user_id;
  select coalesce(sum(l.cost_usd), 0) into v_user from public.volt_ai_request_log l
   where l.user_id = h.user_id
     and l.created_at >= date_trunc('day', now() at time zone 'utc') at time zone 'utc';

  if b.daily_limit_usd > 0 and v_day + v_held + v_delta > b.daily_limit_usd then
    v_scope := 'day';
  elsif b.monthly_limit_usd > 0 and v_month + v_held + v_delta > b.monthly_limit_usd then
    v_scope := 'month';
  elsif b.per_user_daily_usd > 0 and v_user + v_uheld + v_delta > b.per_user_daily_usd then
    v_scope := 'user';
  end if;

  if v_scope is null then
    update public.volt_ai_holds set amount_usd = amount_usd + v_delta where id = p_hold;
  end if;
  return query select v_scope is null, v_scope;
end;
$$;

create or replace function public.volt_ai_release(p_hold uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  delete from public.volt_ai_holds where id = p_hold;
$$;

-- Records a threshold crossing once; true only the first time.
create or replace function public.volt_ai_raise_alert(
  p_level text, p_period text, p_key text, p_spent numeric, p_limit numeric
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id bigint;
begin
  insert into public.volt_ai_alerts (level, period, period_key, spent_usd, limit_usd)
  values (p_level, p_period, p_key, p_spent, p_limit)
  on conflict (level, period, period_key) do nothing
  returning id into v_id;
  return v_id is not null;
end;
$$;

revoke execute on function
  public.volt_ai_record(uuid, text, text, text, text, integer, integer, integer, integer, numeric, integer, boolean, text, boolean, text, integer, boolean, text, uuid, jsonb),
  public.volt_ai_reserve(uuid, text, numeric),
  public.volt_ai_topup(uuid, numeric),
  public.volt_ai_release(uuid),
  public.volt_ai_budget_status(uuid),
  public.volt_ai_raise_alert(text, text, text, numeric, numeric)
  from public, anon, authenticated;
grant execute on function
  public.volt_ai_record(uuid, text, text, text, text, integer, integer, integer, integer, numeric, integer, boolean, text, boolean, text, integer, boolean, text, uuid, jsonb),
  public.volt_ai_reserve(uuid, text, numeric),
  public.volt_ai_topup(uuid, numeric),
  public.volt_ai_release(uuid),
  public.volt_ai_budget_status(uuid),
  public.volt_ai_raise_alert(text, text, text, numeric, numeric)
  to service_role;

-- ---------------------------------------------------------------- reporting view
-- Last 30 days by feature / tier / model (run from the SQL editor).
drop view if exists public.volt_ai_cost_summary;
create view public.volt_ai_cost_summary
with (security_invoker = true) as
select
  feature,
  coalesce(tier, '-')  as tier,
  coalesce(model, '-') as model,
  count(*)                                     as requests,
  count(*) filter (where not success)          as failures,
  count(*) filter (where escalated)            as escalated,
  count(*) filter (where fell_back)            as fell_back,
  sum(input_tokens)                            as input_tokens,
  sum(output_tokens)                           as output_tokens,
  sum(thinking_tokens)                         as thinking_tokens,
  round(sum(cost_usd), 4)                      as cost_usd,
  round(sum(cost_usd) / nullif(count(*), 0) * 1000, 3) as usd_per_1000_requests
from public.volt_ai_request_log
where created_at > now() - interval '30 days'
group by 1, 2, 3
order by cost_usd desc;

-- Per-model view: requests that touched each model, its own tokens and cost,
-- plus how many of its requests were escalated / fell back.
drop view if exists public.volt_ai_model_summary;
create view public.volt_ai_model_summary
with (security_invoker = true) as
select
  u.feature,
  u.model,
  coalesce(u.tier, '-')                         as tier,
  count(distinct u.request_id)                  as requests,
  sum(u.calls)                                  as billed_calls,
  count(distinct u.request_id) filter (where r.escalated) as in_escalated_requests,
  count(distinct u.request_id) filter (where r.fell_back) as in_fallback_requests,
  sum(u.input_tokens)                           as input_tokens,
  sum(u.output_tokens)                          as output_tokens,
  sum(u.thinking_tokens)                        as thinking_tokens,
  sum(u.cached_tokens)                          as cached_tokens,
  round(sum(u.cost_usd), 4)                     as cost_usd
from public.volt_ai_model_usage u
join public.volt_ai_request_log r on r.id = u.request_id
where u.created_at > now() - interval '30 days'
group by 1, 2, 3
order by cost_usd desc;

-- Routing outcomes per feature: handled by Lite / Standard, escalations,
-- fallbacks and the total cost per request (request-level, all models).
drop view if exists public.volt_ai_routing_summary;
create view public.volt_ai_routing_summary
with (security_invoker = true) as
select
  feature,
  count(*)                                              as requests,
  count(*) filter (where tier = 'lite' and not escalated)     as handled_by_lite,
  count(*) filter (where tier = 'standard' and not escalated) as handled_by_standard,
  count(*) filter (where escalated)                     as escalated,
  count(*) filter (where fell_back)                     as used_fallback_model,
  count(*) filter (where not success)                   as failed,
  round(sum(cost_usd), 4)                               as total_cost_usd,
  round(avg(cost_usd), 6)                               as avg_cost_per_request_usd
from public.volt_ai_request_log
where created_at > now() - interval '30 days'
group by 1;

revoke all on public.volt_ai_model_summary, public.volt_ai_routing_summary from anon, authenticated;
grant select on public.volt_ai_model_summary, public.volt_ai_routing_summary to authenticated;

revoke all on public.volt_ai_cost_summary from anon, authenticated;
grant select on public.volt_ai_cost_summary to authenticated; -- RLS: only the owner sees rows

-- Housekeeping: keep 90 days of per-request rows (the daily rollup stays).
create or replace function public.volt_ai_log_cleanup()
returns void
language sql
security definer
set search_path = ''
as $$
  delete from public.volt_ai_request_log where created_at < now() - interval '90 days';
$$;
revoke execute on function public.volt_ai_log_cleanup() from public, anon, authenticated;
grant  execute on function public.volt_ai_log_cleanup() to service_role;
