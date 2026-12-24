-- =============================================================================
-- Gestion de chantiers gros œuvre — Schéma v1 (priorité 1)
-- Chantiers, lots, phases, tâches, affectations des salariés, planning
-- Cible : Supabase (PostgreSQL 15+), RLS par rôle
--
-- Version 1.1 (19/12/2026) : réponses reçues intégrées (direction modifie
-- la structure, enchaînements, demi-journées, équipes, intérimaires,
-- sous-traitants).
-- Statut : PROPOSITION, non appliquée. À relire avant toute migration.
-- Les hypothèses sont marquées [H] et reprises dans la note de conception.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0. Types énumérés
-- -----------------------------------------------------------------------------

-- [H1] Un salarié a un seul rôle applicatif à la fois, le même sur tous ses
--      chantiers (confirmé le 19/12 : pas de cumul de rôles).
create type public.role_salarie as enum (
  'administrateur',
  'direction',
  'conducteur_travaux',
  'chef_chantier',
  'ouvrier'
);

create type public.statut_chantier as enum (
  'en_preparation',   -- études, préparation de chantier
  'en_cours',
  'suspendu',         -- arrêt intempéries, attente OS, etc.
  'receptionne',      -- réception prononcée, levée des réserves en cours
  'clos'              -- réserves levées, DOE remis
);

-- Personnel interne ou intérimaire (planifié nominativement)
create type public.type_contrat as enum (
  'salarie',
  'interimaire'
);

-- Créneau d'une affectation, appliqué à chaque jour de la période
create type public.creneau_planning as enum (
  'journee',
  'matin',
  'apres_midi'
);

-- Lien d'enchaînement entre deux tâches (diagramme de Gantt)
create type public.type_enchainement as enum (
  'fin_debut',    -- B commence quand A est finie (cas courant)
  'debut_debut',  -- B commence quand A commence
  'fin_fin'       -- B finit quand A finit
);

create type public.statut_avancement as enum (
  'a_faire',
  'en_cours',
  'bloquee',
  'terminee'
);

-- -----------------------------------------------------------------------------
-- 1. Tables
-- -----------------------------------------------------------------------------

-- Personnel planifiable : salariés de l'entreprise ET intérimaires
-- (type_contrat). Les sous-traitants sont des entreprises : table à part.
-- [H2] Un salarié n'a pas forcément de compte (ouvrier sans smartphone) :
--      utilisateur_id est donc facultatif. Le planning fonctionne quand même.
-- [H3] Une base par entreprise cliente (confirmé : chaque client a
--      sa propre instance), donc pas de colonne entreprise_id.
-- RGPD : données personnelles de salariés (nom, téléphone). Base légale :
--        exécution du contrat de travail / intérêt légitime. Minimiser les champs.
create table public.salaries (
  id               bigint generated always as identity primary key,
  utilisateur_id   uuid unique references auth.users (id) on delete set null,
  nom              text not null,
  prenom           text not null,
  role             public.role_salarie not null default 'ouvrier',
  type_contrat     public.type_contrat not null default 'salarie',
  agence_interim   text,          -- renseignée pour un intérimaire uniquement
  qualification    text,          -- ex. « coffreur-bancheur N3P2 », « maçon N2 »
  telephone_pro    text,          -- RGPD : professionnel uniquement
  actif            boolean not null default true,
  cree_le          timestamptz not null default now(),
  modifie_le       timestamptz not null default now(),
  constraint salaries_agence_ck
    check (agence_interim is null or type_contrat = 'interimaire')
);

-- Sous-traitants (entreprises). Planifiés en tant qu'entreprise avec un
-- effectif prévu, pas nominativement.
-- RGPD : nom et téléphone du contact = données personnelles (contact pro).
create table public.sous_traitants (
  id               bigint generated always as identity primary key,
  raison_sociale   text not null,
  siret            text unique check (siret is null or siret ~ '^[0-9]{14}$'),
  specialite       text,          -- ex. « étanchéité », « ferraillage »
  contact_nom      text,
  contact_telephone text,
  actif            boolean not null default true,
  cree_le          timestamptz not null default now(),
  modifie_le       timestamptz not null default now()
);

