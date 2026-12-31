-- Publicly expose only the Admin's artist-facing profile fields.
-- Never return full_name, phone, email, or other private account details.
CREATE OR REPLACE FUNCTION public.zego_public_admin_profile()
RETURNS TABLE (
  id uuid,
  artist_name text,
  profile_image_path text,
  is_verified boolean
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT ap.id, ap.artist_name, ap.profile_image_path, COALESCE(ap.is_verified, false)
  FROM public.artist_profiles AS ap
  WHERE lower(COALESCE(ap.account_type, '')) = 'admin'
    AND COALESCE(ap.artist_name, '') <> ''
  ORDER BY ap.created_at ASC
  LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION public.zego_public_admin_profile() TO anon, authenticated;
