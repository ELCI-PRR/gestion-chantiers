-- Installation complète (v1.1 + v1.2 + v1.3) à coller dans l'éditeur SQL d'un projet Supabase VIDE.
-- Fichier assemblé à partir de supabase/migrations : ne pas le modifier directement.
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
-- =============================================================================
-- Gestion de chantiers gros œuvre : schéma v1.3 (phases 2 à 5 du plan)
-- Terrain, approvisionnement, suivi économique, planning avancé, situations.
-- À exécuter après la v1.2. PROPOSITION à relire : les hypothèses sont notées [H].
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Fonctions d'aide
-- -----------------------------------------------------------------------------

-- Suivi du chantier (journal, réserves, approvisionnement) : tout l'encadrement
-- qui voit le chantier. L'ouvrier n'y a pas accès.
create or replace function private.lit_suivi_chantier(p_chantier_id bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
  select private.lecture_tous_chantiers() or coalesce(private.peut_planifier_chantier(p_chantier_id), false);
$$;

-- Montants : direction et conducteurs de travaux seulement.
create or replace function private.voit_finances()
returns boolean language sql stable security definer set search_path = ''
as $$ select coalesce(private.mon_role() in ('direction', 'conducteur_travaux'), false); $$;

create or replace function private.gere_finances(p_chantier_id bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
  select coalesce(private.mon_role() = 'direction', false)
      or coalesce(private.est_conducteur_referent(p_chantier_id), false);
$$;

-- Inscrit l'auteur dans la colonne donnée en argument ; elle n'est plus modifiable ensuite.
create or replace function private.signer()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if (select auth.uid()) is null then
    return new;
  end if;
  if tg_op = 'INSERT' then
    return jsonb_populate_record(new, jsonb_build_object(tg_argv[0], private.mon_salarie_id()));
  end if;
  return jsonb_populate_record(new, jsonb_build_object(tg_argv[0], to_jsonb(old) -> tg_argv[0]));
end;
$$;

-- Les dates prévues d'une phase suivent celles de ses tâches.
create or replace function private.recalculer_phase(p_phase_id bigint)
returns void language sql security definer set search_path = ''
as $$
  update public.phases p set
    avancement_pct = t.pct,
    statut = t.statut,
    date_debut_prevue = coalesce(t.debut_prevu, p.date_debut_prevue),
    date_fin_prevue = coalesce(t.fin_prevue, p.date_fin_prevue),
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
      min(date_debut_prevue) as debut_prevu,
      greatest(max(date_fin_prevue), min(date_debut_prevue)) as fin_prevue,
      min(date_debut_reelle) as debut,
      max(date_fin_reelle) as fin
    from (select ta.*, coalesce(ta.date_fin_prevue - ta.date_debut_prevue + 1, 1) as duree
          from public.taches ta where ta.phase_id = p_phase_id) x
    having count(*) > 0
  ) t
  where p.id = p_phase_id;
$$;

-- -----------------------------------------------------------------------------
-- 2. Phase 2 : journal de chantier, réserves, photos
-- -----------------------------------------------------------------------------
create type public.meteo_chantier as enum ('ensoleille', 'couvert', 'pluie', 'gel', 'neige', 'vent_fort');
create type public.type_reserve as enum ('interne', 'opr');
create type public.statut_reserve as enum ('ouverte', 'levee_declaree', 'levee_validee');

-- RGPD : effectif en nombre, pas de nom de salarié dans le texte.
create table public.journal_chantier (
  id           bigint generated always as identity primary key,
  chantier_id  bigint not null references public.chantiers (id) on delete cascade,
  jour         date not null,
  meteo        public.meteo_chantier not null,
  intemperie   boolean not null default false,   -- arrêt de travail pour intempéries
  effectif     smallint not null default 0 check (effectif >= 0),
  evenements   text not null check (length(trim(evenements)) > 0),
  saisi_par    bigint references public.salaries (id) on delete restrict,
  cree_le      timestamptz not null default now(),
  modifie_le   timestamptz not null default now(),
  constraint journal_jour_unique unique (chantier_id, jour),
  constraint journal_id_chantier_unique unique (id, chantier_id)
);
create index journal_saisi_par_idx on public.journal_chantier (saisi_par);

create table public.reserves (
  id            bigint generated always as identity primary key,
  chantier_id   bigint not null references public.chantiers (id) on delete cascade,
  lot_id        bigint,
  type_reserve  public.type_reserve not null default 'interne',
  localisation  text not null,
  description   text not null check (length(trim(description)) > 0),
  statut        public.statut_reserve not null default 'ouverte',
  echeance      date,
  ouverte_par   bigint references public.salaries (id) on delete restrict,
  ouverte_le    timestamptz not null default now(),
  declaree_par  bigint references public.salaries (id) on delete restrict,
  declaree_le   timestamptz,
  validee_par   bigint references public.salaries (id) on delete restrict,
  validee_le    timestamptz,
  constraint reserves_id_chantier_unique unique (id, chantier_id),
  constraint reserves_lot_fk foreign key (lot_id, chantier_id) references public.lots (id, chantier_id)
);
create index reserves_chantier_idx on public.reserves (chantier_id, statut);
create index reserves_lot_idx on public.reserves (lot_id);

-- RGPD : pas de visage reconnaissable ; l'application efface la position GPS du
-- fichier avant l'envoi. Fichiers dans un espace privé (bucket « photos »).
create table public.photos (
  id           bigint generated always as identity primary key,
  chantier_id  bigint not null references public.chantiers (id) on delete restrict,
  journal_id   bigint,
  reserve_id   bigint,
  tache_id     bigint,
  chemin       text not null unique,      -- « <chantier_id>/<uuid>.jpg »
  legende      text,
  ajoutee_par  bigint references public.salaries (id) on delete restrict,
  ajoutee_le   timestamptz not null default now(),
  constraint photos_journal_fk foreign key (journal_id, chantier_id) references public.journal_chantier (id, chantier_id) on delete cascade,
  constraint photos_reserve_fk foreign key (reserve_id, chantier_id) references public.reserves (id, chantier_id) on delete cascade,
  constraint photos_tache_fk foreign key (tache_id, chantier_id) references public.taches (id, chantier_id) on delete cascade,
  constraint photos_rattachement_ck check (num_nonnulls(journal_id, reserve_id, tache_id) = 1),
  constraint photos_chemin_ck check (chemin like chantier_id::text || '/%')
);
create index photos_journal_idx on public.photos (journal_id);
create index photos_reserve_idx on public.photos (reserve_id);
create index photos_tache_idx on public.photos (tache_id);
create index photos_chantier_idx on public.photos (chantier_id);

create trigger journal_modifie_le before update on public.journal_chantier
  for each row execute function public.maj_modifie_le();
create trigger journal_auteur before insert or update on public.journal_chantier
  for each row execute function private.signer('saisi_par');
create trigger photos_auteur before insert or update on public.photos
  for each row execute function private.signer('ajoutee_par');

-- Réserve : ouverte par le conducteur ou le chef, levée déclarée par le chef,
-- validée (ou refusée) par le conducteur référent.
create or replace function private.controler_reserve()
returns trigger language plpgsql set search_path = ''
as $$
declare v_moi bigint := private.mon_salarie_id();
begin
  if (select auth.uid()) is null then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.statut := 'ouverte';
    new.ouverte_par := v_moi;    new.ouverte_le := now();
    new.declaree_par := null;    new.declaree_le := null;
    new.validee_par := null;     new.validee_le := null;
    return new;
  end if;
  new.ouverte_par := old.ouverte_par;    new.ouverte_le := old.ouverte_le;
  new.declaree_par := old.declaree_par;  new.declaree_le := old.declaree_le;
  new.validee_par := old.validee_par;    new.validee_le := old.validee_le;
  if new.statut = old.statut then
    if old.statut = 'levee_validee' then
      raise exception 'La levée de cette réserve est validée : elle n''est plus modifiable' using errcode = 'check_violation';
    end if;
    return new;
  end if;
  if old.statut = 'ouverte' and new.statut = 'levee_declaree' then
    if private.mon_role() is distinct from 'chef_chantier' then
      raise exception 'Le chef de chantier déclare la levée' using errcode = 'insufficient_privilege';
    end if;
    new.declaree_par := v_moi;  new.declaree_le := now();
  elsif old.statut = 'levee_declaree' and new.statut in ('levee_validee', 'ouverte') then
    if not private.est_conducteur_referent(old.chantier_id) then
      raise exception 'Le conducteur de travaux du chantier valide ou refuse la levée' using errcode = 'insufficient_privilege';
    end if;
    if new.statut = 'levee_validee' then
      new.validee_par := v_moi;  new.validee_le := now();
    else
      new.declaree_par := null;  new.declaree_le := null;
    end if;
  else
    raise exception 'Changement de statut impossible pour cette réserve' using errcode = 'check_violation';
  end if;
  return new;
end;
$$;
create trigger reserves_controle before insert or update on public.reserves
  for each row execute function private.controler_reserve();

-- L'ouvrier peut ajouter une photo à une tâche où il est planifié.
create or replace function private.est_planifie_sur_tache(p_tache_id bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.affectations_tache
                 where tache_id = p_tache_id and salarie_id = private.mon_salarie_id());
$$;

-- Premier dossier du chemin = identifiant du chantier (nul si le format est faux)
create or replace function private.chantier_du_chemin(p_chemin text)
returns bigint language sql immutable set search_path = ''
as $$ select case when p_chemin ~ '^[0-9]{1,15}/[^/]+$' then split_part(p_chemin, '/', 1)::bigint end; $$;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('photos', 'photos', false, 5242880, array['image/jpeg'])
on conflict (id) do nothing;

create policy photos_fichiers_lecture on storage.objects
  for select to authenticated
  using (bucket_id = 'photos' and (
    private.lit_suivi_chantier(private.chantier_du_chemin(name))
    or exists (select 1 from public.photos p where p.chemin = name
               and p.ajoutee_par = (select private.mon_salarie_id()))));
create policy photos_fichiers_ajout on storage.objects
  for insert to authenticated
  with check (bucket_id = 'photos'
    and coalesce(private.est_sur_chantier(private.chantier_du_chemin(name))
                 or private.peut_planifier_chantier(private.chantier_du_chemin(name)), false));
create policy photos_fichiers_suppression on storage.objects
  for delete to authenticated
  using (bucket_id = 'photos' and coalesce(private.peut_planifier_chantier(private.chantier_du_chemin(name)), false));

-- -----------------------------------------------------------------------------
-- 3. Phase 3 : approvisionnement et stock
--    [H] Le chef de chantier voit les montants des commandes de ses chantiers
--        (comme dans la maquette), mais pas les budgets ni la marge.
-- -----------------------------------------------------------------------------
create type public.statut_approvisionnement as enum ('a_commander', 'commande', 'livre', 'annule');

create table public.fournisseurs (
  id              bigint generated always as identity primary key,
  raison_sociale  text not null unique,
  specialite      text,
  contact_nom     text,          -- RGPD : contact professionnel uniquement
  contact_telephone text,
  actif           boolean not null default true,
  cree_le         timestamptz not null default now()
);

create table public.approvisionnements (
  id                     bigint generated always as identity primary key,
  chantier_id            bigint not null references public.chantiers (id) on delete cascade,
  phase_id               bigint not null,
  fournisseur_id         bigint references public.fournisseurs (id) on delete restrict,
  designation            text not null check (length(trim(designation)) > 0),
  quantite               numeric(12,2) not null check (quantite > 0),
  unite                  text not null,
  montant_ht             numeric(12,2) check (montant_ht >= 0),
  date_besoin            date not null,
  date_commande          date,
  date_livraison_prevue  date,
  date_livraison_reelle  date,
  statut                 public.statut_approvisionnement not null default 'a_commander',
  note                   text,
  demande_par            bigint references public.salaries (id) on delete restrict,
  cree_le                timestamptz not null default now(),
  modifie_le             timestamptz not null default now(),
  constraint approvisionnements_phase_fk foreign key (phase_id, chantier_id)
    references public.phases (id, chantier_id) on delete restrict
);
create index approvisionnements_chantier_idx on public.approvisionnements (chantier_id, date_besoin);
create index approvisionnements_phase_idx on public.approvisionnements (phase_id);
create index approvisionnements_fournisseur_idx on public.approvisionnements (fournisseur_id);

-- Entrées et sorties ; le stock est la somme des mouvements.
create table public.mouvements_stock (
  id                    bigint generated always as identity primary key,
  chantier_id           bigint not null references public.chantiers (id) on delete cascade,
  designation           text not null check (length(trim(designation)) > 0),
  unite                 text not null,
  quantite              numeric(12,2) not null check (quantite <> 0),   -- négatif = sortie
  approvisionnement_id  bigint references public.approvisionnements (id) on delete cascade,
  saisi_par             bigint references public.salaries (id) on delete restrict,
  saisi_le              timestamptz not null default now()
);
create index mouvements_stock_chantier_idx on public.mouvements_stock (chantier_id, designation);
create index mouvements_stock_appro_idx on public.mouvements_stock (approvisionnement_id);

create trigger approvisionnements_modifie_le before update on public.approvisionnements
  for each row execute function public.maj_modifie_le();
create trigger approvisionnements_auteur before insert or update on public.approvisionnements
  for each row execute function private.signer('demande_par');
create trigger mouvements_auteur before insert or update on public.mouvements_stock
  for each row execute function private.signer('saisi_par');

create or replace function private.controler_approvisionnement()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if (select auth.uid()) is not null then
      new.statut := 'a_commander';
      new.date_commande := null;
      new.date_livraison_reelle := null;
    end if;
    return new;
  end if;
  if old.statut in ('livre', 'annule') and (select auth.uid()) is not null then
    raise exception 'Cette ligne est livrée ou annulée : elle n''est plus modifiable' using errcode = 'check_violation';
  end if;
  if (select auth.uid()) is not null and old.statut <> 'a_commander'
     and not private.gere_finances(old.chantier_id)
     and (new.quantite, new.designation, new.unite) is distinct from (old.quantite, old.designation, old.unite) then
    raise exception 'La commande est passée : seul le conducteur ou la direction peut la modifier' using errcode = 'insufficient_privilege';
  end if;
  if (select auth.uid()) is not null and old.statut <> 'a_commander'
     and not private.gere_finances(old.chantier_id) and new.montant_ht is distinct from old.montant_ht then
    raise exception 'Seul le conducteur ou la direction modifie le montant d''une commande' using errcode = 'insufficient_privilege';
  end if;
  if new.statut <> old.statut then
    if not ((old.statut = 'a_commander' and new.statut in ('commande', 'annule'))
         or (old.statut = 'commande' and new.statut in ('livre', 'annule'))) then
      raise exception 'Changement de statut impossible pour cet approvisionnement' using errcode = 'check_violation';
    end if;
    if new.statut in ('commande', 'annule') and (select auth.uid()) is not null
       and not private.gere_finances(old.chantier_id) then
      raise exception 'Le conducteur du chantier ou la direction passe la commande' using errcode = 'insufficient_privilege';
    end if;
    if new.statut = 'commande' then
      new.date_commande := coalesce(new.date_commande, private.aujourdhui());
      new.date_livraison_prevue := coalesce(new.date_livraison_prevue, new.date_besoin);
    elsif new.statut = 'livre' then
      new.date_livraison_reelle := coalesce(new.date_livraison_reelle, private.aujourdhui());
    end if;
  end if;
  return new;
end;
$$;
create trigger approvisionnements_controle before insert or update on public.approvisionnements
  for each row execute function private.controler_approvisionnement();

-- La réception d'une livraison entre automatiquement en stock.
create or replace function private.entrer_en_stock()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if new.statut = 'livre' and old.statut <> 'livre' then
    insert into public.mouvements_stock (chantier_id, designation, unite, quantite, approvisionnement_id)
    values (new.chantier_id, new.designation, new.unite, new.quantite, new.id);
  end if;
  return null;
end;
$$;
create trigger approvisionnements_stock after update of statut on public.approvisionnements
  for each row execute function private.entrer_en_stock();

create view public.stock_chantier with (security_invoker = true) as
select chantier_id, designation, unite, sum(quantite) as quantite, max(saisi_le) as dernier_mouvement
from public.mouvements_stock group by chantier_id, designation, unite;

-- Un stock ne peut pas devenir négatif.
create or replace function private.controler_stock()
returns trigger language plpgsql set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended(new.chantier_id || '|' || new.designation || '|' || new.unite, 0));
  if new.quantite < 0 and coalesce((select sum(m.quantite) from public.mouvements_stock m
       where m.chantier_id = new.chantier_id and m.designation = new.designation and m.unite = new.unite), 0) + new.quantite < 0 then
    raise exception 'Stock insuffisant pour cette sortie' using errcode = 'check_violation';
  end if;
  return new;