-- Équipes nommées (« équipe coffrage »), permanentes dans l'entreprise.
create table public.equipes (
  id               bigint generated always as identity primary key,
  nom              text not null unique,
  chef_equipe_id   bigint references public.salaries (id) on delete set null,
  actif            boolean not null default true,
  cree_le          timestamptz not null default now(),
  modifie_le       timestamptz not null default now()
);

create table public.membres_equipe (
  equipe_id        bigint not null references public.equipes (id) on delete cascade,
  salarie_id       bigint not null references public.salaries (id) on delete cascade,
  primary key (equipe_id, salarie_id)
);

create table public.chantiers (
  id                  bigint generated always as identity primary key,
  code                text not null unique,          -- ex. « 2026-014 »
  nom                 text not null,
  maitre_ouvrage      text,                           -- [H4] texte libre en v1
  adresse             text,
  code_postal         text,
  ville               text,
  statut              public.statut_chantier not null default 'en_preparation',
  conducteur_id       bigint references public.salaries (id) on delete restrict,
  date_debut_prevue   date,
  date_fin_prevue     date,
  date_debut_reelle   date,
  date_fin_reelle     date,
  cree_le             timestamptz not null default now(),
  modifie_le          timestamptz not null default now(),
  constraint chantiers_dates_prevues_ck
    check (date_fin_prevue is null or date_debut_prevue is null or date_fin_prevue >= date_debut_prevue),
  constraint chantiers_dates_reelles_ck
    check (date_fin_reelle is null or date_debut_reelle is null or date_fin_reelle >= date_debut_reelle)
);

