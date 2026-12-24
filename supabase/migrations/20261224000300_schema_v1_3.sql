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