end;
$$;
create trigger mouvements_controle before insert on public.mouvements_stock
  for each row execute function private.controler_stock();

-- -----------------------------------------------------------------------------
-- 4. Phase 4 : suivi économique
--    Montants hors taxes. RGPD : taux horaire moyen par qualification, jamais le
--    salaire d'une personne ; seuls des totaux sont restitués.
-- -----------------------------------------------------------------------------
create type public.nature_depense as enum ('materiaux', 'sous_traitance', 'location', 'frais_chantier');

-- Hors de la table chantiers, que le chef et l'ouvrier peuvent lire.
create table public.marches_chantier (
  chantier_id            bigint primary key references public.chantiers (id) on delete cascade,
  montant_ht             numeric(14,2) not null check (montant_ht >= 0),
  taux_retenue_garantie  numeric(4,2) not null default 5 check (taux_retenue_garantie between 0 and 5),
  modifie_le             timestamptz not null default now()
);

create table public.budgets_lot (
  lot_id              bigint primary key,
  chantier_id         bigint not null references public.chantiers (id) on delete cascade,
  debourse_prevu_ht   numeric(14,2) not null check (debourse_prevu_ht >= 0),
  reste_a_faire_ht    numeric(14,2) check (reste_a_faire_ht >= 0),   -- réestimation du conducteur, facultative
  modifie_le          timestamptz not null default now(),
  constraint budgets_lot_fk foreign key (lot_id, chantier_id) references public.lots (id, chantier_id) on delete cascade
);
create index budgets_lot_chantier_idx on public.budgets_lot (chantier_id);