-- Équipe du chantier : qui est affecté à quel chantier, sur quelle période.
-- Sert aussi de base à la RLS (on voit les chantiers où l'on est affecté).
-- Le rôle sur le chantier est celui de la fiche salarié (pas de cumul de rôles).
create table public.affectations_chantier (
  id                bigint generated always as identity primary key,
  chantier_id       bigint not null references public.chantiers (id) on delete cascade,
  salarie_id        bigint not null references public.salaries (id) on delete restrict,
  date_debut        date,
  date_fin          date,
  cree_le           timestamptz not null default now(),
  constraint affectations_chantier_unique unique (chantier_id, salarie_id),
  constraint affectations_chantier_dates_ck
    check (date_fin is null or date_debut is null or date_fin >= date_debut)
);

-- Lots du marché (ex. 02 Gros œuvre, 03 VRD...).
create table public.lots (
  id           bigint generated always as identity primary key,
  chantier_id  bigint not null references public.chantiers (id) on delete cascade,
  code         text not null,       -- ex. « 02 »
  libelle      text not null,       -- ex. « Gros œuvre »
  ordre        integer not null default 0,
  constraint lots_code_unique unique (chantier_id, code),
  constraint lots_id_chantier_unique unique (id, chantier_id)  -- pour les FK composites
);

-- Phases (ou étapes) : installation de chantier, terrassement, fondations,
-- élévation RDC, plancher haut RDC, etc.
-- [H5] Une phase appartient à un chantier et, facultativement, à un lot.
create table public.phases (
  id                 bigint generated always as identity primary key,
  chantier_id        bigint not null references public.chantiers (id) on delete cascade,
  lot_id             bigint,
  libelle            text not null,
  ordre              integer not null default 0,
  statut             public.statut_avancement not null default 'a_faire',
  avancement_pct     smallint not null default 0 check (avancement_pct between 0 and 100),
  date_debut_prevue  date,
  date_fin_prevue    date,
  date_debut_reelle  date,
  date_fin_reelle    date,
  cree_le            timestamptz not null default now(),
  modifie_le         timestamptz not null default now(),
  constraint phases_id_chantier_unique unique (id, chantier_id),
  -- Garantit que le lot appartient au même chantier que la phase
  constraint phases_lot_fk foreign key (lot_id, chantier_id)
    references public.lots (id, chantier_id) on delete restrict,
  constraint phases_dates_prevues_ck
    check (date_fin_prevue is null or date_debut_prevue is null or date_fin_prevue >= date_debut_prevue)
);

-- Tâches. chantier_id est dénormalisé pour la RLS (pas de jointure par ligne)
-- et sa cohérence avec la phase est garantie par la FK composite.
create table public.taches (
  id                 bigint generated always as identity primary key,
  chantier_id        bigint not null,
  phase_id           bigint not null,
  libelle            text not null,       -- ex. « Coffrage voiles R+1 axe A-C »
  description        text,                -- RGPD : pas de données personnelles ici
  ordre              integer not null default 0,
  statut             public.statut_avancement not null default 'a_faire',
  avancement_pct     smallint not null default 0 check (avancement_pct between 0 and 100),
  date_debut_prevue  date,
  date_fin_prevue    date,
  date_debut_reelle  date,
  date_fin_reelle    date,
  cree_le            timestamptz not null default now(),
  modifie_le         timestamptz not null default now(),
  constraint taches_id_chantier_unique unique (id, chantier_id),
  constraint taches_phase_fk foreign key (phase_id, chantier_id)
    references public.phases (id, chantier_id) on delete cascade,
  constraint taches_dates_prevues_ck
    check (date_fin_prevue is null or date_debut_prevue is null or date_fin_prevue >= date_debut_prevue)
);

-- Enchaînements entre tâches d'un même chantier (Gantt).
-- decalage_jours : délai (positif) ou recouvrement (négatif), ex. séchage béton.
create table public.enchainements_taches (
  id                    bigint generated always as identity primary key,
  chantier_id           bigint not null,
  tache_precedente_id   bigint not null,
  tache_suivante_id     bigint not null,
  type_enchainement     public.type_enchainement not null default 'fin_debut',
  decalage_jours        integer not null default 0,
  constraint enchainements_precedente_fk foreign key (tache_precedente_id, chantier_id)
    references public.taches (id, chantier_id) on delete cascade,
  constraint enchainements_suivante_fk foreign key (tache_suivante_id, chantier_id)
    references public.taches (id, chantier_id) on delete cascade,
  constraint enchainements_unique unique (tache_precedente_id, tache_suivante_id),
  constraint enchainements_pas_soi_meme_ck check (tache_precedente_id <> tache_suivante_id)
);

-- Affectation sur une tâche pendant une période : c'est le planning.
-- Soit un salarié / intérimaire (nominatif), soit un sous-traitant (effectif).
-- Le créneau (journée, matin, après-midi) s'applique à chaque jour de la période.
-- equipe_id garde la trace d'une affectation faite « en bloc » pour une équipe.
-- RGPD : c'est un planning prévisionnel, PAS un pointage. Les heures réellement
--        effectuées (pointage) sont volontairement hors de ce schéma.
create table public.affectations_tache (
  id                  bigint generated always as identity primary key,
  chantier_id         bigint not null,
  tache_id            bigint not null,
  salarie_id          bigint references public.salaries (id) on delete restrict,
  sous_traitant_id    bigint references public.sous_traitants (id) on delete restrict,
  effectif_prevu      smallint check (effectif_prevu is null or effectif_prevu > 0),
  equipe_id           bigint references public.equipes (id) on delete set null,
  date_debut          date not null,
  date_fin            date not null,
  creneau             public.creneau_planning not null default 'journee',
  heures_prevues_jour numeric(4,2) check (heures_prevues_jour is null or heures_prevues_jour between 0 and 12),
  cree_le             timestamptz not null default now(),
  modifie_le          timestamptz not null default now(),
  constraint affectations_tache_fk foreign key (tache_id, chantier_id)
    references public.taches (id, chantier_id) on delete cascade,
  constraint affectations_tache_dates_ck check (date_fin >= date_debut),
  constraint affectations_tache_qui_ck check (num_nonnulls(salarie_id, sous_traitant_id) = 1),
  constraint affectations_tache_effectif_ck check (effectif_prevu is null or sous_traitant_id is not null)
);

-- -----------------------------------------------------------------------------
-- 2. Index (FK + colonnes utilisées par la RLS et le planning)
-- -----------------------------------------------------------------------------
create index chantiers_conducteur_idx          on public.chantiers (conducteur_id);
create index affectations_chantier_salarie_idx on public.affectations_chantier (salarie_id, chantier_id);
create index phases_chantier_idx               on public.phases (chantier_id, ordre);
create index phases_lot_idx                    on public.phases (lot_id);
create index taches_chantier_idx               on public.taches (chantier_id);
create index taches_phase_idx                  on public.taches (phase_id, ordre);
create index affectations_tache_tache_idx      on public.affectations_tache (tache_id);
create index affectations_tache_chantier_idx   on public.affectations_tache (chantier_id);
create index affectations_tache_planning_idx   on public.affectations_tache (salarie_id, date_debut, date_fin);
create index affectations_tache_st_idx         on public.affectations_tache (sous_traitant_id, date_debut, date_fin);
create index affectations_tache_equipe_idx     on public.affectations_tache (equipe_id);
create index membres_equipe_salarie_idx        on public.membres_equipe (salarie_id);
create index equipes_chef_idx                  on public.equipes (chef_equipe_id);
create index enchainements_chantier_idx        on public.enchainements_taches (chantier_id);
create index enchainements_suivante_idx        on public.enchainements_taches (tache_suivante_id);

-- -----------------------------------------------------------------------------
-- 3. Horodatage modifie_le
-- -----------------------------------------------------------------------------
create or replace function public.maj_modifie_le()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.modifie_le := now();
  return new;
end;
$$;

create trigger salaries_modifie_le           before update on public.salaries           for each row execute function public.maj_modifie_le();
create trigger chantiers_modifie_le          before update on public.chantiers          for each row execute function public.maj_modifie_le();
create trigger phases_modifie_le             before update on public.phases             for each row execute function public.maj_modifie_le();
create trigger taches_modifie_le             before update on public.taches             for each row execute function public.maj_modifie_le();
create trigger sous_traitants_modifie_le     before update on public.sous_traitants     for each row execute function public.maj_modifie_le();
create trigger equipes_modifie_le            before update on public.equipes            for each row execute function public.maj_modifie_le();
create trigger affectations_tache_modifie_le before update on public.affectations_tache for each row execute function public.maj_modifie_le();

-- Un salarié planifié sur une tâche doit faire partie de l'équipe du chantier.
create or replace function public.verifier_salarie_dans_equipe()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.salarie_id is null then
    return new;  -- sous-traitant : pas de contrôle d'équipe
  end if;
  if not exists (
    select 1 from public.affectations_chantier ac
    where ac.chantier_id = new.chantier_id and ac.salarie_id = new.salarie_id
  ) then
    raise exception 'Le salarié % n''est pas affecté au chantier %', new.salarie_id, new.chantier_id
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

create trigger affectations_tache_equipe
  before insert or update of salarie_id, chantier_id on public.affectations_tache
  for each row execute function public.verifier_salarie_dans_equipe();

-- Refuse un enchaînement qui crée une boucle (A avant B avant A).
create or replace function public.verifier_enchainement_sans_boucle()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if exists (
    with recursive suite(tache_id) as (
      select new.tache_suivante_id
      union
      select e.tache_suivante_id
      from public.enchainements_taches e
      join suite on e.tache_precedente_id = suite.tache_id
    )
    select 1 from suite where tache_id = new.tache_precedente_id
  ) then
    raise exception 'Cet enchaînement crée une boucle entre les tâches % et %',
      new.tache_precedente_id, new.tache_suivante_id
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

create trigger enchainements_sans_boucle
  before insert or update on public.enchainements_taches
  for each row execute function public.verifier_enchainement_sans_boucle();

-- -----------------------------------------------------------------------------
-- 4. Fonctions d'aide à la RLS (schéma privé, non exposé par l'API)
--    SECURITY DEFINER : lisent salaries / affectations_chantier sans repasser
--    par leur propre RLS (évite la récursion), toujours à partir de auth.uid().
-- -----------------------------------------------------------------------------
create schema if not exists private;
grant usage on schema private to authenticated;

