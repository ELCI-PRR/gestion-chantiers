-- =============================================================================
-- Jeu de données de démonstration (personnes et entreprises FICTIVES)
-- À exécuter une fois, sur une base vide, après les trois migrations.
-- Ne pas exécuter sur la base d'un client réel.
--
-- Comptes : dans Supabase, Authentication > Users > Add user > Create new user,
-- avec les adresses ci-dessous et « Auto Confirm User » coché. Le lien avec la
-- fiche salarié est automatique.
--   direction@demo.example     Isabelle Roux   direction
--   conducteur1@demo.example   Paul Mercier    conducteur de travaux
--   conducteur2@demo.example   Marc Vidal      conducteur de travaux
--   chef@demo.example          Karim Benali    chef de chantier
--   admin@demo.example         Nadia Petit     administratrice
--   ouvrier@demo.example       Lucas Girard    ouvrier (phase 2, voit seulement son planning)
-- =============================================================================
do $$
declare
  v_auj date := (now() at time zone 'Europe/Paris')::date;
  v_lundi date := date_trunc('week', now() at time zone 'Europe/Paris')::date;
  v_ct1 bigint; v_ct2 bigint; v_chef bigint; v_chef2 bigint;
  c_til bigint; c_eco bigint; c_han bigint; c_dal bigint;
  v_t1 bigint; v_t2 bigint; v_mehdi bigint; v_st bigint;