create table public.taux_horaires (
  id             bigint generated always as identity primary key,
  qualification  text,                  -- nul = taux par défaut
  taux_ht        numeric(6,2) not null check (taux_ht > 0)
);
create unique index taux_horaires_qualification_idx on public.taux_horaires (lower(qualification)) nulls not distinct;

-- Dépenses qui ne passent pas par une commande de matériaux
create table public.depenses_chantier (
  id           bigint generated always as identity primary key,
  chantier_id  bigint not null references public.chantiers (id) on delete cascade,
  lot_id       bigint,
  nature       public.nature_depense not null,
  libelle      text not null,
  jour         date not null,
  montant_ht   numeric(12,2) not null check (montant_ht <> 0),   -- négatif = avoir
  saisi_par    bigint references public.salaries (id) on delete restrict,
  constraint depenses_lot_fk foreign key (lot_id, chantier_id) references public.lots (id, chantier_id)
);
create index depenses_chantier_idx on public.depenses_chantier (chantier_id);
create index depenses_lot_idx on public.depenses_chantier (lot_id);

create trigger marches_modifie_le before update on public.marches_chantier
  for each row execute function public.maj_modifie_le();
create trigger budgets_modifie_le before update on public.budgets_lot
  for each row execute function public.maj_modifie_le();
