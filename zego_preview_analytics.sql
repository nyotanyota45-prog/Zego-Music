-- ZEGO MUSIC: public preview analytics
-- Run once in Supabase SQL Editor.

create table if not exists public.zego_track_preview_plays (
  id bigint generated always as identity primary key,
  track_id uuid not null references public.tracks(id) on delete cascade,
  played_at timestamptz not null default now()
);

create index if not exists zego_track_preview_plays_track_id_idx
  on public.zego_track_preview_plays(track_id);

alter table public.zego_track_preview_plays enable row level security;

create or replace function public.zego_record_track_preview(p_track_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (
    select 1 from public.tracks
    where id = p_track_id
      and status = 'published'
      and preview_path is not null
  ) then
    raise exception 'Track is not available for public preview';
  end if;

  insert into public.zego_track_preview_plays(track_id)
  values (p_track_id);

  return true;
end;
$$;

create or replace function public.zego_public_track_preview_stats()
returns table(track_id uuid, preview_count bigint)
language sql
stable
security definer
set search_path = public
as $$
  select p.track_id, count(*)::bigint as preview_count
  from public.zego_track_preview_plays p
  join public.tracks t on t.id = p.track_id
  where t.status = 'published'
  group by p.track_id;
$$;

revoke all on function public.zego_record_track_preview(uuid) from public;
grant execute on function public.zego_record_track_preview(uuid) to anon, authenticated;

revoke all on function public.zego_public_track_preview_stats() from public;
grant execute on function public.zego_public_track_preview_stats() to anon, authenticated;