create or replace function private.mon_salarie_id()
returns bigint
language sql stable security definer
set search_path = ''
as $$
  select s.id from public.salaries s
  where s.utilisateur_id = (select auth.uid()) and s.actif;
$$;

create or replace function private.mon_role()
returns public.role_salarie
language sql stable security definer
set search_path = ''
as $$
  select s.role from public.salaries s
  where s.utilisateur_id = (select auth.uid()) and s.actif;
$$;

-- Lecture de tous les chantiers : administrateur, direction, et conducteurs de
-- travaux (consultation des chantiers des collègues pour les remplacements,
-- confirmé le 19/12).
create or replace function private.lecture_tous_chantiers()
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(private.mon_role() in ('administrateur', 'direction', 'conducteur_travaux'), false);
$$;

-- Administrateur ou direction : vision globale
create or replace function private.vision_globale()
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(private.mon_role() in ('administrateur', 'direction'), false);
$$;

-- Le salarié connecté fait-il partie du chantier (équipe ou conducteur) ?
create or replace function private.est_sur_chantier(p_chantier_id bigint)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.affectations_chantier ac
    where ac.chantier_id = p_chantier_id and ac.salarie_id = private.mon_salarie_id()
  ) or exists (
    select 1 from public.chantiers c
    where c.id = p_chantier_id and c.conducteur_id = private.mon_salarie_id()
  );
