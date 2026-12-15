-- Volt Firebase Cloud Messaging device-token storage.

create table if not exists public.user_device_tokens (
  token text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  platform text not null default 'android'
    check (platform in ('android', 'ios')),
  updated_at timestamptz not null default now()
);

create index if not exists user_device_tokens_user_id_idx
  on public.user_device_tokens(user_id);

alter table public.user_device_tokens enable row level security;

revoke all on public.user_device_tokens from anon, authenticated;

grant select, insert, update, delete
  on public.user_device_tokens to service_role;

-- Register or transfer a device token to the authenticated user.
create or replace function public.register_device_token(
  p_token text,
  p_platform text default 'android'
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'Authentication required';
  end if;

  if p_token is null or length(trim(p_token)) < 20 then
    raise exception 'Invalid device token';
  end if;

  if p_platform not in ('android', 'ios') then
    raise exception 'Unsupported platform';
  end if;

  insert into public.user_device_tokens (
    token, user_id, platform, updated_at
  )
  values (
    p_token, v_user_id, p_platform, now()
  )
  on conflict (token) do update
  set user_id = excluded.user_id,
      platform = excluded.platform,
      updated_at = now();
end;
$$;

-- Unregister only the authenticated user's device token.
create or replace function public.unregister_device_token(
  p_token text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'Authentication required';
  end if;

  delete from public.user_device_tokens
  where token = p_token
    and user_id = v_user_id;
end;
$$;

revoke all on function public.register_device_token(text, text)
  from public, anon;

revoke all on function public.unregister_device_token(text)
  from public, anon;

grant execute on function public.register_device_token(text, text)
  to authenticated;

grant execute on function public.unregister_device_token(text)
  to authenticated;
