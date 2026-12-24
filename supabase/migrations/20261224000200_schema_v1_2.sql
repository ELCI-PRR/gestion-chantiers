-- =============================================================================
-- Gestion de chantiers gros œuvre : schéma v1.2 (complète la v1.1)
-- Modèles d'étapes, pointages, comptes, fonctions métier, vues d'alerte.
-- Cible : Supabase (PostgreSQL 15+). À exécuter après la v1.1.
-- Référence : cahier des charges du MVP.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Colonnes ajoutées aux tables de la v1.1
-- -----------------------------------------------------------------------------

-- Adresse de connexion : relie la fiche salarié au compte Supabase (section 7).
-- RGPD : adresse professionnelle, à renseigner seulement pour les personnes qui
--        ont un compte (pas pour les ouvriers au MVP).
alter table public.salaries add column email_connexion text;
create unique index salaries_email_connexion_idx on public.salaries (lower(email_connexion));

-- Motif obligatoire pour une tâche bloquée. RGPD : pas de donnée personnelle ici.
alter table public.taches add column motif_blocage text;
alter table public.taches add constraint taches_motif_blocage_ck
  check (statut <> 'bloquee' or length(trim(coalesce(motif_blocage, ''))) > 0);

-- -----------------------------------------------------------------------------
-- 2. Modèles d'étapes par type d'ouvrage
-- -----------------------------------------------------------------------------
create table public.modeles_chantier (
  id            bigint generated always as identity primary key,
  libelle       text not null,
  type_ouvrage  text not null,       -- texte libre : chaque entreprise ajoute ses types
  actif         boolean not null default true,
  cree_le       timestamptz not null default now(),
  modifie_le    timestamptz not null default now()
);
-- Un seul modèle actif par type d'ouvrage
create unique index modeles_chantier_type_actif_idx
  on public.modeles_chantier (lower(type_ouvrage)) where actif;

create table public.modeles_phases (
  id              bigint generated always as identity primary key,
  modele_id       bigint not null references public.modeles_chantier (id) on delete cascade,
  lot_libelle     text not null,
  libelle         text not null,
  ordre           integer not null default 0,
  duree_semaines  smallint not null default 1 check (duree_semaines between 1 and 104)
);
create index modeles_phases_modele_idx on public.modeles_phases (modele_id, ordre);

create table public.modeles_taches (
  id               bigint generated always as identity primary key,
  modele_phase_id  bigint not null references public.modeles_phases (id) on delete cascade,
  libelle          text not null,
  ordre            integer not null default 0,
  duree_jours      smallint not null default 1 check (duree_jours between 1 and 520)  -- jours ouvrés
);
create index modeles_taches_phase_idx on public.modeles_taches (modele_phase_id, ordre);

create trigger modeles_chantier_modifie_le before update on public.modeles_chantier
  for each row execute function public.maj_modifie_le();

alter table public.chantiers
  add column modele_id    bigint references public.modeles_chantier (id) on delete set null,
  add column type_ouvrage text;
create index chantiers_modele_idx on public.chantiers (modele_id);

-- -----------------------------------------------------------------------------
-- 3. Pointages
--    RGPD : donnée personnelle (temps de travail). Finalité : décompte du temps
--    de travail et préparation de la paie. Accès nominatif limité au conducteur
--    et au chef du chantier, et à l'intéressé. Durée de conservation à fixer
--    avec le service paie du client, puis purge automatique à programmer.
-- -----------------------------------------------------------------------------
create type public.statut_pointage as enum ('saisi', 'valide');

create table public.pointages (
  id             bigint generated always as identity primary key,
  chantier_id    bigint not null references public.chantiers (id) on delete restrict,
  salarie_id     bigint not null references public.salaries (id) on delete restrict,
  tache_id       bigint,
  jour           date not null,
  heures         numeric(4,2) not null,
  statut         public.statut_pointage not null default 'saisi',
  regularise_id  bigint,     -- ligne validée que celle-ci corrige (écart en + ou en -)
  saisi_par      bigint references public.salaries (id) on delete restrict,
  saisi_le       timestamptz not null default now(),
  valide_par     bigint references public.salaries (id) on delete restrict,
  valide_le      timestamptz,
  constraint pointages_identite_unique unique (id, chantier_id, salarie_id, jour),
  constraint pointages_tache_fk foreign key (tache_id, chantier_id)
    references public.taches (id, chantier_id),
  -- Une régularisation porte sur le même salarié, le même chantier, le même jour
  constraint pointages_regularise_fk foreign key (regularise_id, chantier_id, salarie_id, jour)
    references public.pointages (id, chantier_id, salarie_id, jour),
  constraint pointages_heures_ck check (
    (regularise_id is null and heures > 0 and heures <= 24)
    or (regularise_id is not null and heures <> 0 and heures between -24 and 24))
);
-- Une seule ligne par salarié, chantier, jour et tâche (hors régularisations)
create unique index pointages_ligne_unique
  on public.pointages (chantier_id, salarie_id, jour, tache_id) nulls not distinct
  where regularise_id is null;