$$;

create or replace function private.peut_voir_chantier(p_chantier_id bigint)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select private.lecture_tous_chantiers() or private.est_sur_chantier(p_chantier_id);
$$;

-- Gestion complète du chantier (structure lots/phases/tâches, équipe)
-- [H7] administrateur, direction (confirmé), ou conducteur de
--      travaux sur SES chantiers.
create or replace function private.peut_gerer_chantier(p_chantier_id bigint)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select private.mon_role() in ('administrateur', 'direction')
      or (private.mon_role() = 'conducteur_travaux' and private.est_sur_chantier(p_chantier_id));
$$;

-- Planification (tâches + affectations des salariés)
-- [H8] en plus : le chef de chantier sur SES chantiers.
create or replace function private.peut_planifier_chantier(p_chantier_id bigint)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select private.peut_gerer_chantier(p_chantier_id)
      or (private.mon_role() = 'chef_chantier' and private.est_sur_chantier(p_chantier_id));
$$;

-- Encadrement : tous les rôles sauf ouvrier
create or replace function private.est_encadrement()
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(private.mon_role() <> 'ouvrier', false);
$$;

-- Deux salariés partagent-ils au moins un chantier ? (annuaire de l'équipe)
create or replace function private.partage_un_chantier(p_salarie_id bigint)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.affectations_chantier moi
    join public.affectations_chantier autre on autre.chantier_id = moi.chantier_id
    where moi.salarie_id = private.mon_salarie_id() and autre.salarie_id = p_salarie_id
  );
$$;

revoke execute on all functions in schema private from public, anon;
grant execute on all functions in schema private to authenticated;

-- -----------------------------------------------------------------------------
-- 5. Droits de base : rien pour anon, tout passe par la RLS pour authenticated
-- -----------------------------------------------------------------------------
revoke all on public.salaries, public.chantiers, public.affectations_chantier,
              public.lots, public.phases, public.taches, public.affectations_tache,
              public.sous_traitants, public.equipes, public.membres_equipe,
              public.enchainements_taches
  from anon;

alter table public.sous_traitants        enable row level security;
alter table public.equipes               enable row level security;
alter table public.membres_equipe        enable row level security;
alter table public.enchainements_taches  enable row level security;

alter table public.salaries              enable row level security;
alter table public.chantiers             enable row level security;
alter table public.affectations_chantier enable row level security;
alter table public.lots                  enable row level security;
alter table public.phases                enable row level security;
alter table public.taches                enable row level security;
alter table public.affectations_tache    enable row level security;

-- -----------------------------------------------------------------------------
-- 6. Règles RLS
-- -----------------------------------------------------------------------------

-- ---- salaries ---------------------------------------------------------------
-- Lecture : admin, direction, conducteurs et chefs voient tous les salariés
--           (pour composer les équipes) ; un ouvrier voit sa fiche et celles
--           de ses collègues de chantier.
-- Écriture : administrateur uniquement (empêche toute auto-promotion de rôle).
create policy salaries_lecture on public.salaries
  for select to authenticated
  using (
    (select private.mon_role()) in ('administrateur', 'direction', 'conducteur_travaux', 'chef_chantier')
    or utilisateur_id = (select auth.uid())
    or private.partage_un_chantier(id)
  );

create policy salaries_ecriture_admin on public.salaries
  for all to authenticated
  using ((select private.mon_role()) = 'administrateur')
  with check ((select private.mon_role()) = 'administrateur');

