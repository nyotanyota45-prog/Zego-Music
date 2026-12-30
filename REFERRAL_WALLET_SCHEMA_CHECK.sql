-- ZEGO MUSIC: read-only database inspection for Referral Wallet
-- Run in Supabase SQL Editor. This query does NOT change database data.
-- It returns ONE row with all relevant schema details, including the package approval function.

select jsonb_pretty(
  jsonb_build_object(
    'tables', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'table', c.table_name,
          'column', c.column_name,
          'type', c.data_type,
          'nullable', c.is_nullable
        ) order by c.table_name, c.ordinal_position
      )
      from information_schema.columns c
      where c.table_schema = 'public'
        and (
          c.table_name ilike '%artist%'
          or c.table_name ilike '%package%'
          or c.table_name ilike '%subscription%'
          or c.table_name ilike '%payment%'
          or c.table_name ilike '%admin%'
          or c.table_name ilike '%referral%'
        )
    ), '[]'::jsonb),
    'package_approval_function', (
      select jsonb_build_object(
        'name', p.proname,
        'arguments', pg_get_function_identity_arguments(p.oid),
        'definition', pg_get_functiondef(p.oid)
      )
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public'
        and p.proname = 'zego_admin_review_package'
      limit 1
    ),
    'related_functions', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'name', p.proname,
          'arguments', pg_get_function_identity_arguments(p.oid)
        ) order by p.proname
      )
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public'
        and (
          p.proname ilike '%package%'
          or p.proname ilike '%subscription%'
          or p.proname ilike '%payment%'
          or p.proname ilike '%referral%'
        )
    ), '[]'::jsonb)
  )
) as referral_wallet_schema_report;