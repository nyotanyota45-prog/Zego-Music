-- ZEGO MUSIC: referral-wallet schema inspection
-- Run this in Supabase SQL Editor and send the Results back before applying the wallet migration.
-- This is READ-ONLY: it does not create, update, or delete any data.

-- 1) Relevant public tables and their columns.
select
  c.table_name,
  c.ordinal_position,
  c.column_name,
  c.data_type,
  c.is_nullable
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
order by c.table_name, c.ordinal_position;

-- 2) Existing package approval function definition.
select
  p.proname as function_name,
  pg_get_function_identity_arguments(p.oid) as arguments,
  pg_get_functiondef(p.oid) as function_definition
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname = 'zego_admin_review_package';

-- 3) Other existing ZEGO functions related to packages, subscriptions, or payments.
select
  p.proname as function_name,
  pg_get_function_identity_arguments(p.oid) as arguments
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and (
    p.proname ilike '%package%'
    or p.proname ilike '%subscription%'
    or p.proname ilike '%payment%'
    or p.proname ilike '%referral%'
  )
order by p.proname;
