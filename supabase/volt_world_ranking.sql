-- =====================================================================
-- Worldwide ranking window: the top N learners by XP plus the learners
-- around the signed-in user, each with their place in the whole table.
-- Run once in Supabase Dashboard -> SQL Editor. Safe to re-run.
-- (The app falls back to ranking the first 500 profiles itself if this
-- is missing, so users beyond 500th would not see their place.)
-- =====================================================================

create or replace function public.volt_world_board(
  p_top    integer default 15,
  p_around integer default 3
)
returns table (
  id           uuid,
  username     text,
  display_name text,
  xp           integer,
  avatar_url   text,
  rank         bigint
)
language sql
stable
set search_path = public
as $$
  with ranked as (
    select p.id, p.username, p.display_name, p.xp::integer as xp, p.avatar_url,
           row_number() over (order by p.xp desc, p.created_at, p.id) as rnk
      from public.profiles p
  ),
  me as (select rnk from ranked where id = (select auth.uid()))
  select r.id, r.username, r.display_name, r.xp, r.avatar_url, r.rnk
    from ranked r
   where r.rnk <= greatest(p_top, 3)
      or r.rnk between (select rnk from me) - p_around
                   and (select rnk from me) + p_around
   order by r.rnk;
$$;

grant execute on function public.volt_world_board(integer, integer) to authenticated;
