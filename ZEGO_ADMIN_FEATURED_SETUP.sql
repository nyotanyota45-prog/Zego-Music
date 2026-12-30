-- ZEGO MUSIC: Admin-managed Featured Music (maximum 4 songs)
-- Run once in Supabase SQL Editor after the Featured/Trending setup.

create table if not exists public.zego_featured_tracks (
  track_id uuid primary key references public.tracks(id) on delete cascade,
  selected_by uuid not null,
  created_at timestamptz not null default now()
);

alter table public.zego_featured_tracks enable row level security;
revoke all on public.zego_featured_tracks from anon, authenticated;

create or replace function public.zego_admin_featured_candidates()
returns table (
  id uuid,
  song_title text,
  artist_name text,
  genre text,
  cover_path text,
  preview_path text,
  is_featured boolean
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.zego_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Admin access required';
  end if;

  return query
  select t.id, t.song_title::text, t.artist_name::text, t.genre::text,
         t.cover_path::text, t.preview_path::text,
         (f.track_id is not null) as is_featured
  from public.tracks t
  left join public.zego_featured_tracks f on f.track_id = t.id
  where t.status = 'published'
    and t.preview_path is not null
    and length(trim(t.preview_path)) > 0
  order by (f.track_id is not null) desc, t.created_at desc;
end;
$$;

create or replace function public.zego_admin_set_featured(
  p_track_id uuid,
  p_featured boolean
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.zego_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Admin access required';
  end if;

  if p_track_id is null then
    return false;
  end if;

  if p_featured then
    if not exists (
      select 1 from public.tracks t
      where t.id = p_track_id
        and t.status = 'published'
        and t.preview_path is not null
        and length(trim(t.preview_path)) > 0
    ) then
      raise exception 'Only published tracks with a preview can be Featured';
    end if;

    if not exists (
      select 1 from public.zego_featured_tracks f
      where f.track_id = p_track_id
    ) and (select count(*) from public.zego_featured_tracks) >= 4 then
      raise exception 'Maximum of 4 Featured songs reached';
    end if;

    insert into public.zego_featured_tracks(track_id, selected_by)
    values (p_track_id, auth.uid())
    on conflict (track_id) do nothing;
    return true;
  else
    delete from public.zego_featured_tracks where track_id = p_track_id;
    return true;
  end if;
end;
$$;

create or replace function public.zego_get_featured_tracks()
returns table (
  id uuid,
  song_title text,
  artist_name text,
  genre text,
  cover_path text,
  preview_path text
)
language sql
stable
security definer
set search_path = public
as $$
  select t.id, t.song_title::text, t.artist_name::text,
         t.genre::text, t.cover_path::text, t.preview_path::text
  from public.zego_featured_tracks f
  join public.tracks t on t.id = f.track_id
  where t.status = 'published'
    and t.preview_path is not null
    and length(trim(t.preview_path)) > 0
  order by f.created_at desc
  limit 4;
$$;

revoke all on function public.zego_admin_featured_candidates() from public;
revoke all on function public.zego_admin_set_featured(uuid, boolean) from public;
revoke all on function public.zego_get_featured_tracks() from public;

grant execute on function public.zego_admin_featured_candidates() to authenticated;
grant execute on function public.zego_admin_set_featured(uuid, boolean) to authenticated;
grant execute on function public.zego_get_featured_tracks() to anon, authenticated;