create trigger depenses_auteur before insert or update on public.depenses_chantier
  for each row execute function private.signer('saisi_par');

-- Réalisé et reste à faire par lot.
--   Réalisé = heures pointées × taux horaire + approvisionnements livrés + dépenses.
--   Reste à faire = réestimation du conducteur, sinon budget × (1 - avancement).
--   Une heure sans tâche est imputée d'après le planning du salarié ce jour-là ;
--   à défaut, elle apparaît sur une ligne sans lot (lot_id nul).
create or replace function private.suivi_economique()
returns table (chantier_id bigint, lot_id bigint, lot_libelle text, lot_ordre integer,
  debourse_prevu_ht numeric, avancement_pct numeric, main_oeuvre_ht numeric, achats_ht numeric,
  depenses_ht numeric, realise_ht numeric, reste_a_faire_ht numeric, fin_affaire_ht numeric)
language sql stable security definer set search_path = ''
as $$
  with lignes as (
    select p.chantier_id, ph.lot_id, 'mo' as nature,
           p.heures * coalesce(tq.taux_ht, td.taux_ht, 0) as montant
    from public.pointages p
    join public.salaries s on s.id = p.salarie_id
    left join public.taux_horaires tq on lower(tq.qualification) = lower(s.qualification)
    left join public.taux_horaires td on td.qualification is null
    left join lateral (
      select a.tache_id from public.affectations_tache a
      where p.tache_id is null and a.salarie_id = p.salarie_id and a.chantier_id = p.chantier_id
        and p.jour between a.date_debut and a.date_fin
      order by a.id limit 1) pl on true
    left join public.taches t on t.id = coalesce(p.tache_id, pl.tache_id)
    left join public.phases ph on ph.id = t.phase_id
    union all
    select a.chantier_id, ph.lot_id, 'achat', coalesce(a.montant_ht, 0)
    from public.approvisionnements a join public.phases ph on ph.id = a.phase_id where a.statut = 'livre'
    union all
    select d.chantier_id, d.lot_id, 'depense', d.montant_ht from public.depenses_chantier d
  ), realise as (
    select l.chantier_id, l.lot_id,
      coalesce(sum(montant) filter (where nature = 'mo'), 0) as mo,
      coalesce(sum(montant) filter (where nature = 'achat'), 0) as achat,
      coalesce(sum(montant) filter (where nature = 'depense'), 0) as depense
    from lignes l group by 1, 2
  ), av as (
    select ph.lot_id, sum(ph.avancement_pct * d.duree)::numeric / sum(d.duree) as pct
    from public.phases ph
    cross join lateral (select coalesce(ph.date_fin_prevue - ph.date_debut_prevue + 1, 1) as duree) d
    where ph.lot_id is not null group by 1
  ), base as (
    select l.chantier_id, l.id as lot_id, l.libelle, l.ordre from public.lots l
    union all
    select r.chantier_id, null, 'Sans lot', 999 from realise r where r.lot_id is null
  )
  select b.chantier_id, b.lot_id, b.libelle, b.ordre,
    coalesce(bu.debourse_prevu_ht, 0), round(coalesce(av.pct, 0), 1),
    round(coalesce(r.mo, 0), 2), round(coalesce(r.achat, 0), 2), round(coalesce(r.depense, 0), 2),
    round(x.realise, 2), round(x.raf, 2), round(x.realise + x.raf, 2)
  from base b
  left join realise r on r.chantier_id = b.chantier_id and r.lot_id is not distinct from b.lot_id
  left join public.budgets_lot bu on bu.lot_id = b.lot_id
  left join av on av.lot_id = b.lot_id
  cross join lateral (select
    coalesce(r.mo, 0) + coalesce(r.achat, 0) + coalesce(r.depense, 0) as realise,
    coalesce(bu.reste_a_faire_ht, coalesce(bu.debourse_prevu_ht, 0) * (1 - coalesce(av.pct, 0) / 100)) as raf) x
  where private.voit_finances();
