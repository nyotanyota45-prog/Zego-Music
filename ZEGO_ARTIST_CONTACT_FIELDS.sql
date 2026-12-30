-- ZEGO MUSIC: private artist registration details
-- Adds the full legal name and phone number fields to artist_profiles.
-- These columns are not added to public artist profile RPCs.
ALTER TABLE public.artist_profiles
  ADD COLUMN IF NOT EXISTS full_name text,
  ADD COLUMN IF NOT EXISTS phone text;