-- ---- chantiers --------------------------------------------------------------
create policy chantiers_lecture on public.chantiers
  for select to authenticated
  using (
    (select private.lecture_tous_chantiers())
    or conducteur_id = (select private.mon_salarie_id())  -- direct : visible dès l'insertion
    or private.est_sur_chantier(id)
  );

-- Création : le conducteur de travaux crée ses chantiers (confirmé
-- le 19/12) ; admin et direction peuvent aussi en créer.
create policy chantiers_creation on public.chantiers
  for insert to authenticated
  with check (
    (select private.vision_globale())
    or ((select private.mon_role()) = 'conducteur_travaux'
        and conducteur_id = (select private.mon_salarie_id()))
  );

-- Modification : admin, direction, conducteur sur ses chantiers.
-- [H9] Un conducteur ne peut pas se retirer le chantier (conducteur_id reste lui)
--      ni le confier à un autre : c'est la direction qui réattribue.
create policy chantiers_modification on public.chantiers
  for update to authenticated
  using ((select private.vision_globale()) or private.peut_gerer_chantier(id))
  with check (
    (select private.vision_globale())
    or conducteur_id = (select private.mon_salarie_id())
  );

-- Suppression : administrateur uniquement (préférer statut = 'clos').
create policy chantiers_suppression on public.chantiers
  for delete to authenticated
  using ((select private.mon_role()) = 'administrateur');

-- ---- affectations_chantier (équipe) ------------------------------------------
create policy affectations_chantier_lecture on public.affectations_chantier
  for select to authenticated
  using (private.peut_voir_chantier(chantier_id));

create policy affectations_chantier_ecriture on public.affectations_chantier
  for all to authenticated
  using ((select private.vision_globale()) or private.peut_gerer_chantier(chantier_id))
  with check ((select private.vision_globale()) or private.peut_gerer_chantier(chantier_id));

-- ---- lots -------------------------------------------------------------------
create policy lots_lecture on public.lots
  for select to authenticated
  using (private.peut_voir_chantier(chantier_id));

create policy lots_ecriture on public.lots
  for all to authenticated
  using (private.peut_gerer_chantier(chantier_id))
  with check (private.peut_gerer_chantier(chantier_id));

-- ---- phases -----------------------------------------------------------------
create policy phases_lecture on public.phases
  for select to authenticated
  using (private.peut_voir_chantier(chantier_id));

create policy phases_ecriture on public.phases
  for all to authenticated
  using (private.peut_gerer_chantier(chantier_id))
  with check (private.peut_gerer_chantier(chantier_id));

-- ---- taches -----------------------------------------------------------------
-- Lecture : toute personne qui voit le chantier (l'ouvrier voit les tâches de
-- ses chantiers pour comprendre l'enchaînement).
create policy taches_lecture on public.taches
  for select to authenticated
  using (private.peut_voir_chantier(chantier_id));

-- Écriture : admin, conducteur et chef de chantier sur leurs chantiers.
-- [H10] L'ouvrier est en lecture seule en v1 (pas de déclaration d'avancement).
create policy taches_ecriture on public.taches
  for all to authenticated
  using (private.peut_planifier_chantier(chantier_id))
  with check (private.peut_planifier_chantier(chantier_id));

-- ---- affectations_tache (planning) ------------------------------------------
-- Lecture : admin, direction, conducteurs (tous chantiers), chef sur ses
-- chantiers, et l'ouvrier pour SES propres affectations uniquement (RGPD).
create policy affectations_tache_lecture on public.affectations_tache
  for select to authenticated
  using (
    (select private.lecture_tous_chantiers())
    or private.peut_planifier_chantier(chantier_id)
    or salarie_id = (select private.mon_salarie_id())
  );

create policy affectations_tache_ecriture on public.affectations_tache
  for all to authenticated
  using (private.peut_planifier_chantier(chantier_id))
  with check (private.peut_planifier_chantier(chantier_id));

-- ---- enchainements_taches ---------------------------------------------------
create policy enchainements_lecture on public.enchainements_taches
  for select to authenticated
  using (private.peut_voir_chantier(chantier_id));

create policy enchainements_ecriture on public.enchainements_taches
  for all to authenticated
  using (private.peut_planifier_chantier(chantier_id))
  with check (private.peut_planifier_chantier(chantier_id));