$$;
create or replace function public.suivi_economique()
returns table (chantier_id bigint, lot_id bigint, lot_libelle text, lot_ordre integer,
  debourse_prevu_ht numeric, avancement_pct numeric, main_oeuvre_ht numeric, achats_ht numeric,
  depenses_ht numeric, realise_ht numeric, reste_a_faire_ht numeric, fin_affaire_ht numeric)
language sql stable security invoker set search_path = ''
as $$ select * from private.suivi_economique() order by 1, 4; $$;

-- -----------------------------------------------------------------------------
-- 5. Phase 5 : planning de référence, recalcul des dates, situations de travaux
-- -----------------------------------------------------------------------------
create table public.planning_reference (
  tache_id     bigint primary key,
  chantier_id  bigint not null references public.chantiers (id) on delete cascade,
  date_debut   date not null,
  date_fin     date not null,
  fige_le      timestamptz not null default now(),
  fige_par     bigint references public.salaries (id) on delete restrict,
  constraint planning_reference_tache_fk foreign key (tache_id, chantier_id)
    references public.taches (id, chantier_id) on delete cascade
);
create index planning_reference_chantier_idx on public.planning_reference (chantier_id);
create trigger planning_reference_auteur before insert on public.planning_reference
  for each row execute function private.signer('fige_par');

create or replace function public.figer_planning(p_chantier_id bigint)
returns integer language plpgsql security invoker set search_path = ''
as $$
declare v_nb integer;
begin
  if not coalesce(private.peut_gerer_chantier(p_chantier_id), false) then
    raise exception 'Seul le conducteur du chantier ou la direction fige le planning' using errcode = 'insufficient_privilege';
  end if;
  delete from public.planning_reference where chantier_id = p_chantier_id;
  insert into public.planning_reference (tache_id, chantier_id, date_debut, date_fin)
  select id, chantier_id, date_debut_prevue, date_fin_prevue from public.taches
  where chantier_id = p_chantier_id and date_debut_prevue is not null and date_fin_prevue is not null;
  get diagnostics v_nb = row_count;
  return v_nb;
end;
$$;

-- Déplace une tâche en gardant sa durée en jours ouvrés ; ses affectations
-- suivent le même décalage.
create or replace function public.deplacer_tache(p_tache_id bigint, p_debut date)
returns void language plpgsql security invoker set search_path = ''
as $$
declare
  t public.taches;
  v_debut date := private.jour_ouvre_suivant(p_debut);