begin
  if exists (select 1 from public.chantiers) then
    raise exception 'La base contient déjà des chantiers : jeu de démonstration non chargé';
  end if;

  insert into public.salaries (prenom, nom, role, qualification, email_connexion) values
    ('Isabelle', 'Roux',    'direction',          'Directrice',             'direction@demo.example'),
    ('Paul',     'Mercier', 'conducteur_travaux', 'Conducteur de travaux',  'conducteur1@demo.example'),
    ('Marc',     'Vidal',   'conducteur_travaux', 'Conducteur de travaux',  'conducteur2@demo.example'),
    ('Karim',    'Benali',  'chef_chantier',      'Chef de chantier',       'chef@demo.example'),
    ('Nadia',    'Petit',   'administrateur',     'Assistante de gestion',  'admin@demo.example');
  insert into public.salaries (prenom, nom, role, qualification, type_contrat, agence_interim) values
    ('Julien',    'Perrin',  'chef_chantier', 'Chef de chantier',  'salarie', null),
    ('Lucas',     'Girard',  'ouvrier', 'Maçon coffreur',          'salarie', null),
    ('Mehdi',     'Haddad',  'ouvrier', 'Maçon',                   'salarie', null),
    ('Thomas',    'Royer',   'ouvrier', 'Conducteur d''engins',    'salarie', null),
    ('Antoine',   'Michel',  'ouvrier', 'Ferrailleur',             'salarie', null),
    ('Nicolas',   'Blanc',   'ouvrier', 'Grutier',                 'salarie', null),
    ('Sébastien', 'Faure',   'ouvrier', 'Manœuvre',                'salarie', null),
    ('Hugo',      'Lambert', 'ouvrier', 'Apprenti maçon',          'salarie', null),
    ('Kévin',     'Morel',   'ouvrier', 'Maçon',                   'interimaire', 'Bresse Intérim'),
    ('Yanis',     'Carré',   'ouvrier', 'Manœuvre',                'interimaire', 'Bresse Intérim');
  update public.salaries set email_connexion = 'ouvrier@demo.example' where nom = 'Girard';
  select id into v_ct1 from public.salaries where nom = 'Mercier';
  select id into v_ct2 from public.salaries where nom = 'Vidal';
  select id into v_chef from public.salaries where nom = 'Benali';
  select id into v_chef2 from public.salaries where nom = 'Perrin';
  select id into v_mehdi from public.salaries where nom = 'Haddad';

  insert into public.equipes (nom, chef_equipe_id)
  select x.nom, s.id from (values ('Équipe coffrage', 'Girard'), ('Équipe terrassement', 'Royer'),
                                  ('Équipe ferraillage', 'Michel')) x(nom, chef)
  join public.salaries s on s.nom = x.chef;
  insert into public.membres_equipe (equipe_id, salarie_id)
  select e.id, s.id from (values ('Équipe coffrage', 'Girard'), ('Équipe coffrage', 'Haddad'), ('Équipe coffrage', 'Blanc'),
      ('Équipe terrassement', 'Royer'), ('Équipe terrassement', 'Faure'), ('Équipe terrassement', 'Carré'),
      ('Équipe ferraillage', 'Michel'), ('Équipe ferraillage', 'Lambert'), ('Équipe ferraillage', 'Morel')) x(eq, sal)
  join public.equipes e on e.nom = x.eq join public.salaries s on s.nom = x.sal;

  insert into public.sous_traitants (raison_sociale, specialite) values
    ('Bresse Étanchéité (fictif)', 'Étanchéité'), ('Ain Armatures (fictif)', 'Ferraillage façonné');
  select id into v_st from public.sous_traitants where specialite = 'Étanchéité';

  -- Quatre chantiers, un par type d'ouvrage, datés par rapport au jour du chargement
  c_til := public.creer_chantier_depuis_modele((select id from public.modeles_chantier where type_ouvrage = 'Bâtiment collectif ou ERP'),
    '2026-001', 'Résidence Les Tilleuls', v_lundi - 42, null, 'SCI Les Tilleuls (fictif)', null, '01000', 'Bourg-en-Bresse', v_ct1);
  c_han := public.creer_chantier_depuis_modele((select id from public.modeles_chantier where type_ouvrage = 'Bâtiment agricole ou industriel'),
    '2026-002', 'Hangar agricole', v_lundi - 21, null, 'GAEC du Revermont (fictif)', null, '01250', 'Ceyzériat', v_ct2);
  c_eco := public.creer_chantier_depuis_modele((select id from public.modeles_chantier where type_ouvrage = 'Maison individuelle'),
    '2026-003', 'Maison individuelle Martin', v_lundi + 21, null, 'M. et Mme Martin (fictif)', null, '01440', 'Viriat', v_ct1);
  c_dal := public.creer_chantier_depuis_modele((select id from public.modeles_chantier where type_ouvrage = 'Dallage industriel'),
    '2026-004', 'Dalle parking entrepôt', v_lundi - 70, null, 'Logistique Bugey (fictif)', null, '01500', 'Ambérieu-en-Bugey', v_ct2);

  insert into public.affectations_chantier (chantier_id, salarie_id)
  select c, s.id from unnest(array[c_til, c_han, c_eco, c_dal]) c cross join public.salaries s where s.role = 'ouvrier';
  insert into public.affectations_chantier (chantier_id, salarie_id) values
    (c_til, v_chef), (c_eco, v_chef), (c_han, v_chef2), (c_dal, v_chef2);

  update public.chantiers set statut = 'en_cours' where id in (c_til, c_han, c_dal);

  -- Avancement : le passé est terminé, le présent est en cours
  update public.taches set statut = 'terminee', date_debut_reelle = date_debut_prevue, date_fin_reelle = date_fin_prevue
    where chantier_id in (c_til, c_han, c_dal) and date_fin_prevue < v_auj;
  update public.taches set statut = 'en_cours', avancement_pct = 40, date_debut_reelle = date_debut_prevue
    where chantier_id in (c_til, c_han) and date_debut_prevue <= v_auj and date_fin_prevue >= v_auj;
  -- Deux tâches en retard et une tâche bloquée
  update public.taches set statut = 'en_cours', avancement_pct = 80
    where id in (select distinct on (chantier_id) id from public.taches
                 where chantier_id in (c_til, c_han) and statut = 'terminee' order by chantier_id, date_fin_prevue desc);
  update public.taches set statut = 'bloquee', motif_blocage = 'Attente livraison acier HA12'
    where id = (select id from public.taches where chantier_id = c_til and date_debut_prevue > v_auj order by date_debut_prevue limit 1);
  update public.chantiers set statut = 'receptionne' where id = c_dal;

  -- Planning : une équipe en bloc par chantier, un sous-traitant, un conflit
  select id into v_t1 from public.taches where chantier_id = c_til and statut = 'en_cours' order by date_debut_prevue desc limit 1;
  select id into v_t2 from public.taches where chantier_id = c_han and statut = 'en_cours' order by date_debut_prevue desc limit 1;
  perform public.affecter_equipe(v_t1, (select id from public.equipes where nom = 'Équipe coffrage'), v_lundi, v_lundi + 4);
  perform public.affecter_equipe(v_t2, (select id from public.equipes where nom = 'Équipe ferraillage'), v_lundi, v_lundi + 4);
  insert into public.affectations_tache (chantier_id, tache_id, salarie_id, date_debut, date_fin, creneau)
    values (c_han, v_t2, v_mehdi, v_lundi + 3, v_lundi + 4, 'matin');
  insert into public.affectations_tache (chantier_id, tache_id, sous_traitant_id, effectif_prevu, date_debut, date_fin)
    values (c_til, v_t1, v_st, 2, v_lundi + 1, v_lundi + 2);

  -- Pointage : semaine passée validée, semaine en cours saisie
  insert into public.pointages (chantier_id, salarie_id, jour, heures, statut, saisi_par, valide_par, valide_le)
  select a.chantier_id, a.salarie_id, v_lundi - 7 + j, 7, 'valide', v_ct1, v_chef, now()
  from public.affectations_tache a cross join generate_series(0, 4) j
  where a.chantier_id = c_til and a.salarie_id is not null;
  insert into public.pointages (chantier_id, salarie_id, jour, heures, saisi_par)
  select a.chantier_id, a.salarie_id, v_lundi + j, 7, v_ct1
  from public.affectations_tache a cross join generate_series(0, 4) j
  where a.chantier_id = c_til and a.salarie_id is not null and v_lundi + j <= v_auj;

  -- Journal des derniers jours ouvrés
  insert into public.journal_chantier (chantier_id, jour, meteo, intemperie, effectif, evenements, saisi_par)
  select c_til, j::date, x.meteo::public.meteo_chantier, x.intemperie, 4, x.txt, v_chef
  from (select j, row_number() over (order by j desc) n from generate_series(v_auj - 9, v_auj - 1, interval '1 day') j
        where extract(isodow from j) < 6) d
  join (values (1, 'couvert', false, 'Livraison de béton à 8 h, coulage terminé à midi.'),
               (2, 'pluie', true, 'Arrêt 2 h pour pluie, reprise l''après-midi.'),
               (3, 'ensoleille', false, 'Visite du bureau de contrôle, pas de remarque.'),
               (4, 'gel', false, 'Gel matinal, démarrage décalé à 9 h.')) x(n, meteo, intemperie, txt) on x.n = d.n;

  -- Réserves aux trois statuts
  insert into public.reserves (chantier_id, lot_id, type_reserve, localisation, description, statut, echeance,
                               ouverte_par, declaree_par, declaree_le, validee_par, validee_le) values
    (c_til, (select id from public.lots where chantier_id = c_til and ordre = 2), 'interne', 'Bâtiment A, regard R4', 'Regard non calé à la cote finie', 'ouverte', v_auj + 10, v_ct1, null, null, null, null),
    (c_til, (select id from public.lots where chantier_id = c_til and ordre = 2), 'interne', 'Bâtiment A, gaine ventilation', 'Réservation décalée de 10 cm', 'levee_declaree', v_auj + 5, v_ct1, v_chef, now(), null, null),
    (c_dal, (select id from public.lots where chantier_id = c_dal and ordre = 2), 'opr', 'Zone quai, joint J3', 'Joint de retrait non garni sur 2 m', 'levee_validee', v_auj - 20, v_ct2, v_chef2, now() - interval '12 days', v_ct2, now() - interval '10 days');

  -- Approvisionnement
  insert into public.fournisseurs (raison_sociale, specialite) values
    ('Béton Bresse (fictif)', 'Béton prêt à l''emploi'), ('Matériaux Bresse (fictif)', 'Négoce'), ('Ain Aciers (fictif)', 'Armatures');
  insert into public.approvisionnements (chantier_id, phase_id, fournisseur_id, designation, quantite, unite, montant_ht, date_besoin, statut, date_commande, date_livraison_prevue, date_livraison_reelle, note)
  select ph.chantier_id, ph.id, (select id from public.fournisseurs f where f.raison_sociale like x.f || '%'), x.des, x.q, x.u, x.mt * x.k,
    ph.date_debut_prevue - 2,
    case when ph.date_debut_prevue < v_auj - 7 then 'livre' when ph.date_debut_prevue < v_auj + 14 then 'commande' else 'a_commander' end::public.statut_approvisionnement,
    case when ph.date_debut_prevue < v_auj + 14 then ph.date_debut_prevue - 15 end,
    case when ph.date_debut_prevue < v_auj - 7 then ph.date_debut_prevue - 2 when ph.date_debut_prevue < v_auj + 14 then ph.date_debut_prevue + 3 end,
    case when ph.date_debut_prevue < v_auj - 7 then ph.date_debut_prevue - 2 end, null
  from public.phases ph
  join (values ('Fondations', 'Ain Aciers', 'Acier HA façonné', 2.4, 't', 4300, 1), ('Fondations', 'Béton', 'Béton C25/30', 22, 'm³', 2640, 1),
    ('Dallage', 'Béton', 'Béton C25/30 fibré', 48, 'm³', 6480, 1), ('Dallage', 'Matériaux', 'Polyane 200 µm', 600, 'm²', 420, 1),
    ('Élévation des murs', 'Matériaux', 'Blocs béton 20×20×50', 3200, 'u', 5120, 1), ('Planchers', 'Matériaux', 'Poutrelles et hourdis', 220, 'm²', 7700, 1)) x(p, f, des, q, u, mt, k)
    on x.p = ph.libelle
  where ph.chantier_id in (c_til, c_han, c_dal);
  insert into public.mouvements_stock (chantier_id, designation, unite, quantite, approvisionnement_id)
  select chantier_id, designation, unite, quantite, id from public.approvisionnements where statut = 'livre';
  insert into public.mouvements_stock (chantier_id, designation, unite, quantite) values (c_til, 'Béton C25/30', 'm³', -22), (c_til, 'Polyane 200 µm', 'm²', -540);

  -- Marchés, budgets et dépenses. Montants fictifs, à l'échelle des modèles.
  insert into public.marches_chantier (chantier_id, montant_ht) values (c_til, 180000), (c_han, 95000), (c_eco, 88000), (c_dal, 62000);
  insert into public.budgets_lot (lot_id, chantier_id, debourse_prevu_ht)
  select l.id, l.chantier_id, round(m.montant_ht * 0.88 * p.part / sum(p.part) over (partition by l.chantier_id), 2)
  from public.lots l join public.marches_chantier m on m.chantier_id = l.chantier_id
  join (values ('Installation et terrassement', 0.12), ('Infrastructure', 0.33), ('Superstructure', 0.47), ('Réception', 0.08)) p(lib, part) on p.lib = l.libelle;
  insert into public.taux_horaires (qualification, taux_ht) values ('Grutier', 44), ('Manœuvre', 33), ('Apprenti maçon', 24);
  insert into public.depenses_chantier (chantier_id, lot_id, nature, libelle, jour, montant_ht, saisi_par)
  select l.chantier_id, l.id, x.n::public.nature_depense, x.lib, v_auj - 15, round(b.debourse_prevu_ht * x.part, 2), v_ct1
  from public.lots l join public.budgets_lot b on b.lot_id = l.id
  join (values (1, 'location', 'Location base vie et engins', 0.55), (1, 'frais_chantier', 'Main-d''œuvre et repli (reprise)', 0.43),
               (2, 'sous_traitance', 'Ferraillage façonné sous-traité', 0.52)) x(o, n, lib, part) on x.o = l.ordre
  where l.chantier_id in (c_til, c_han, c_dal);
  insert into public.depenses_chantier (chantier_id, lot_id, nature, libelle, jour, montant_ht, saisi_par)
  select b.chantier_id, b.lot_id, 'sous_traitance', 'Solde des travaux (reprise)', v_auj - 15, round(b.debourse_prevu_ht * 0.3, 2), v_ct2
  from public.budgets_lot b join public.lots l on l.id = b.lot_id where b.chantier_id = c_dal and l.ordre > 1;

  -- Planning de référence figé, avec une semaine de glissement sur les tâches à venir
  insert into public.planning_reference (tache_id, chantier_id, date_debut, date_fin, fige_par)
  select id, chantier_id, date_debut_prevue - x.recul, date_fin_prevue - x.recul, v_ct1
  from public.taches cross join lateral (select case when statut in ('terminee', 'en_cours') then 0 else 7 end as recul) x
  where chantier_id = c_til;

  -- Situations de travaux
  insert into public.situations_travaux (chantier_id, numero, mois, avancement_pct, montant_marche_ht, montant_cumule_ht, montant_ht, retenue_garantie_ht)
    values (c_til, 0, (date_trunc('month', v_auj::timestamp) - interval '1 month')::date, 30, 0, 0, 0, 0);
  update public.situations_travaux set statut = 'transmise' where chantier_id = c_til;
end $$;
