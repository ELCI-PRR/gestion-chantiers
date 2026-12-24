# Suivi chantiers

Application web de gestion de chantiers pour entreprises de gros œuvre : chantiers, planning, tâches, pointage, journal, réserves, approvisionnement, suivi économique, situations de travaux. Vite + JavaScript, base Supabase avec droits par rôle (RLS), publication sur GitHub Pages.

## Installer

1. **Supabase.** Créer un projet vide dans une région de l'Union européenne. Dans SQL Editor, coller puis exécuter `installation/1-installation.sql`. Pour une démo, exécuter ensuite `installation/2-donnees-demo.sql` (données fictives, jamais chez un client).
2. **Authentification.** Dans Authentication : désactiver l'inscription libre, fixer 12 caractères au minimum pour les mots de passe, puis renseigner l'adresse du site dans URL Configuration (Site URL et Redirect URLs).
3. **Comptes.** Authentication > Users > Add user. Le compte se relie à la fiche salarié qui porte la même adresse (`email_connexion`), une fois l'adresse confirmée. Les adresses de démonstration sont en tête de `2-donnees-demo.sql`. Sans jeu de démonstration, créer la première fiche administrateur dans SQL Editor :
   `insert into salaries (prenom, nom, role, email_connexion) values ('Prénom', 'Nom', 'administrateur', 'adresse@entreprise.fr');`
4. **Clé publique.** Copier l'adresse du projet et la clé « publishable » dans `.env.production`. Ne jamais y mettre la clé secrète.
5. **GitHub.** Settings > Pages > Source : GitHub Actions. Chaque envoi sur `main` publie le site.

Limites de l'offre gratuite de Supabase : le projet est mis en pause après une semaine sans activité, et les e-mails (invitation, mot de passe oublié) ne partent que vers les membres de l'organisation Supabase, deux par heure. Pour de vrais utilisateurs, configurer un serveur SMTP.

## Développer

`npm ci`, puis `npm run dev` avec un fichier `.env.local` contenant `VITE_SUPABASE_URL` et `VITE_SUPABASE_CLE_PUBLIQUE`.

- `src/vues/` : un fichier par écran. `src/session.js` : boutons affichés selon le rôle (les vrais droits sont dans la base).
- Langues : français, anglais, russe, grec. Les écrans s'écrivent en français, qui sert de clé dans `src/langues/*.json`. Le texte d'un gabarit `h` est traduit tout seul ; ailleurs, l'entourer de `tr('…')` ou l'écrire en `` tr`… ${valeur}` ``. `npm run langues` liste les traductions manquantes ; un texte non traduit s'affiche en français. Les données saisies (noms, tâches, notes, modèles) ne sont pas traduites.
- `supabase/migrations/` : schéma. `installation/1-installation.sql` est leur assemblage : `cat supabase/migrations/*.sql`.
- `supabase/tests/lancer.sh` : teste le schéma et les droits de chaque rôle sur un PostgreSQL local.
- `public/demo.html` et `public/maquette-mvp.html` : démo et maquette d'origine, données fictives.
