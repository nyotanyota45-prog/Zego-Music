-- ZEGO MUSIC: real preview-play counters for Trending Music
-- Run this complete script in Supabase SQL Editor.
create table if not exists public.zego_track_play_counts (
  track_id uuid primary key references public.tracks(id) on delete cascade,
  play_count bigint not null default 0 check (play_count >= 0),
  updated_at timestamptz not null default now()
);
create table if not exists public.zego_track_play_events (
  id bigint generated always as identity primary key,
  track_id uuid not null references public.tracks(id) on delete cascade,
  viewer_key uuid not null,
  play_day date not null default (timezone('utc', now()))::date,
  created_at timestamptz not null default now(),
  unique(track_id, viewer_key, play_day)
);
alter table public.zego_track_play_counts enable row level security;
alter table public.zego_track_play_events enable row level security;
revoke all on public.zego_track_play_counts from anon, authenticated;
revoke all on public.zego_track_play_events from anon, authenticated;

create or replace function public.zego_record_preview_play(p_track_id uuid, p_viewer_key uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare inserted_id bigint;
begin
  if p_track_id is null or p_viewer_key is null then return false; end if;
  if not exists (
    select 1 from public.tracks t
    where t.id = p_track_id and t.status = 'published'
      and t.preview_path is not null and length(trim(t.preview_path)) > 0
  ) then return false; end if;
  insert into public.zego_track_play_events(track_id, viewer_key)
  values (p_track_id, p_viewer_key)
  on conflict (track_id, viewer_key, play_day) do nothing
  returning id into inserted_id;
  if inserted_id is null then return false; end if;
  insert into public.zego_track_play_counts(track_id, play_count, updated_at)
  values (p_track_id, 1, now())
  on conflict (track_id) do update
    set play_count = public.zego_track_play_counts.play_count + 1,
        updated_at = now();
  return true;
end;
$$;

create or replace function public.zego_get_trending_tracks()
returns table (
  id uuid, song_title text, artist_name text, genre text,
  cover_path text, preview_path text, play_count bigint
)
language sql
stable
security definer
set search_path = public
as $$
  select t.id, t.song_title, ap.artist_name, t.genre,
         t.cover_path, t.preview_path, coalesce(pc.play_count, 0)::bigint
  from public.tracks t
  join public.artist_profiles ap on ap.id = t.user_id
  left join public.zego_track_play_counts pc on pc.track_id = t.id
  where t.status = 'published'
    and t.preview_path is not null
    and length(trim(t.preview_path)) > 0
  order by coalesce(pc.play_count, 0) desc, t.created_at desc
  limit 10;
$$;
revoke all on function public.zego_record_preview_play(uuid,uuid) from public;
revoke all on function public.zego_get_trending_tracks() from public;
grant execute on function public.zego_record_preview_play(uuid,uuid) to anon, authenticated;
grant execute on function public.zego_get_trending_tracks() to anon, authenticated;