-- ---- sous_traitants ---------------------------------------------------------
-- Lecture : encadrement. Écriture : admin, direction, conducteurs.
create policy sous_traitants_lecture on public.sous_traitants
  for select to authenticated
  using ((select private.est_encadrement()));

create policy sous_traitants_ecriture on public.sous_traitants
  for all to authenticated
  using ((select private.lecture_tous_chantiers()))
  with check ((select private.lecture_tous_chantiers()));

-- ---- equipes, membres_equipe ------------------------------------------------
-- Lecture : encadrement, et l'ouvrier pour les équipes dont il est membre.
-- Écriture : encadrement (admin, direction, conducteurs, chefs de chantier).
create policy equipes_lecture on public.equipes
  for select to authenticated
  using (
    (select private.est_encadrement())
    or exists (select 1 from public.membres_equipe m
               where m.equipe_id = equipes.id and m.salarie_id = (select private.mon_salarie_id()))
  );

create policy equipes_ecriture on public.equipes
  for all to authenticated
  using ((select private.est_encadrement()))
  with check ((select private.est_encadrement()));

create policy membres_equipe_lecture on public.membres_equipe
  for select to authenticated
  using ((select private.est_encadrement()) or salarie_id = (select private.mon_salarie_id()));

create policy membres_equipe_ecriture on public.membres_equipe
  for all to authenticated
  using ((select private.est_encadrement()))
  with check ((select private.est_encadrement()));

-- -----------------------------------------------------------------------------
-- 7. Vue planning (respecte la RLS de l'appelant)
-- -----------------------------------------------------------------------------
create view public.v_planning_salaries
with (security_invoker = true) as
select
  at.id               as affectation_id,
  at.salarie_id,
  s.nom,
  s.prenom,
  s.qualification,
  s.type_contrat,
  at.sous_traitant_id,
  st.raison_sociale   as sous_traitant,
  at.effectif_prevu,
  at.equipe_id,
  e.nom               as equipe_nom,
  at.date_debut,
  at.date_fin,
  at.creneau,
  at.heures_prevues_jour,
  c.id                as chantier_id,
  c.code              as chantier_code,
  c.nom               as chantier_nom,
  p.id                as phase_id,
  p.libelle           as phase_libelle,
  t.id                as tache_id,
  t.libelle           as tache_libelle,
  t.statut            as tache_statut
from public.affectations_tache at
left join public.salaries       s  on s.id  = at.salarie_id
left join public.sous_traitants st on st.id = at.sous_traitant_id
left join public.equipes        e  on e.id  = at.equipe_id
join public.taches    t on t.id = at.tache_id
join public.phases    p on p.id = t.phase_id
join public.chantiers c on c.id = at.chantier_id;

revoke all on public.v_planning_salaries from anon;

-- -----------------------------------------------------------------------------
-- 8. Affectation d'une équipe en bloc
--    Crée une ligne de planning par membre actif de l'équipe (equipe_id gardé
--    en trace). SECURITY INVOKER : la RLS de l'appelant s'applique, et le
--    contrôle « membre de l'équipe du chantier » aussi.
-- -----------------------------------------------------------------------------
create or replace function public.affecter_equipe(
  p_tache_id   bigint,
  p_equipe_id  bigint,
  p_date_debut date,
  p_date_fin   date,
  p_creneau    public.creneau_planning default 'journee'
)
returns setof public.affectations_tache
language sql
security invoker
set search_path = ''
as $$
  insert into public.affectations_tache
    (chantier_id, tache_id, salarie_id, equipe_id, date_debut, date_fin, creneau)
  select t.chantier_id, t.id, m.salarie_id, p_equipe_id, p_date_debut, p_date_fin, p_creneau
  from public.taches t
  join public.membres_equipe m on m.equipe_id = p_equipe_id
  join public.salaries s on s.id = m.salarie_id and s.actif
  where t.id = p_tache_id
  returning *;
$$;

revoke execute on function public.affecter_equipe(bigint, bigint, date, date, public.creneau_planning) from public, anon;
grant execute on function public.affecter_equipe(bigint, bigint, date, date, public.creneau_planning) to authenticated;