begin
  select * into t from public.taches where id = p_tache_id;
  if t.date_debut_prevue is null or t.date_fin_prevue is null then
    raise exception 'Cette tâche n''a pas de dates prévues' using errcode = 'check_violation';
  end if;
  update public.taches set date_debut_prevue = v_debut,
    date_fin_prevue = private.fin_jours_ouvres(v_debut, greatest(1, private.jours_ouvres_apres(t.date_debut_prevue - 1, t.date_fin_prevue)))
  where id = p_tache_id;
  if not found then
    raise exception 'Vous ne pouvez pas modifier le planning de ce chantier' using errcode = 'insufficient_privilege';
  end if;
  update public.affectations_tache set
    date_debut = private.jour_ouvre_suivant(date_debut + (v_debut - t.date_debut_prevue)),
    date_fin = private.fin_jours_ouvres(private.jour_ouvre_suivant(date_debut + (v_debut - t.date_debut_prevue)),
                 greatest(1, private.jours_ouvres_apres(date_debut - 1, date_fin)))
  where tache_id = p_tache_id;
end;
$$;

-- Repousse les tâches « à faire » dont l'enchaînement n'est plus respecté, en
-- gardant leur durée en jours ouvrés. Ne rapproche jamais une tâche. Les
-- affectations suivent le décalage. Renvoie le nombre de tâches déplacées.
create or replace function public.recalculer_dates(p_chantier_id bigint)
returns integer language plpgsql security invoker set search_path = ''
as $$
declare
  r record;
  v_debut date;
  v_tours integer := 0;
  v_modif boolean := true;
  v_deplacees bigint[] := '{}';
begin
  if not coalesce(private.peut_planifier_chantier(p_chantier_id), false) and (select auth.uid()) is not null then
    raise exception 'Vous ne pouvez pas modifier le planning de ce chantier' using errcode = 'insufficient_privilege';
  end if;
  while v_modif loop
    v_modif := false;
    v_tours := v_tours + 1;
    if v_tours > 500 then
      raise exception 'Le recalcul n''aboutit pas : vérifiez les enchaînements' using errcode = 'check_violation';
    end if;
    for r in
      select s.id, s.date_debut_prevue as debut, s.date_fin_prevue as fin,
             max(case e.type_enchainement
               when 'fin_debut'   then x.fin + 1 + e.decalage_jours
               when 'debut_debut' then p.date_debut_prevue + e.decalage_jours
               when 'fin_fin'     then s.date_debut_prevue + (x.fin + e.decalage_jours - s.date_fin_prevue)
             end) as debut_mini
      from public.enchainements_taches e
      join public.taches p on p.id = e.tache_precedente_id
      join public.taches s on s.id = e.tache_suivante_id
      cross join lateral (select case
          when p.statut = 'terminee' then coalesce(p.date_fin_reelle, p.date_fin_prevue)
          else greatest(p.date_fin_prevue, private.aujourdhui()) end as fin) x
      where e.chantier_id = p_chantier_id and s.statut = 'a_faire'
        and s.date_debut_prevue is not null and s.date_fin_prevue is not null and p.date_fin_prevue is not null
      group by s.id
    loop
      if r.debut_mini > r.debut then
        v_debut := private.jour_ouvre_suivant(r.debut_mini);
        if v_debut > r.debut then
          perform public.deplacer_tache(r.id, v_debut);
          v_modif := true;
          if r.id <> all (v_deplacees) then v_deplacees := v_deplacees || r.id; end if;
          exit;  -- on relit les dates avant de continuer
        end if;
      end if;
    end loop;
  end loop;
  return cardinality(v_deplacees);
end;
$$;

create type public.statut_situation as enum ('brouillon', 'transmise', 'payee');

-- Situation mensuelle : avancement cumulé × marché, moins les situations
-- précédentes, moins la retenue de garantie. Montants HT.
create table public.situations_travaux (
  id                   bigint generated always as identity primary key,
  chantier_id          bigint not null references public.chantiers (id) on delete restrict,
  numero               integer not null,
  mois                 date not null check (extract(day from mois) = 1),
  avancement_pct       numeric(5,2) not null check (avancement_pct between 0 and 100),
  montant_marche_ht    numeric(14,2) not null,
  montant_cumule_ht    numeric(14,2) not null,
  montant_ht           numeric(14,2) not null,
  retenue_garantie_ht  numeric(14,2) not null,
  net_ht               numeric(14,2) generated always as (montant_ht - retenue_garantie_ht) stored,
  statut               public.statut_situation not null default 'brouillon',
  transmise_le         date,
  payee_le             date,
  constraint situations_numero_unique unique (chantier_id, numero),
  constraint situations_mois_unique unique (chantier_id, mois)
);

create or replace function private.calculer_situation()
returns trigger language plpgsql set search_path = ''
as $$
declare
  v_marche public.marches_chantier;
  v_prec public.situations_travaux;
