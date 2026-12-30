-- ZEGO MUSIC: ADMIN ACTIVITY LOGS
-- Run once in Supabase SQL Editor.
create table if not exists public.zego_admin_activity_logs (
  id bigint generated always as identity primary key,
  admin_user_id uuid not null references auth.users(id) on delete restrict,
  action text not null check (char_length(action) between 1 and 100),
  details text,
  created_at timestamptz not null default now()
);

alter table public.zego_admin_activity_logs enable row level security;
revoke all on public.zego_admin_activity_logs from anon, authenticated;

create or replace function public.zego_admin_log_activity(
  p_action text,
  p_details text default null
) returns boolean
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.zego_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Admin access required';
  end if;
  if p_action is null or length(trim(p_action)) = 0 or length(p_action) > 100 then
    raise exception 'Invalid activity action';
  end if;
  insert into public.zego_admin_activity_logs(admin_user_id, action, details)
  values (auth.uid(), trim(p_action), left(coalesce(p_details, ''), 1000));
  return true;
end;
$$;

create or replace function public.zego_admin_get_activity_logs(p_limit integer default 100)
returns table (
  id bigint,
  admin_user_id uuid,
  action text,
  details text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.zego_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Admin access required';
  end if;
  return query
    select l.id, l.admin_user_id, l.action, l.details, l.created_at
    from public.zego_admin_activity_logs l
    order by l.created_at desc
    limit greatest(1, least(coalesce(p_limit, 100), 200));
end;
$$;

revoke all on function public.zego_admin_log_activity(text,text) from public, anon;
revoke all on function public.zego_admin_get_activity_logs(integer) from public, anon;
grant execute on function public.zego_admin_log_activity(text,text) to authenticated;
grant execute on function public.zego_admin_get_activity_logs(integer) to authenticated;
