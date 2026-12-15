-- =====================================================================
-- Volt: make `moderate-post` the ONLY way to create or change a community post.
-- Separate, small and re-runnable. Run AFTER volt_community_and_verification.sql
-- and ai_moderation_and_assistant.sql, and run it AGAIN after any later re-run
-- of volt_community_and_verification.sql (that file re-creates the old
-- "enrolled users create posts" INSERT policy at its line ~1010).
--
-- Why: ai_moderation_and_assistant.sql drops that INSERT policy, but only if it
-- runs after the community file. Order should not decide whether moderation can
-- be bypassed, so this file enforces it three ways:
--   1. drops the permissive INSERT policy,
--   2. adds a RESTRICTIVE policy that denies INSERT/UPDATE for app users even
--      if a permissive policy is ever re-created,
--   3. revokes the table privileges INSERT/UPDATE/TRUNCATE from anon/authenticated.
-- Not affected: the service role (Edge Function; bypasses RLS and keeps its
-- grants), SECURITY DEFINER triggers that maintain counters, SELECT (own posts)
-- and DELETE (author or owner) which the app still uses.
-- Verified in the repo: the Flutter app only inserts through the
-- `moderate-post` function; it only deletes from volt_posts directly.
-- =====================================================================

do $$
begin
  if to_regclass('public.volt_posts') is null then
    raise exception 'volt_posts_lockdown.sql: public.volt_posts does not exist (run the community migration first)';
  end if;
end $$;

drop policy if exists "enrolled users create posts" on public.volt_posts;

drop policy if exists "no direct post inserts" on public.volt_posts;
create policy "no direct post inserts" on public.volt_posts
  as restrictive
  for insert to anon, authenticated
  with check (false);

drop policy if exists "no direct post updates" on public.volt_posts;
create policy "no direct post updates" on public.volt_posts
  as restrictive
  for update to anon, authenticated
  using (false) with check (false);

revoke insert, update, truncate on public.volt_posts from anon, authenticated;

-- Roll back (only if you really must let clients insert again):
--   drop policy "no direct post inserts" on public.volt_posts;
--   drop policy "no direct post updates" on public.volt_posts;
--   grant insert, update on public.volt_posts to authenticated;
--   ...and re-create "enrolled users create posts" from volt_community_and_verification.sql.