begin
  if tg_op = 'DELETE' then
    if old.statut <> 'brouillon' then
      raise exception 'Une situation transmise ne peut pas être supprimée' using errcode = 'check_violation';
    end if;
    if exists (select 1 from public.situations_travaux where chantier_id = old.chantier_id and numero > old.numero) then
      raise exception 'Supprimez d''abord la dernière situation' using errcode = 'check_violation';
    end if;
    return old;
  end if;

  if tg_op = 'UPDATE' and old.statut <> 'brouillon' then
    if new.statut = 'payee' and old.statut = 'transmise' then
      old.statut := 'payee';
      old.payee_le := coalesce(new.payee_le, private.aujourdhui());
      return old;   -- seul le statut change
    end if;
    raise exception 'Cette situation est transmise : elle n''est plus modifiable' using errcode = 'check_violation';
  end if;

  select * into v_marche from public.marches_chantier where chantier_id = new.chantier_id;
  if not found then
    raise exception 'Renseignez d''abord le montant du marché' using errcode = 'check_violation';
  end if;
  if tg_op = 'INSERT' then
    perform pg_advisory_xact_lock(new.chantier_id);
    new.numero := coalesce((select max(numero) from public.situations_travaux where chantier_id = new.chantier_id), 0) + 1;
    new.statut := 'brouillon';
    new.transmise_le := null;
    new.payee_le := null;
  else
    new.numero := old.numero;
    new.chantier_id := old.chantier_id;
    if exists (select 1 from public.situations_travaux where chantier_id = old.chantier_id and numero > old.numero)
       and new.avancement_pct <> old.avancement_pct then
      raise exception 'Une situation plus récente existe déjà' using errcode = 'check_violation';
    end if;
    if new.statut = 'payee' then
      raise exception 'Transmettez la situation avant de la marquer payée' using errcode = 'check_violation';
    end if;
  end if;
  select * into v_prec from public.situations_travaux
  where chantier_id = new.chantier_id and numero = new.numero - 1;
  if v_prec.id is not null then
    if tg_op = 'INSERT' and v_prec.statut = 'brouillon' then
      raise exception 'Transmettez d''abord la situation précédente' using errcode = 'check_violation';
    end if;
    if new.mois <= v_prec.mois then
      raise exception 'Le mois doit suivre celui de la situation précédente' using errcode = 'check_violation';
    end if;
  end if;
  new.montant_marche_ht := v_marche.montant_ht;
  new.montant_cumule_ht := round(v_marche.montant_ht * new.avancement_pct / 100, 2);
  new.montant_ht := new.montant_cumule_ht - coalesce(v_prec.montant_cumule_ht, 0);
  new.retenue_garantie_ht := round(new.montant_ht * v_marche.taux_retenue_garantie / 100, 2);
  if new.statut = 'transmise' then
    new.transmise_le := coalesce(new.transmise_le, private.aujourdhui());
  end if;
  return new;
end;
$$;
create trigger situations_calcul before insert or update or delete on public.situations_travaux
  for each row execute function private.calculer_situation();

-- Prépare la situation du mois à partir de l'avancement actuel du chantier.
create or replace function public.creer_situation(p_chantier_id bigint, p_mois date)
returns bigint language plpgsql security invoker set search_path = ''
as $$
declare v_id bigint;
begin
  insert into public.situations_travaux (chantier_id, numero, mois, avancement_pct, montant_marche_ht,
                                         montant_cumule_ht, montant_ht, retenue_garantie_ht)
  select p_chantier_id, 0, date_trunc('month', p_mois::timestamp)::date, s.avancement_pct, 0, 0, 0, 0
  from public.v_synthese_chantiers s where s.chantier_id = p_chantier_id
  returning id into v_id;
  return v_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. RLS
-- -----------------------------------------------------------------------------
alter table public.journal_chantier   enable row level security;
alter table public.reserves           enable row level security;
alter table public.photos             enable row level security;
alter table public.fournisseurs       enable row level security;
alter table public.approvisionnements enable row level security;
alter table public.mouvements_stock   enable row level security;
alter table public.marches_chantier   enable row level security;
alter table public.budgets_lot        enable row level security;
alter table public.taux_horaires      enable row level security;
alter table public.depenses_chantier  enable row level security;
alter table public.planning_reference enable row level security;
alter table public.situations_travaux enable row level security;

-- Terrain
create policy journal_lecture on public.journal_chantier for select to authenticated
  using (private.lit_suivi_chantier(chantier_id));
create policy journal_ecriture on public.journal_chantier for all to authenticated
  using (private.peut_planifier_chantier(chantier_id)) with check (private.peut_planifier_chantier(chantier_id));

create policy reserves_lecture on public.reserves for select to authenticated
  using (private.lit_suivi_chantier(chantier_id));
create policy reserves_creation on public.reserves for insert to authenticated
  with check (private.peut_planifier_chantier(chantier_id));
create policy reserves_modification on public.reserves for update to authenticated
  using (private.peut_planifier_chantier(chantier_id)) with check (private.peut_planifier_chantier(chantier_id));
create policy reserves_suppression on public.reserves for delete to authenticated
  using ((select private.mon_role()) = 'administrateur');

create policy photos_lecture on public.photos for select to authenticated
  using (private.lit_suivi_chantier(chantier_id) or ajoutee_par = (select private.mon_salarie_id()));
create policy photos_ajout on public.photos for insert to authenticated
  with check (private.peut_planifier_chantier(chantier_id)
              or (tache_id is not null and private.est_planifie_sur_tache(tache_id)));
create policy photos_suppression on public.photos for delete to authenticated
  using (private.peut_planifier_chantier(chantier_id));