create index pointages_salarie_jour_idx on public.pointages (salarie_id, jour);
create index pointages_chantier_jour_idx on public.pointages (chantier_id, jour);
create index pointages_tache_idx on public.pointages (tache_id);
create index pointages_regularise_idx on public.pointages (regularise_id);
create index pointages_saisi_par_idx on public.pointages (saisi_par);
create index pointages_valide_par_idx on public.pointages (valide_par);

-- -----------------------------------------------------------------------------
-- 4. Fonctions d'aide (schéma private)
-- -----------------------------------------------------------------------------

-- Le jour courant en France : la base Supabase est à l'heure UTC.
create or replace function private.aujourdhui()
returns date language sql stable set search_path = ''
as $$ select (now() at time zone 'Europe/Paris')::date; $$;

-- Jours ouvrés = lundi à vendredi. Les jours fériés ne sont pas déduits.
create or replace function private.jour_ouvre_suivant(p_jour date)
returns date language sql immutable set search_path = ''
as $$ select p_jour + case extract(isodow from p_jour)::int when 6 then 2 when 7 then 1 else 0 end; $$;

-- Dernier jour d'une période de p_nb jours ouvrés commençant à p_debut inclus
create or replace function private.fin_jours_ouvres(p_debut date, p_nb integer)
returns date language sql immutable set search_path = ''
as $$
  select j::date
  from generate_series(p_debut::timestamp, p_debut::timestamp + make_interval(days => p_nb * 2 + 4), interval '1 day') j
  where extract(isodow from j) < 6
  order by j offset p_nb - 1 limit 1;
$$;

-- Jours ouvrés écoulés après p_debut (exclu) jusqu'à p_fin (inclus)
create or replace function private.jours_ouvres_apres(p_debut date, p_fin date)
returns integer language sql immutable set search_path = ''
as $$
  select count(*)::integer
  from generate_series(p_debut::timestamp + interval '1 day', p_fin::timestamp, interval '1 day') j
  where extract(isodow from j) < 6;
$$;

