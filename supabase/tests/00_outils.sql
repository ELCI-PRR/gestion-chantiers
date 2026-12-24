-- Outils de test des droits. Base LOCALE de test uniquement (jeu de démonstration chargé).
create schema if not exists tests; grant usage on schema tests to authenticated, anon;
create or replace function tests.connecter(p_email text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce((select id::text from auth.users where email = p_email), gen_random_uuid()::text), true);
  perform set_config('role', 'authenticated', true);
end $$;
create or replace function tests.verifier(p_libelle text, p_ok boolean) returns void language plpgsql as $$
begin
  if p_ok is not true then raise exception 'ÉCHEC : %', p_libelle; end if;
  raise notice 'ok  %', p_libelle;
end $$;
-- La requête doit être refusée : erreur, ou aucune ligne touchée par la RLS
create or replace function tests.refuse(p_libelle text, p_sql text) returns void language plpgsql as $$
declare n integer; m text;
begin
  begin
    execute p_sql; get diagnostics n = row_count;
    if n = 0 then m := '0 ligne'; else m := null; end if;
  exception when others then
    if sqlstate not in ('42501','23514','P0002','23505') then raise; end if;
    m := sqlerrm;
  end;
  if m is null then raise exception 'ÉCHEC, accepté à tort : %', p_libelle; end if;
  raise notice 'ok  % (%)', p_libelle, m;
end $$;
create or replace function tests.accepte(p_libelle text, p_sql text) returns void language plpgsql as $$
declare n integer;
begin
  execute p_sql; get diagnostics n = row_count;
  if n = 0 then raise exception 'ÉCHEC, 0 ligne : %', p_libelle; end if;
  raise notice 'ok  %', p_libelle;
end $$;
grant execute on all functions in schema tests to authenticated, anon;
