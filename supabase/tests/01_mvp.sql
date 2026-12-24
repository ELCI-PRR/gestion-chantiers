\set ON_ERROR_STOP on
begin;
-- Ids du jeu de démonstration : 1 Tilleuls (Mercier), 2 Hangar (Vidal), 3 Maison Martin (préparation, Mercier), 4 Dalle (réceptionné)
select tests.connecter('inconnu@demo.example');
select tests.verifier('compte sans fiche : aucun chantier', (select count(*) = 0 from chantiers));
select tests.verifier('compte sans fiche : aucun salarié', (select count(*) = 0 from salaries));
select tests.refuse('compte sans fiche : création de chantier', $$insert into chantiers(code,nom) values('X','X')$$);
reset role;

select tests.connecter('conducteur1@demo.example');
select tests.verifier('conducteur : lit les 4 chantiers', (select count(*) = 4 from chantiers));
select tests.refuse('conducteur : modifie le chantier d''un collègue', 'update chantiers set nom=''X'' where id=2');
select tests.refuse('conducteur : modifie une tâche d''un collègue', 'update taches set ordre=9 where chantier_id=2');
select tests.refuse('conducteur : change son propre rôle', 'update salaries set role=''administrateur'' where nom=''Mercier''');
select tests.refuse('conducteur : lance le chantier d''un collègue', 'select lancer_chantier(2)');
select tests.verifier('conducteur : voit le conflit', (select count(*) = 1 from conflits_affectation));
select tests.verifier('conducteur : pointages de ses chantiers seulement', (select count(*) > 0 and bool_and(chantier_id = 1) from pointages));
select tests.refuse('conducteur : pointe chez un collègue', $$insert into pointages(chantier_id,salarie_id,jour,heures) select 2, salarie_id, '2026-01-05', 7 from affectations_chantier where chantier_id=2 limit 1$$);
select tests.refuse('conducteur : valide un pointage', $$update pointages set statut='valide' where statut='saisi'$$);
select tests.refuse('conducteur : modifie un pointage validé', $$update pointages set heures=1 where statut='valide'$$);
select tests.refuse('conducteur : supprime un pointage validé', $$delete from pointages where statut='valide'$$);
select tests.accepte('conducteur : corrige un pointage saisi', $$update pointages set heures=8 where statut='saisi'$$);
select tests.accepte('conducteur : régularise un pointage validé', $$insert into pointages(chantier_id,salarie_id,jour,heures,regularise_id) select chantier_id,salarie_id,jour,-1,id from pointages where statut='valide' and regularise_id is null limit 1$$);
select tests.accepte('conducteur : crée un chantier depuis un modèle', $$select creer_chantier_depuis_modele((select id from modeles_chantier where type_ouvrage='Dallage industriel'),'T-1','Test','2027-01-04')$$);
select tests.verifier('modèle : 5 phases, 10 tâches, 9 enchaînements', (select (select count(*) from phases p where p.chantier_id=c.id)=5 and (select count(*) from taches p where p.chantier_id=c.id)=10 and (select count(*) from enchainements_taches p where p.chantier_id=c.id)=9 and date_fin_prevue='2027-02-05' from chantiers c where code='T-1'));
select tests.refuse('conducteur : crée un chantier au nom d''un autre', $$insert into chantiers(code,nom,conducteur_id) select 'Z','Z',id from salaries where nom='Vidal'$$);
select tests.refuse('conducteur : crée un chantier déjà en cours', $$insert into chantiers(code,nom,conducteur_id,statut) select 'Z','Z',id,'en_cours' from salaries where nom='Mercier'$$);
select tests.refuse('conducteur : modifie un modèle', $$update modeles_chantier set libelle='X'$$);
select tests.refuse('tâche bloquée sans motif', $$update taches set statut='bloquee', motif_blocage=' ' where id=(select min(id) from taches where chantier_id=1)$$);
reset role;

select tests.connecter('chef@demo.example');
select tests.verifier('chef : ne voit que son chantier lancé', (select array_agg(id) = array[1::bigint] from chantiers));
select tests.verifier('chef : ne voit pas le planning des autres', (select bool_and(chantier_id=1) from affectations_tache));
select tests.accepte('chef : déclare l''avancement', $$update taches set avancement_pct=60 where chantier_id=1 and statut='en_cours'$$);
select tests.verifier('avancement remonté à la phase', (select bool_or(avancement_pct between 1 and 99) from phases where chantier_id=1));
select tests.refuse('chef : modifie une phase', 'update phases set libelle=''X'' where chantier_id=1');
select tests.refuse('chef : change le statut du chantier', $$update chantiers set statut='suspendu' where id=1$$);
select tests.accepte('chef : valide la semaine', $$select 1 where valider_pointages_semaine(1, (now() at time zone 'Europe/Paris')::date) > 0$$);
select tests.verifier('validation tracée', (select bool_and(valide_par is not null) from pointages where statut='valide'));
reset role;

select tests.connecter('conducteur1@demo.example');
select tests.accepte('conducteur : lance son chantier', $$select 1 where lancer_chantier(3) is not null$$);
select tests.refuse('conducteur : relance un chantier en cours', 'select lancer_chantier(3)');
reset role;
select tests.connecter('chef@demo.example');
select tests.verifier('chef : voit le chantier une fois lancé', (select count(*)=2 from chantiers));
reset role;

select tests.connecter('direction@demo.example');
select tests.verifier('direction : aucun pointage nominatif', (select count(*)=0 from pointages));
select tests.verifier('direction : totaux visibles', (select count(*)>0 from totaux_pointage_chantier()));
select tests.verifier('direction : pas d''alerte nominative', (select count(*)=0 from alertes_duree_travail(1, current_date)));
select tests.accepte('direction : modifie une phase', 'update phases set ordre=ordre where chantier_id=2');
select tests.accepte('direction : modifie un modèle', 'update modeles_phases set duree_semaines=2 where ordre=1');
select tests.refuse('direction : modifie une fiche salarié', $$update salaries set role='ouvrier'$$);
reset role;

select tests.connecter('admin@demo.example');
select tests.verifier('admin : aucun pointage', (select count(*)=0 from pointages));
select tests.verifier('admin : aucun total', (select count(*)=0 from totaux_pointage_chantier()));
select tests.accepte('admin : crée une fiche', $$insert into salaries(nom,prenom) values('Essai','Léa')$$);
reset role;

select tests.connecter('conducteur2@demo.example');
select tests.refuse('tâche sur chantier réceptionné', $$insert into taches(chantier_id,phase_id,libelle) select 4,min(id),'X' from phases where chantier_id=4$$);
reset role;
set local role anon;
select tests.refuse('visiteur : lecture des chantiers', 'select * from chantiers');
select tests.refuse('visiteur : appel de fonction', 'select lancer_chantier(1)');
rollback;
