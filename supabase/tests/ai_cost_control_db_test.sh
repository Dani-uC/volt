#!/usr/bin/env bash
# DATABASE tests for supabase/volt_ai_cost_control.sql, run against a THROWAWAY
# local Postgres (never your Supabase project). It builds stand-ins for the
# Supabase pieces the migration relies on (roles, auth.uid(), auth.users,
# is_owner(), volt_ai_consume), applies the real migration, then checks
# permissions, limits and concurrency.
#
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres bash supabase/tests/ai_cost_control_db_test.sh
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
DB=ai_cost_test
P="psql -v ON_ERROR_STOP=1 -q -X -A -t"
fail=0
ok()   { echo "PASS  $1"; }
bad()  { echo "FAIL  $1  (got: $2)"; fail=1; }
expect() { # name expected actual
  if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$3 (expected $2)"; fi
}
q() { $P -d $DB -c "$1" 2>&1 | tr -d '\r'; }
as() { # role, uid, sql
  $P -d $DB -c "set role $1; select set_config('request.jwt.claim.sub','$2',false); select set_config('app.owner','$OWNER',false); $3" 2>&1 | tail -n +3 | tr -d '\r'
}

$P -d postgres -c "drop database if exists $DB" -c "create database $DB" >/dev/null
$P -d $DB >/dev/null <<'SQL'
do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
end $$;
create schema auth;
create table auth.users (id uuid primary key default gen_random_uuid());
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
grant usage on schema public, auth to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
create function public.is_owner() returns boolean language sql stable as $$ select auth.uid() is not null and auth.uid()::text = current_setting('app.owner', true) $$;
SQL
# the real existing quota objects (volt_ai_usage / volt_ai_consume)
start=$(grep -n "create table if not exists public.volt_ai_usage" "$HERE/ai_moderation_and_assistant.sql" | head -1 | cut -d: -f1)
end=$(grep -n "function public.volt_ai_usage_cleanup" "$HERE/ai_moderation_and_assistant.sql" | head -1 | cut -d: -f1)
sed -n "${start},$((end+12))p" "$HERE/ai_moderation_and_assistant.sql" | $P -d $DB >/dev/null 2>&1 || { echo "quota stand-in failed"; exit 1; }
$P -d $DB -f "$HERE/volt_ai_cost_control.sql" >/dev/null 2>&1 || { echo "migration failed"; exit 1; }
$P -d $DB -f "$HERE/volt_ai_cost_control.sql" >/dev/null 2>&1 && ok "migration is re-runnable" || bad "migration is re-runnable" "error"

OWNER=$(q "insert into auth.users default values returning id" | head -1)
USER1=$(q "insert into auth.users default values returning id" | head -1)
USER2=$(q "insert into auth.users default values returning id" | head -1)

# ---------------------------------------------------------- permissions
r=$(as authenticated "$USER1" "select count(*) from public.volt_ai_request_log;")
expect "regular user sees no usage rows" "0" "$r"
r=$(as authenticated "$USER1" "insert into public.volt_ai_request_log(feature,success) values ('assistant',true);" | grep -c "permission denied")
expect "regular user cannot insert usage rows" "1" "$r"
r=$(as authenticated "$USER1" "update public.volt_ai_budget set daily_limit_usd = 99999 returning 1;" | tail -1)
expect "regular user cannot change the budget (no rows updated)" "" "$r"
r=$(q "select daily_limit_usd from public.volt_ai_budget")
expect "...and the limit is unchanged" "10.00" "$r"
r=$(as authenticated "$USER1" "select count(*) from public.volt_ai_budget;")
expect "regular user cannot even read the budget" "0" "$r"
r=$(as authenticated "$USER1" "select public.volt_ai_reserve('$USER1','assistant',0);" | grep -c "permission denied")
expect "regular user cannot call volt_ai_reserve" "1" "$r"
r=$(as authenticated "$USER1" "select public.volt_ai_record('$USER1','assistant','lite','low','m',1,1,0,0,0,1,true,null,false,null,1);" | grep -c "permission denied")
expect "regular user cannot call volt_ai_record" "1" "$r"
r=$(as anon "" "select count(*) from public.volt_ai_spend;" | grep -c "permission denied")
expect "anonymous is denied" "1" "$r"
r=$(as authenticated "$USER1" "select count(*) from public.volt_ai_holds;" | grep -c "permission denied")
expect "holds table is unreachable for users" "1" "$r"
r=$(as authenticated "$OWNER" "update public.volt_ai_budget set daily_limit_usd = 12 where id = 1; select daily_limit_usd from public.volt_ai_budget;" | tail -1)
expect "owner can change the budget" "12.00" "$r"
r=$(as authenticated "$OWNER" "update public.volt_ai_budget set daily_limit_usd = -1;" | grep -c "violates check")
expect "negative limits are rejected" "1" "$r"
r=$(as authenticated "$OWNER" "insert into public.volt_ai_request_log(feature,success) values ('assistant',true);" | grep -c "permission denied")
expect "even the owner cannot forge usage rows" "1" "$r"
q "update public.volt_ai_budget set daily_limit_usd = 12" >/dev/null   # reset (superuser)