-- Approvisionnement
create policy fournisseurs_lecture on public.fournisseurs for select to authenticated
  using ((select private.est_encadrement()));
create policy fournisseurs_ecriture on public.fournisseurs for all to authenticated
  using ((select private.lecture_tous_chantiers())) with check ((select private.lecture_tous_chantiers()));
create policy approvisionnements_lecture on public.approvisionnements for select to authenticated
  using (private.lit_suivi_chantier(chantier_id));
create policy approvisionnements_creation on public.approvisionnements for insert to authenticated
  with check (private.peut_planifier_chantier(chantier_id));
create policy approvisionnements_modification on public.approvisionnements for update to authenticated
  using (private.peut_planifier_chantier(chantier_id)) with check (private.peut_planifier_chantier(chantier_id));
create policy approvisionnements_suppression on public.approvisionnements for delete to authenticated
  using (statut = 'a_commander' and private.peut_planifier_chantier(chantier_id));
create policy mouvements_lecture on public.mouvements_stock for select to authenticated
  using (private.lit_suivi_chantier(chantier_id));
create policy mouvements_creation on public.mouvements_stock for insert to authenticated
  with check (private.peut_planifier_chantier(chantier_id));

-- Finances : direction et conducteurs en lecture ; écriture par la direction et
-- le conducteur référent. Ni le chef, ni l'ouvrier, ni l'administrateur.
create policy marches_lecture on public.marches_chantier for select to authenticated
  using ((select private.voit_finances()));
create policy marches_ecriture on public.marches_chantier for all to authenticated
  using (private.gere_finances(chantier_id)) with check (private.gere_finances(chantier_id));
create policy budgets_lecture on public.budgets_lot for select to authenticated
  using ((select private.voit_finances()));
create policy budgets_ecriture on public.budgets_lot for all to authenticated
  using (private.gere_finances(chantier_id)) with check (private.gere_finances(chantier_id));
create policy depenses_lecture on public.depenses_chantier for select to authenticated
  using ((select private.voit_finances()));
create policy depenses_ecriture on public.depenses_chantier for all to authenticated
  using (private.gere_finances(chantier_id)) with check (private.gere_finances(chantier_id));
create policy taux_lecture on public.taux_horaires for select to authenticated
  using ((select private.voit_finances()));
create policy taux_ecriture on public.taux_horaires for all to authenticated
  using ((select private.mon_role()) = 'direction') with check ((select private.mon_role()) = 'direction');
create policy situations_lecture on public.situations_travaux for select to authenticated
  using ((select private.voit_finances()));
create policy situations_ecriture on public.situations_travaux for all to authenticated
  using (private.gere_finances(chantier_id)) with check (private.gere_finances(chantier_id));

-- Planning de référence : lu par l'encadrement, figé par le conducteur ou la direction
create policy planning_reference_lecture on public.planning_reference for select to authenticated
  using (private.lit_suivi_chantier(chantier_id));
create policy planning_reference_ecriture on public.planning_reference for all to authenticated
  using (private.peut_gerer_chantier(chantier_id)) with check (private.peut_gerer_chantier(chantier_id));

-- -----------------------------------------------------------------------------
-- 7. Droits d'accès à l'API
-- -----------------------------------------------------------------------------
revoke all on public.journal_chantier, public.reserves, public.photos, public.fournisseurs,
  public.approvisionnements, public.mouvements_stock, public.marches_chantier, public.budgets_lot,
  public.taux_horaires, public.depenses_chantier, public.planning_reference, public.situations_travaux,
  public.stock_chantier
from anon, authenticated;
grant select, insert, update, delete on
  public.journal_chantier, public.reserves, public.fournisseurs, public.approvisionnements,
  public.marches_chantier, public.budgets_lot, public.taux_horaires, public.depenses_chantier,
  public.planning_reference, public.situations_travaux
to authenticated;
grant select, insert, delete on public.photos to authenticated;
grant select, insert on public.mouvements_stock to authenticated;
grant select on public.stock_chantier to authenticated;
grant all on all tables in schema public to service_role;

revoke execute on function public.suivi_economique(), public.figer_planning(bigint),
  public.recalculer_dates(bigint), public.deplacer_tache(bigint, date), public.creer_situation(bigint, date) from public, anon;
grant execute on function public.suivi_economique(), public.figer_planning(bigint),
  public.recalculer_dates(bigint), public.deplacer_tache(bigint, date), public.creer_situation(bigint, date) to authenticated;
revoke execute on function
  private.lit_suivi_chantier(bigint), private.voit_finances(), private.gere_finances(bigint),
  private.signer(), private.recalculer_phase(bigint), private.controler_reserve(),
  private.est_planifie_sur_tache(bigint), private.chantier_du_chemin(text),
  private.controler_approvisionnement(), private.entrer_en_stock(), private.controler_stock(),
  private.suivi_economique(), private.calculer_situation()
from public, anon, authenticated;
grant execute on function
  private.lit_suivi_chantier(bigint), private.voit_finances(), private.gere_finances(bigint),
  private.est_planifie_sur_tache(bigint), private.chantier_du_chemin(text), private.suivi_economique()
to authenticated;

-- Taux par défaut, à remplacer par ceux de l'entreprise (écran Finances, direction)
insert into public.taux_horaires (qualification, taux_ht) values (null, 38);