create or replace function private.est_conducteur_referent(p_chantier_id bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
  select private.mon_role() = 'conducteur_travaux' and exists (
    select 1 from public.chantiers c
    where c.id = p_chantier_id and c.conducteur_id = private.mon_salarie_id());
$$;

-- CORRECTION v1.1 : un conducteur ajouté à l'équipe du chantier d'un collègue
-- pouvait le modifier. Seul le conducteur référent le peut désormais.
create or replace function private.peut_gerer_chantier(p_chantier_id bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
  select coalesce(private.mon_role() in ('administrateur', 'direction'), false)
      or coalesce(private.est_conducteur_referent(p_chantier_id), false);
$$;

-- Un chantier en préparation n'est visible par l'équipe qu'une fois lancé
-- (parcours P2) ; le conducteur référent le voit toujours.
create or replace function private.est_sur_chantier(p_chantier_id bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.affectations_chantier ac
    join public.chantiers c on c.id = ac.chantier_id
    where ac.chantier_id = p_chantier_id
      and ac.salarie_id = private.mon_salarie_id()
      and c.statut <> 'en_preparation'
  ) or exists (
    select 1 from public.chantiers c
    where c.id = p_chantier_id and c.conducteur_id = private.mon_salarie_id()
  );
$$;

-- Accès au pointage nominatif : conducteur référent et chef du chantier.
-- Ni la direction, ni l'administrateur, ni les conducteurs collègues.
create or replace function private.peut_pointer_chantier(p_chantier_id bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
  select coalesce(private.est_conducteur_referent(p_chantier_id), false)
      or coalesce(private.mon_role() = 'chef_chantier' and private.est_sur_chantier(p_chantier_id), false);
$$;

create or replace function private.chantier_ferme(p_chantier_id bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.chantiers
                 where id = p_chantier_id and statut in ('receptionne', 'clos'));
$$;

-- -----------------------------------------------------------------------------
-- 5. Contrôles métier (déclencheurs)
--    auth.uid() est nul pour l'éditeur SQL et les scripts d'administration :
--    les contrôles liés à la personne connectée ne s'y appliquent pas.
-- -----------------------------------------------------------------------------

-- 5.1 Statut du chantier : changé par le conducteur référent uniquement
create or replace function private.controler_statut_chantier()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if (select auth.uid()) is not null and new.statut <> 'en_preparation' then
      raise exception 'Un nouveau chantier commence au statut « en préparation »'
        using errcode = 'check_violation';
    end if;
    return new;
  end if;
  if new.statut = old.statut then
    return new;
  end if;
  if (select auth.uid()) is not null and not private.est_conducteur_referent(old.id) then
    raise exception 'Seul le conducteur de travaux du chantier peut changer son statut'
      using errcode = 'insufficient_privilege';
  end if;
  if not (case old.statut
      when 'en_preparation' then new.statut in ('en_cours', 'suspendu')
      when 'en_cours'       then new.statut in ('suspendu', 'receptionne')
      when 'suspendu'       then new.statut in ('en_cours', 'receptionne')
      when 'receptionne'    then new.statut in ('clos', 'suspendu', 'en_cours')
      when 'clos'           then new.statut = 'receptionne'
    end) then
    raise exception 'Changement de statut impossible : % vers %', old.statut, new.statut
      using errcode = 'check_violation';
  end if;
  if new.statut = 'en_cours' then
    new.date_debut_reelle := coalesce(new.date_debut_reelle, private.aujourdhui());
    new.date_fin_reelle := null;
  elsif new.statut = 'receptionne' then
    new.date_fin_reelle := coalesce(new.date_fin_reelle, private.aujourdhui());
  end if;
  return new;
end;
$$;
create trigger chantiers_statut before insert or update on public.chantiers
  for each row execute function private.controler_statut_chantier();

-- 5.2 Tâches : dates réelles, pourcentage et motif cohérents avec le statut
create or replace function private.controler_tache()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if tg_op = 'INSERT' and private.chantier_ferme(new.chantier_id) then
    raise exception 'Le chantier est réceptionné ou clos : plus de nouvelle tâche'
      using errcode = 'check_violation';
  end if;
  if new.statut <> 'bloquee' then
    new.motif_blocage := null;
  end if;
  if new.statut = 'a_faire' then
    new.avancement_pct := 0;
    new.date_debut_reelle := null;
    new.date_fin_reelle := null;
  elsif new.statut = 'terminee' then
    new.avancement_pct := 100;
    new.date_debut_reelle := coalesce(new.date_debut_reelle, private.aujourdhui());
    new.date_fin_reelle := coalesce(new.date_fin_reelle, private.aujourdhui());
  else
    if new.statut = 'en_cours' then
      new.date_debut_reelle := coalesce(new.date_debut_reelle, private.aujourdhui());
    end if;
    new.date_fin_reelle := null;
  end if;
  return new;
end;
$$;
create trigger taches_controle before insert or update on public.taches
  for each row execute function private.controler_tache();

-- 5.3 Phase : statut et avancement calculés à partir des tâches, pondérés par
--     la durée prévue. SECURITY DEFINER : le chef de chantier déclare
--     l'avancement des tâches mais n'écrit pas directement dans phases.
create or replace function private.recalculer_phase(p_phase_id bigint)
returns void language sql security definer set search_path = ''
as $$
  update public.phases p set
    avancement_pct = t.pct,
    statut = t.statut,
    date_debut_reelle = t.debut,
    date_fin_reelle = case when t.statut = 'terminee' then t.fin end
  from (
    select
      round(sum(avancement_pct * duree)::numeric / sum(duree))::smallint as pct,
      (case
        when bool_and(statut = 'terminee') then 'terminee'
        when bool_or(statut = 'bloquee')   then 'bloquee'
        when bool_and(statut = 'a_faire')  then 'a_faire'
        else 'en_cours' end)::public.statut_avancement as statut,
      min(date_debut_reelle) as debut,
      max(date_fin_reelle) as fin
    from (select ta.*, coalesce(ta.date_fin_prevue - ta.date_debut_prevue + 1, 1) as duree
          from public.taches ta where ta.phase_id = p_phase_id) x
    having count(*) > 0
  ) t
  where p.id = p_phase_id;
$$;

create or replace function private.propager_avancement()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op <> 'INSERT' then
    perform private.recalculer_phase(old.phase_id);
  end if;
  if tg_op = 'INSERT' or (tg_op = 'UPDATE' and new.phase_id <> old.phase_id) then
    perform private.recalculer_phase(new.phase_id);
  end if;
  return null;
end;
$$;
create trigger taches_avancement
  after insert or delete or update of phase_id, statut, avancement_pct, date_debut_prevue, date_fin_prevue
  on public.taches for each row execute function private.propager_avancement();

-- 5.4 Planning : un salarié archivé ne peut plus être affecté
create or replace function public.verifier_salarie_dans_equipe()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if new.salarie_id is null then
    return new;  -- sous-traitant : pas de contrôle d'équipe
  end if;
  if not exists (
    select 1 from public.affectations_chantier ac
    join public.salaries s on s.id = ac.salarie_id and s.actif
    where ac.chantier_id = new.chantier_id and ac.salarie_id = new.salarie_id
  ) then
    raise exception 'Ce salarié est archivé ou ne fait pas partie de l''équipe du chantier'
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

-- 5.5 Pointage : traçabilité, validation par le chef, verrouillage
create or replace function private.controler_pointage()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    if old.statut = 'valide' and (select auth.uid()) is not null then
      raise exception 'Pointage validé : corrigez-le par une ligne de régularisation'
        using errcode = 'check_violation';
    end if;
    return old;
  end if;

  if tg_op = 'INSERT' then
    if not exists (select 1 from public.affectations_chantier ac
                   where ac.chantier_id = new.chantier_id and ac.salarie_id = new.salarie_id) then
      raise exception 'Ce salarié ne fait pas partie de l''équipe du chantier'
        using errcode = 'check_violation';
    end if;
    if new.regularise_id is null and private.chantier_ferme(new.chantier_id)
       and (select auth.uid()) is not null then
      raise exception 'Le chantier est réceptionné ou clos : seules les régularisations sont possibles'
        using errcode = 'check_violation';
    end if;
    if new.regularise_id is not null and not exists (
         select 1 from public.pointages p where p.id = new.regularise_id and p.statut = 'valide') then
      raise exception 'Une régularisation porte sur un pointage déjà validé'
        using errcode = 'check_violation';
    end if;
    if (select auth.uid()) is not null then
      new.statut := 'saisi';
      new.saisi_par := private.mon_salarie_id();
      new.saisi_le := now();
      new.valide_par := null;
      new.valide_le := null;
    end if;
    return new;
  end if;

  if (select auth.uid()) is null then
    return new;
  end if;
  if old.statut = 'valide' then
    raise exception 'Pointage validé : corrigez-le par une ligne de régularisation'
      using errcode = 'check_violation';
  end if;
  if (new.chantier_id, new.salarie_id, new.jour) is distinct from (old.chantier_id, old.salarie_id, old.jour)
     or new.regularise_id is distinct from old.regularise_id then
    raise exception 'Seules les heures et la tâche d''un pointage sont modifiables'
      using errcode = 'check_violation';
  end if;
  if new.statut = 'valide' then
    if private.mon_role() is distinct from 'chef_chantier' then
      raise exception 'Seul le chef de chantier valide le pointage'
        using errcode = 'insufficient_privilege';
    end if;
    if new.heures <> old.heures or new.tache_id is distinct from old.tache_id then
      raise exception 'Enregistrez la correction avant de valider'
        using errcode = 'check_violation';
    end if;
    new.valide_par := private.mon_salarie_id();
    new.valide_le := now();
    new.saisi_par := old.saisi_par;
    new.saisi_le := old.saisi_le;
  else
    -- Correction avant validation : on garde l'auteur de la dernière saisie
    new.saisi_par := private.mon_salarie_id();
    new.saisi_le := now();
    new.valide_par := null;
    new.valide_le := null;
  end if;
  return new;
end;
$$;
create trigger pointages_controle before insert or update or delete on public.pointages
  for each row execute function private.controler_pointage();

-- -----------------------------------------------------------------------------
-- 6. RLS des nouvelles tables
-- -----------------------------------------------------------------------------
alter table public.modeles_chantier enable row level security;
alter table public.modeles_phases   enable row level security;
alter table public.modeles_taches   enable row level security;
alter table public.pointages        enable row level security;

-- Modèles : lus par l'encadrement, modifiés par la direction et l'administrateur
create policy modeles_chantier_lecture on public.modeles_chantier
  for select to authenticated using ((select private.est_encadrement()));
create policy modeles_chantier_ecriture on public.modeles_chantier
  for all to authenticated
  using ((select private.vision_globale())) with check ((select private.vision_globale()));
create policy modeles_phases_lecture on public.modeles_phases
  for select to authenticated using ((select private.est_encadrement()));
create policy modeles_phases_ecriture on public.modeles_phases
  for all to authenticated
  using ((select private.vision_globale())) with check ((select private.vision_globale()));
create policy modeles_taches_lecture on public.modeles_taches
  for select to authenticated using ((select private.est_encadrement()));
create policy modeles_taches_ecriture on public.modeles_taches
  for all to authenticated
  using ((select private.vision_globale())) with check ((select private.vision_globale()));

-- Pointages : conducteur référent et chef du chantier ; l'intéressé en lecture
create policy pointages_lecture on public.pointages
  for select to authenticated
  using (salarie_id = (select private.mon_salarie_id()) or private.peut_pointer_chantier(chantier_id));
create policy pointages_creation on public.pointages
  for insert to authenticated
  with check (private.peut_pointer_chantier(chantier_id));
create policy pointages_modification on public.pointages
  for update to authenticated
  using (private.peut_pointer_chantier(chantier_id))
  with check (private.peut_pointer_chantier(chantier_id));
create policy pointages_suppression on public.pointages
  for delete to authenticated
  using (statut = 'saisi' and private.peut_pointer_chantier(chantier_id));

-- -----------------------------------------------------------------------------
-- 7. Lien entre le compte Supabase et la fiche salarié
--    Le lien se fait sur l'adresse e-mail, et seulement si elle est confirmée.
--    Un compte sans fiche salarié ne voit rien.
-- -----------------------------------------------------------------------------
create or replace function private.relier_compte()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.email_confirmed_at is not null
     and not exists (select 1 from public.salaries where utilisateur_id = new.id) then
    update public.salaries set utilisateur_id = new.id
    where lower(email_connexion) = lower(new.email) and utilisateur_id is null;
  end if;
  return null;
end;
$$;
create trigger relier_compte_salarie
  after insert or update of email, email_confirmed_at on auth.users
  for each row execute function private.relier_compte();

create or replace function private.relier_fiche()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.email_connexion is not null and new.utilisateur_id is null then
    select u.id into new.utilisateur_id from auth.users u
    where lower(u.email) = lower(new.email_connexion) and u.email_confirmed_at is not null
      and not exists (select 1 from public.salaries s where s.utilisateur_id = u.id)
    limit 1;
  end if;
  return new;
end;
$$;
create trigger relier_fiche_compte before insert or update of email_connexion on public.salaries
  for each row execute function private.relier_fiche();

-- -----------------------------------------------------------------------------
-- 8. Fonctions métier appelées par l'application
--    SECURITY INVOKER : la RLS de la personne connectée s'applique.
-- -----------------------------------------------------------------------------

-- Crée le chantier, ses lots, phases, tâches et enchaînements à partir du modèle.
-- Les durées sont en jours ouvrés, les tâches se suivent en fin-début.
create or replace function public.creer_chantier_depuis_modele(
  p_modele_id        bigint,
  p_code             text,
  p_nom              text,
  p_date_debut       date,
  p_date_fin         date default null,
  p_maitre_ouvrage   text default null,
  p_adresse          text default null,
  p_code_postal      text default null,
  p_ville            text default null,
  p_conducteur_id    bigint default null,     -- ignoré pour un conducteur : c'est lui
  p_phases_exclues   bigint[] default '{}'    -- phases du modèle à ne pas reprendre
)
returns bigint
language plpgsql security invoker set search_path = ''
as $$
declare
  v_type text;
  v_chantier bigint;
  v_lot bigint;
  v_phase bigint;
  v_tache bigint;
  v_precedente bigint;
  v_jour date;
  v_debut_phase date;
  v_fin date;
  v_derniere_fin date;
  ph record;
  ta record;
begin
  select type_ouvrage into v_type from public.modeles_chantier where id = p_modele_id and actif;
  if not found then
    raise exception 'Modèle introuvable ou archivé' using errcode = 'no_data_found';
  end if;
  if p_date_debut is null then
    raise exception 'La date de début est obligatoire' using errcode = 'check_violation';
  end if;

  insert into public.chantiers (code, nom, maitre_ouvrage, adresse, code_postal, ville,
                                conducteur_id, date_debut_prevue, date_fin_prevue, modele_id, type_ouvrage)
  values (trim(p_code), trim(p_nom), p_maitre_ouvrage, p_adresse, p_code_postal, p_ville,
          case when private.mon_role() = 'conducteur_travaux' then private.mon_salarie_id() else p_conducteur_id end,
          p_date_debut, p_date_fin, p_modele_id, v_type)
  returning id into v_chantier;

  insert into public.lots (chantier_id, code, libelle, ordre)
  select v_chantier, lpad((row_number() over (order by min(ordre)))::text, 2, '0'),
         lot_libelle, row_number() over (order by min(ordre))
  from public.modeles_phases
  where modele_id = p_modele_id and id <> all (coalesce(p_phases_exclues, '{}'))
  group by lot_libelle;

  v_jour := private.jour_ouvre_suivant(p_date_debut);
  for ph in
    select * from public.modeles_phases
    where modele_id = p_modele_id and id <> all (coalesce(p_phases_exclues, '{}'))
    order by ordre, id
  loop
    v_debut_phase := v_jour;
    v_derniere_fin := private.fin_jours_ouvres(v_debut_phase, ph.duree_semaines * 5);
    select id into v_lot from public.lots where chantier_id = v_chantier and libelle = ph.lot_libelle;
    insert into public.phases (chantier_id, lot_id, libelle, ordre, date_debut_prevue, date_fin_prevue)
    values (v_chantier, v_lot, ph.libelle, ph.ordre, v_debut_phase, v_derniere_fin)
    returning id into v_phase;

    for ta in select * from public.modeles_taches where modele_phase_id = ph.id order by ordre, id loop
      v_fin := private.fin_jours_ouvres(v_jour, ta.duree_jours);
      insert into public.taches (chantier_id, phase_id, libelle, ordre, date_debut_prevue, date_fin_prevue)
      values (v_chantier, v_phase, ta.libelle, ta.ordre, v_jour, v_fin)
      returning id into v_tache;
      if v_precedente is not null then
        insert into public.enchainements_taches (chantier_id, tache_precedente_id, tache_suivante_id)
        values (v_chantier, v_precedente, v_tache);
      end if;
      v_precedente := v_tache;
      v_derniere_fin := greatest(v_derniere_fin, v_fin);
      v_jour := private.jour_ouvre_suivant(v_fin + 1);
    end loop;

    update public.phases set date_fin_prevue = v_derniere_fin where id = v_phase;
    v_jour := private.jour_ouvre_suivant(v_derniere_fin + 1);
  end loop;

  if p_date_fin is null then
    update public.chantiers set date_fin_prevue = coalesce(v_derniere_fin, p_date_debut) where id = v_chantier;
  end if;
  return v_chantier;
end;
$$;

-- Lancement : le contrôle du rôle et du statut est dans le déclencheur 5.1.
create or replace function public.lancer_chantier(p_chantier_id bigint)
returns void language plpgsql security invoker set search_path = ''
as $$
begin
  if not coalesce(private.est_conducteur_referent(p_chantier_id), false) then
    raise exception 'Seul le conducteur de travaux du chantier peut le lancer'
      using errcode = 'insufficient_privilege';
  end if;
  update public.chantiers set statut = 'en_cours'
  where id = p_chantier_id and statut = 'en_preparation';
  if not found then
    raise exception 'Ce chantier n''est pas en préparation' using errcode = 'check_violation';
  end if;
end;
$$;

-- Validation d'une ligne : contrôles dans le déclencheur 5.5.
create or replace function public.valider_pointage(p_pointage_id bigint)
returns void language plpgsql security invoker set search_path = ''
as $$
begin
  update public.pointages set statut = 'valide' where id = p_pointage_id;
  if not found then
    raise exception 'Pointage introuvable' using errcode = 'no_data_found';
  end if;
end;
$$;

-- Validation de toute la semaine d'un chantier ; renvoie le nombre de lignes.
create or replace function public.valider_pointages_semaine(p_chantier_id bigint, p_jour date)
returns integer language plpgsql security invoker set search_path = ''
as $$
declare v_nb integer;
begin
  update public.pointages set statut = 'valide'
  where chantier_id = p_chantier_id and statut = 'saisi'
    and jour >= date_trunc('week', p_jour::timestamp)::date
    and jour <  date_trunc('week', p_jour::timestamp)::date + 7;
  get diagnostics v_nb = row_count;
  return v_nb;
end;
$$;

-- Totaux par chantier et par semaine, sans détail par salarié : direction,
-- conducteur référent et chef du chantier. Le calcul contourne la RLS de
-- pointages, il est donc isolé dans private et vérifie lui-même le rôle.
-- RGPD : sur un chantier à un seul salarié, le total revient à un détail.
create or replace function private.totaux_pointage_chantier()
returns table (chantier_id bigint, semaine date, heures_saisies numeric, heures_validees numeric)
language sql stable security definer set search_path = ''
as $$
  select p.chantier_id, date_trunc('week', p.jour::timestamp)::date,
         sum(p.heures), coalesce(sum(p.heures) filter (where p.statut = 'valide'), 0)
  from public.pointages p
  where private.mon_role() = 'direction' or private.peut_pointer_chantier(p.chantier_id)
  group by 1, 2;
$$;
create or replace function public.totaux_pointage_chantier()
returns table (chantier_id bigint, semaine date, heures_saisies numeric, heures_validees numeric)
language sql stable security invoker set search_path = ''
as $$ select * from private.totaux_pointage_chantier(); $$;

-- Dépassements de 10 h par jour ou 48 h par semaine, tous chantiers confondus,
-- pour les salariés du chantier demandé. Seuils du Code du travail, accord de
-- branche du BTP à vérifier avec le client.
create or replace function private.alertes_duree_travail(p_chantier_id bigint, p_jour date)
returns table (salarie_id bigint, periode text, jour date, heures numeric)
language sql stable security definer set search_path = ''
as $$
  with lignes as (
    select p.salarie_id, p.jour, p.heures from public.pointages p
    where private.peut_pointer_chantier(p_chantier_id)
      and p.salarie_id in (select x.salarie_id from public.pointages x where x.chantier_id = p_chantier_id)
      and p.jour >= date_trunc('week', p_jour::timestamp)::date
      and p.jour <  date_trunc('week', p_jour::timestamp)::date + 7
  )
  select l.salarie_id, 'jour', l.jour, sum(l.heures) from lignes l group by 1, 3 having sum(l.heures) > 10
  union all
  select l.salarie_id, 'semaine', date_trunc('week', p_jour::timestamp)::date, sum(l.heures)
  from lignes l group by 1 having sum(l.heures) > 48;
$$;
create or replace function public.alertes_duree_travail(p_chantier_id bigint, p_jour date)
returns table (salarie_id bigint, periode text, jour date, heures numeric)
language sql stable security invoker set search_path = ''
as $$ select * from private.alertes_duree_travail(p_chantier_id, p_jour); $$;

-- -----------------------------------------------------------------------------
-- 9. Vues d'alerte et de synthèse (respectent la RLS de la personne connectée)
-- -----------------------------------------------------------------------------
create view public.taches_en_retard with (security_invoker = true) as
select t.id as tache_id, t.chantier_id, t.phase_id, t.libelle, t.statut,
       t.date_debut_prevue, t.date_fin_prevue,
       case when t.date_fin_prevue < private.aujourdhui() then 'fin_depassee' else 'debut_depasse' end as motif_retard,
       private.jours_ouvres_apres(
         case when t.date_fin_prevue < private.aujourdhui() then t.date_fin_prevue else t.date_debut_prevue end,
         private.aujourdhui()) as jours_retard
from public.taches t
join public.chantiers c on c.id = t.chantier_id and c.statut not in ('receptionne', 'clos')
where t.statut <> 'terminee'
  and (t.date_fin_prevue < private.aujourdhui()
       or (t.statut = 'a_faire' and t.date_debut_prevue < private.aujourdhui()));

-- Une ligne par paire d'affectations qui se chevauchent. Un chef de chantier ne
-- voit que les conflits internes à ses chantiers (il ne lit pas les autres).
create view public.conflits_affectation with (security_invoker = true) as
select a.salarie_id, s.nom, s.prenom,
       greatest(a.date_debut, b.date_debut) as date_debut,
       least(a.date_fin, b.date_fin)        as date_fin,
       a.id as affectation_1_id, a.chantier_id as chantier_1_id, a.tache_id as tache_1_id, a.creneau as creneau_1,
       b.id as affectation_2_id, b.chantier_id as chantier_2_id, b.tache_id as tache_2_id, b.creneau as creneau_2
from public.affectations_tache a
join public.affectations_tache b
  on b.salarie_id = a.salarie_id and b.id > a.id
 and b.date_debut <= a.date_fin and b.date_fin >= a.date_debut
 and (a.creneau = b.creneau or a.creneau = 'journee' or b.creneau = 'journee')
join public.taches ta on ta.id = a.tache_id and ta.statut <> 'terminee'
join public.taches tb on tb.id = b.tache_id and tb.statut <> 'terminee'
join public.salaries s on s.id = a.salarie_id;

-- Tâches dont les dates prévues ne respectent pas l'enchaînement (jours calendaires)
create view public.enchainements_non_respectes with (security_invoker = true) as
select e.id as enchainement_id, e.chantier_id, e.type_enchainement, e.decalage_jours,
       p.id as tache_precedente_id, p.libelle as tache_precedente,
       s.id as tache_suivante_id, s.libelle as tache_suivante
from public.enchainements_taches e
join public.taches p on p.id = e.tache_precedente_id
join public.taches s on s.id = e.tache_suivante_id
where case e.type_enchainement
  when 'fin_debut'   then s.date_debut_prevue <= p.date_fin_prevue + e.decalage_jours
  when 'debut_debut' then s.date_debut_prevue <  p.date_debut_prevue + e.decalage_jours
  when 'fin_fin'     then s.date_fin_prevue   <  p.date_fin_prevue + e.decalage_jours
end;

-- Synthèse par chantier pour le tableau de bord
create view public.v_synthese_chantiers with (security_invoker = true) as
select c.id as chantier_id, c.code, c.nom, c.ville, c.maitre_ouvrage, c.type_ouvrage, c.statut,
       c.conducteur_id, c.date_debut_prevue, c.date_fin_prevue,
       coalesce(ph.avancement_pct, 0) as avancement_pct,
       coalesce(ta.nb_taches, 0)   as nb_taches,
       coalesce(ta.nb_bloquees, 0) as nb_bloquees,
       coalesce(re.nb_retards, 0)  as nb_retards,
       (coalesce(re.nb_retards, 0) > 0
        or (c.statut not in ('receptionne', 'clos') and c.date_fin_prevue < private.aujourdhui())) as en_retard
from public.chantiers c
left join (
  select chantier_id,
         round(sum(avancement_pct * coalesce(date_fin_prevue - date_debut_prevue + 1, 1))::numeric
               / sum(coalesce(date_fin_prevue - date_debut_prevue + 1, 1)))::integer as avancement_pct
  from public.phases group by chantier_id) ph on ph.chantier_id = c.id
left join (
  select chantier_id, count(*) as nb_taches, count(*) filter (where statut = 'bloquee') as nb_bloquees
  from public.taches group by chantier_id) ta on ta.chantier_id = c.id
left join (
  select chantier_id, count(*) as nb_retards
  from public.taches_en_retard group by chantier_id) re on re.chantier_id = c.id;

-- -----------------------------------------------------------------------------
-- 10. Droits d'accès à l'API
--     Les nouveaux projets Supabase n'exposent plus les tables automatiquement :
--     tout est accordé explicitement. Rien pour anon (visiteur non connecté).
-- -----------------------------------------------------------------------------
revoke all on all tables in schema public from anon, authenticated;
grant select, insert, update, delete on
  public.salaries, public.sous_traitants, public.equipes, public.membres_equipe,
  public.chantiers, public.affectations_chantier, public.lots, public.phases,
  public.taches, public.enchainements_taches, public.affectations_tache,
  public.modeles_chantier, public.modeles_phases, public.modeles_taches, public.pointages
to authenticated;
grant select on
  public.v_planning_salaries, public.v_synthese_chantiers, public.taches_en_retard,
  public.conflits_affectation, public.enchainements_non_respectes
to authenticated;
grant all on all tables in schema public to service_role;

revoke execute on all functions in schema public from public, anon;
grant execute on function
  public.affecter_equipe(bigint, bigint, date, date, public.creneau_planning),
  public.creer_chantier_depuis_modele(bigint, text, text, date, date, text, text, text, text, bigint, bigint[]),
  public.lancer_chantier(bigint),
  public.valider_pointage(bigint),
  public.valider_pointages_semaine(bigint, date),
  public.totaux_pointage_chantier(),
  public.alertes_duree_travail(bigint, date)
to authenticated;

revoke execute on all functions in schema private from public, anon, authenticated;
grant execute on function
  private.mon_salarie_id(), private.mon_role(), private.lecture_tous_chantiers(),
  private.vision_globale(), private.est_sur_chantier(bigint), private.peut_voir_chantier(bigint),
  private.peut_gerer_chantier(bigint), private.peut_planifier_chantier(bigint),
  private.est_encadrement(), private.partage_un_chantier(bigint),
  private.est_conducteur_referent(bigint), private.peut_pointer_chantier(bigint),
  private.chantier_ferme(bigint), private.aujourdhui(), private.jour_ouvre_suivant(date),
  private.fin_jours_ouvres(date, integer), private.jours_ouvres_apres(date, date),
  private.totaux_pointage_chantier(), private.alertes_duree_travail(bigint, date)
to authenticated;

-- -----------------------------------------------------------------------------
-- 11. Modèles livrés par défaut (cahier des charges, durées en semaines)
-- -----------------------------------------------------------------------------
do $$
declare
  m record;
  p record;
  v_modele bigint;
  v_phase bigint;
begin
  for m in select * from (values
      ('Maison individuelle',              array[1,2,3,4,5,6,7,8]),
      ('Bâtiment collectif ou ERP',        array[1,2,3,4,5,6,7,8]),
      ('Bâtiment agricole ou industriel',  array[1,2,3,5,6,8]),
      ('Dallage industriel',               array[1,2,4,5,8])) as x(type_ouvrage, phases)
  loop
    insert into public.modeles_chantier (libelle, type_ouvrage)
    values ('Modèle ' || m.type_ouvrage, m.type_ouvrage) returning id into v_modele;
    for p in select * from (values
        (1, 'Installation et terrassement', 'Installation de chantier', 1, 'Clôture et base vie', 3, 'Raccordements provisoires', 2),
        (2, 'Installation et terrassement', 'Terrassement',             1, 'Décapage terre végétale', 2, 'Fouilles en rigole', 3),
        (3, 'Infrastructure', 'Fondations',            2, 'Ferraillage des semelles', 5, 'Coulage béton des semelles', 5),
        (4, 'Infrastructure', 'Réseaux sous dallage',  1, 'Pose réseaux EU / EV', 3, 'Remblai et compactage', 2),
        (5, 'Infrastructure', 'Dallage',               1, 'Hérisson et polyane', 3, 'Coulage du dallage', 2),
        (6, 'Superstructure', 'Élévation des murs',    3, 'Murs en blocs béton', 10, 'Chaînages et linteaux', 5),
        (7, 'Superstructure', 'Planchers',             2, 'Pose poutrelles et hourdis', 6, 'Coulage dalle de compression', 4),
        (8, 'Réception', 'Réception gros œuvre',       1, 'Contrôle et levée des réserves', 4, 'PV de réception gros œuvre', 1)
      ) as y(n, lot, libelle, semaines, t1, d1, t2, d2)
      where n = any (m.phases) order by n
    loop
      insert into public.modeles_phases (modele_id, lot_libelle, libelle, ordre, duree_semaines)
      values (v_modele, p.lot, p.libelle, p.n, p.semaines) returning id into v_phase;
      insert into public.modeles_taches (modele_phase_id, libelle, ordre, duree_jours)
      values (v_phase, p.t1, 1, p.d1), (v_phase, p.t2, 2, p.d2);
    end loop;
  end loop;
end $$;
