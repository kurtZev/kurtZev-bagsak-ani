-- BagsakAni marketplace database (Supabase project hobfqgwsycffglgiqzin).
-- The apps use Supabase ONLY for sign-in; every table belongs to Django, which
-- connects as the table owner and is not affected by anything below.
--
-- Today (2026-12-09) all 99 public tables have row protection (RLS) on and there
-- are 0 policies, so the public app key already reads nothing. This file is the
-- second lock: it removes Supabase's default open grants, so a future Django
-- table that is created without RLS still cannot be read with the public key.
--
-- Run once in the Supabase SQL Editor (owner). Safe to run again.
revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
revoke execute on all functions in schema public from anon, authenticated;
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;
alter default privileges in schema public revoke execute on functions from anon, authenticated;

-- Check: both numbers should be 0.
select
  (select count(*) from information_schema.role_table_grants
     where table_schema = 'public' and grantee in ('anon', 'authenticated')) as open_grants_left,
  (select count(*) from pg_tables where schemaname = 'public' and not rowsecurity) as tables_without_rls;