# ---------------------------------------------------------- limits
q "update public.volt_ai_budget set daily_limit_usd=1.00, monthly_limit_usd=100, per_user_daily_usd=0, enabled=true" >/dev/null
q "truncate public.volt_ai_holds, public.volt_ai_spend, public.volt_ai_request_log" >/dev/null
res() { $P -d $DB -c "select (case when ok then 't' else 'f' end)||'|'||coalesce(scope,'')||'|'||coalesce(hold_id::text,'') from public.volt_ai_reserve('$1','assistant',$2)" | tr -d '\r'; }
h1=$(res $USER1 0.4); h2=$(res $USER1 0.4); h3=$(res $USER2 0.4)
expect "first two reservations fit under the daily limit" "t|t" "${h1%%|*}|${h2%%|*}"
expect "third reservation is refused by the daily limit" "f|day|" "$h3"
HOLD1=${h1##*|}
q "select public.volt_ai_release('$HOLD1')" >/dev/null
h4=$(res $USER2 0.4)
expect "releasing a hold frees room" "t" "${h4%%|*}"
# recording books real spend AND removes the hold atomically
HOLD2=${h2##*|}
q "select public.volt_ai_record('$USER1','assistant','standard','medium','gemini-3.8-flash',1000,200,300,0,0.30,1,true,null,false,null,500,false,'gemini-3.8-flash','$HOLD2')" >/dev/null
r=$(q "select count(*) from public.volt_ai_holds where id='$HOLD2'")
expect "record() releases its hold" "0" "$r"
r=$(q "select cost_usd from public.volt_ai_spend")
expect "record() adds the spend to the daily rollup" "0.300000" "$r"
r=$(q "select thinking_tokens from public.volt_ai_request_log")
expect "thinking tokens are stored" "300" "$r"
# spend 0.30 + hold(h4) 0.40 = 0.70 ; a 0.4 request must now fail, a 0.3 one fits
h5=$(res $USER1 0.4); h6=$(res $USER1 0.3)
r5="${h5%%|*}|$(echo $h5 | cut -d'|' -f2)"; expect "over-limit with spend+hold is refused" "f|day" "$r5"
expect "an estimate that still fits is admitted" "t" "${h6%%|*}"
# monthly limit
q "truncate public.volt_ai_holds; update public.volt_ai_budget set daily_limit_usd=100, monthly_limit_usd=0.5" >/dev/null
r=$(res $USER1 0.3 | cut -d'|' -f2); r2=$(res $USER1 0.3 | cut -d'|' -f2)
expect "monthly limit is enforced" "month" "$r2"
# per-user limit
q "truncate public.volt_ai_holds; update public.volt_ai_budget set monthly_limit_usd=1000, per_user_daily_usd=0.5" >/dev/null
USER3=$(q "insert into auth.users default values returning id" | head -1)
a=$(res $USER3 0.4 | cut -d'|' -f1); b=$(res $USER3 0.4 | cut -d'|' -f2); c=$(res $USER2 0.4 | cut -d'|' -f1)
expect "per-user cap refuses the same user's second request" "t|user|t" "$a|$b|$c"
# disabled switch
q "truncate public.volt_ai_holds; update public.volt_ai_budget set enabled=false, daily_limit_usd=0.01" >/dev/null
expect "limits can be switched off" "t" "$(res $USER1 5 | cut -d'|' -f1)"
# stale holds expire
q "update public.volt_ai_budget set enabled=true, daily_limit_usd=1.0, per_user_daily_usd=0; truncate public.volt_ai_holds; truncate public.volt_ai_spend;
   insert into public.volt_ai_holds(user_id,feature,amount_usd,created_at) values ('$USER1','assistant',0.9, now() - interval '11 minutes')" >/dev/null
expect "a crashed request's hold expires after 10 minutes" "t" "$(res $USER1 0.5 | cut -d'|' -f1)"

# ---------------------------------------------------------- concurrency
q "truncate public.volt_ai_holds, public.volt_ai_spend; update public.volt_ai_budget set enabled=true, daily_limit_usd=1.00, monthly_limit_usd=1000, per_user_daily_usd=0" >/dev/null
tmp=$(mktemp -d)
for i in $(seq 1 40); do
  ( $P -d $DB -c "select ok from public.volt_ai_reserve('$USER1','assistant',0.1)" > $tmp/$i ) &
done
wait
granted=$(cat $tmp/* | grep -c '^t$'); denied=$(cat $tmp/* | grep -c '^f$')
expect "40 simultaneous requests, limit fits 10: exactly 10 admitted" "10" "$granted"
expect "...and the other 30 refused" "30" "$denied"
rm -rf $tmp

# ---------------------------------------------------------- alerts / cleanup
a=$(q "select public.volt_ai_raise_alert('warn','day','2026-12-14',8.5,10)"); b=$(q "select public.volt_ai_raise_alert('warn','day','2026-12-14',8.9,10)")
expect "an alert is raised once per level/period" "t|f" "$a|$b"

# ---------------------------------------------------------- reporting view
q "truncate public.volt_ai_request_log cascade" >/dev/null
q "select public.volt_ai_record('$USER1','assistant','lite','low','gemini-3.5-flash-lite',1000,100,0,0,0.0005,1,true,null,false,null,100,false,'gemini-3.5-flash-lite',null)" >/dev/null
r=$(as authenticated "$USER1" "select count(*) from public.volt_ai_cost_summary;" | tail -1)
expect "regular users see nothing in the cost summary view" "0" "$r"
r=$(as authenticated "$OWNER" "select count(*) from public.volt_ai_cost_summary;" | tail -1)
expect "the owner sees the cost summary" "1" "$r"

# ---------------------------------------------------------- missing budget row => fail closed
q "truncate public.volt_ai_holds, public.volt_ai_spend; delete from public.volt_ai_budget" >/dev/null
expect "missing budget row refuses (fail closed)" "f|config|" "$(res $USER1 0.01)"
q "insert into public.volt_ai_budget(id) values (1)" >/dev/null

# ---------------------------------------------------------- progressive top-up
q "truncate public.volt_ai_holds, public.volt_ai_spend, public.volt_ai_request_log cascade; update public.volt_ai_budget set enabled=true, daily_limit_usd=1.00, monthly_limit_usd=1000, per_user_daily_usd=0" >/dev/null
H=$(q "select hold_id from public.volt_ai_reserve('$USER1','assistant',0.2)")
topup() { $P -d $DB -c "select (case when ok then 't' else 'f' end)||'|'||coalesce(scope,'') from public.volt_ai_topup('$H',$1)" | tr -d '\r'; }
expect "top-up within the limit is granted" "t|" "$(topup 0.6)"
expect "hold now carries the raised amount" "0.600000" "$(q "select amount_usd from public.volt_ai_holds where id='$H'")"
expect "top-up beyond the daily limit is refused" "f|day" "$(topup 1.5)"
expect "refused top-up leaves the hold unchanged" "0.600000" "$(q "select amount_usd from public.volt_ai_holds where id='$H'")"
expect "top-up never lowers a hold" "t|" "$(topup 0.1)"
expect "...amount stays" "0.600000" "$(q "select amount_usd from public.volt_ai_holds where id='$H'")"
expect "another user's reservation sees the raised hold" "f|day|" "$(res $USER2 0.5)"
q "delete from public.volt_ai_holds where id='$H'" >/dev/null
expect "top-up on a vanished hold is refused (no unreserved spend)" "f|hold" "$(topup 0.7)"
r=$(as authenticated "$USER1" "select public.volt_ai_topup('$H', 0.1);" | grep -c "permission denied")
expect "users cannot call volt_ai_topup" "1" "$r"

# two concurrent top-ups on two holds: only what fits is granted
q "truncate public.volt_ai_holds" >/dev/null
HA=$(q "select hold_id from public.volt_ai_reserve('$USER1','assistant',0.1)")
HB=$(q "select hold_id from public.volt_ai_reserve('$USER2','assistant',0.1)")
tmp=$(mktemp -d)
( $P -d $DB -c "select ok from public.volt_ai_topup('$HA',0.7)" > $tmp/a ) &
( $P -d $DB -c "select ok from public.volt_ai_topup('$HB',0.7)" > $tmp/b ) &
wait
expect "two simultaneous top-ups that cannot both fit: exactly one wins" "1" "$(cat $tmp/a $tmp/b | grep -c '^t$')"
rm -rf $tmp

# ---------------------------------------------------------- per-model usage
q "truncate public.volt_ai_request_log cascade; truncate public.volt_ai_spend" >/dev/null
q "select public.volt_ai_record('$USER1','assistant','standard','medium','gemini-3.8-flash',3000,200,500,0,0.02,3,true,null,true,'lite answer too weak',900,false,'gemini-3.5-flash-lite',null,
  '[{\"model\":\"gemini-3.5-flash-lite\",\"tier\":\"lite\",\"calls\":1,\"input\":1000,\"output\":50,\"thinking\":0,\"cached\":0,\"cost\":0.0004},
    {\"model\":\"gemini-3.8-flash\",\"tier\":\"standard\",\"calls\":2,\"input\":2000,\"output\":150,\"thinking\":500,\"cached\":0,\"cost\":0.0196}]'::jsonb)" >/dev/null
expect "one request row with the TOTAL cost" "0.020000" "$(q "select cost_usd from public.volt_ai_request_log")"
expect "two model rows for that request" "2" "$(q "select count(*) from public.volt_ai_model_usage")"
expect "model rows add up to the request total" "t" "$(q "select (select sum(cost_usd) from public.volt_ai_model_usage) = (select cost_usd from public.volt_ai_request_log)")"
expect "Lite and Standard are separated" "gemini-3.5-flash-lite|0.000400" "$(q "select model||'|'||cost_usd from public.volt_ai_model_usage where tier='lite'")"
q "select public.volt_ai_record('$USER1','assistant','lite','low','gemini-3.5-flash-lite',500,40,0,0,0.0002,1,true,null,false,null,100,false,'gemini-3.5-flash-lite',null,'[]'::jsonb)" >/dev/null
expect "a request with no model rows is still logged" "2" "$(q "select count(*) from public.volt_ai_request_log")"
expect "malformed model payload does not break logging" "ok" "$(q "select public.volt_ai_record('$USER1','assistant','lite','low','m',1,1,0,0,0.0001,1,true,null,false,null,1,false,null,null,'{\"not\":\"array\"}'::jsonb)" >/dev/null && echo ok)"
r=$(as authenticated "$USER1" "select count(*) from public.volt_ai_model_usage;" | tail -1)
expect "users cannot read per-model usage" "0" "$r"
r=$(as authenticated "$OWNER" "select count(*) from public.volt_ai_model_usage;" | tail -1)
expect "the owner can read per-model usage" "2" "$r"
r=$(as authenticated "$USER1" "insert into public.volt_ai_model_usage(request_id,feature,model) values (1,'assistant','x');" | grep -c "permission denied")
expect "users cannot write per-model usage" "1" "$r"
expect "model summary: Standard row" "gemini-3.8-flash|1|1" "$(as authenticated "$OWNER" "select model||'|'||requests||'|'||in_escalated_requests from public.volt_ai_model_summary where tier='standard';" | tail -1)"
expect "routing summary counts escalations" "1" "$(as authenticated "$OWNER" "select escalated from public.volt_ai_routing_summary where feature='assistant';" | tail -1)"

# ---------------------------------------------------------- preflight (missing prerequisites)
DB2=ai_cost_preflight
$P -d postgres -c "drop database if exists $DB2" -c "create database $DB2" >/dev/null
out=$($P -d $DB2 -c "create schema auth; create table auth.users(id uuid primary key);" -f "$HERE/volt_ai_cost_control.sql" 2>&1)
echo "$out" | grep -q "missing prerequisites" && ok "migration stops with a clear message when prerequisites are missing" || bad "preflight" "$out"
echo "$out" | grep -q "is_owner" && ok "...and names the missing pieces" || bad "preflight names" "$out"
$P -d postgres -c "drop database $DB2" >/dev/null

# ---------------------------------------------------------- volt_posts lockdown
$P -d $DB >/dev/null <<'SQL'
create table public.volt_posts (id bigint generated always as identity primary key, author_id uuid, title text, body text,
  moderation_status text not null default 'published', upvotes_count int not null default 0);
alter table public.volt_posts enable row level security;
create policy "read own posts" on public.volt_posts for select to authenticated using (author_id = auth.uid());
create policy "enrolled users create posts" on public.volt_posts for insert to authenticated with check (author_id = auth.uid());
create policy "author deletes post" on public.volt_posts for delete to authenticated using (author_id = auth.uid());
create table public.volt_post_votes (post_id bigint);
create function public.vp_count() returns trigger language plpgsql security definer set search_path='' as $$ begin update public.volt_posts set upvotes_count = upvotes_count + 1 where id = new.post_id; return new; end $$;
create trigger vp_count_trg after insert on public.volt_post_votes for each row execute function public.vp_count();
SQL
as authenticated "$USER1" "insert into public.volt_posts(author_id,title) values ('$USER1','before');" >/dev/null 2>&1
expect "BEFORE lockdown a client can insert directly (the hole)" "1" "$(q "select count(*) from public.volt_posts")"
$P -d $DB -f "$HERE/volt_posts_lockdown.sql" >/dev/null 2>&1 && ok "lockdown applies" || bad "lockdown applies" "error"
$P -d $DB -f "$HERE/volt_posts_lockdown.sql" >/dev/null 2>&1 && ok "lockdown is re-runnable" || bad "lockdown re-run" "error"
r=$(as authenticated "$USER1" "insert into public.volt_posts(author_id,title) values ('$USER1','x');" | grep -c "permission denied")
expect "authenticated client cannot insert a post" "1" "$r"
r=$(as anon "" "insert into public.volt_posts(title) values ('x');" | grep -c "permission denied")
expect "anonymous cannot insert a post" "1" "$r"
# even if the old permissive policy and grant are restored, the restrictive policy still blocks
$P -d $DB -c "create policy \"enrolled users create posts\" on public.volt_posts for insert to authenticated with check (author_id = auth.uid()); grant insert, update on public.volt_posts to authenticated;" >/dev/null
r=$(as authenticated "$USER1" "insert into public.volt_posts(author_id,title) values ('$USER1','x');" | grep -c "violates row-level security")
expect "re-created permissive policy + grant still cannot insert (restrictive policy)" "1" "$r"
$P -d $DB -f "$HERE/volt_posts_lockdown.sql" >/dev/null 2>&1
r=$(as authenticated "$USER1" "update public.volt_posts set moderation_status='published' where author_id='$USER1' returning 1;" | grep -c "permission denied")
expect "author cannot update their own post (e.g. flip pending_review to published)" "1" "$r"
q "insert into public.volt_posts(author_id,title,moderation_status) values ('$USER1','mine','pending_review')" >/dev/null
expect "service role can still insert (moderate-post)" "ok" "$($P -d $DB -c "set role service_role; insert into public.volt_posts(author_id,title,moderation_status) values ('$USER1','svc','pending_review')" >/dev/null 2>&1 && echo ok)"
expect "author can still read own posts" "3" "$(as authenticated "$USER1" "select count(*) from public.volt_posts where author_id='$USER1';" | tail -1)"
r=$(as authenticated "$USER1" "delete from public.volt_posts where title='mine' returning 1;" | head -1)
expect "author can still delete own post" "1" "$r"
$P -d $DB -c "insert into public.volt_post_votes values ((select id from public.volt_posts limit 1))" >/dev/null
expect "definer trigger can still maintain counters" "1" "$(q "select max(upvotes_count) from public.volt_posts")"

echo; [ $fail = 0 ] && echo "ALL DATABASE TESTS PASSED" || echo "SOME DATABASE TESTS FAILED"
exit $fail
