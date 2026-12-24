-- Imite les objets fournis par Supabase, pour tester les migrations sur un
-- PostgreSQL local vide. Ne JAMAIS exécuter sur un vrai projet Supabase.
create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
grant usage on schema public to anon, authenticated, service_role;
create schema auth; grant usage on schema auth to anon, authenticated, service_role;
create table auth.users(id uuid primary key default gen_random_uuid(), email text unique, email_confirmed_at timestamptz);
create function auth.uid() returns uuid language sql stable as $$ select nullif(coalesce(current_setting('request.jwt.claim.sub',true), current_setting('request.jwt.claims',true)::jsonb->>'sub'),'')::uuid $$;
create schema storage; grant usage on schema storage to authenticated;
create table storage.buckets(id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text, name text, owner_id text);
alter table storage.objects enable row level security; grant all on storage.objects to authenticated;
