import { createClient } from '@supabase/supabase-js';
import { tr, libelles, traduireMessage } from './langue.js';

const url = import.meta.env.VITE_SUPABASE_URL;
const cle = import.meta.env.VITE_SUPABASE_CLE_PUBLIQUE;

export const configure = Boolean(url && cle);

// Le lien reçu par e-mail (invitation, mot de passe oublié) porte son type dans
// l'adresse. On le lit avant que supabase-js ne nettoie l'adresse.
const params = new URLSearchParams(location.hash.replace(/^#\/?/, ''));
export const lienMotDePasse = ['invite', 'recovery'].includes(params.get('type'));
export const erreurLien = params.get('error_description');

export const db = configure ? createClient(url, cle) : null;

const MESSAGES = libelles({
  '42501': "Vous n'avez pas le droit de faire cette modification.",
  '23505': 'Cet élément existe déjà.',
  '23503': 'Cet élément est utilisé ailleurs : il ne peut pas être supprimé.',
  '23502': 'Un champ obligatoire est vide.',
  '23514': 'Une valeur saisie est refusée par la base.',
});

// Les messages écrits dans nos fonctions SQL sont en français : on les garde,
// traduits si l'interface est dans une autre langue.
// Les messages techniques de PostgreSQL sont remplacés.
export function messageErreur(e) {
  const m = e?.message || '';
  if (/fetch|network/i.test(m)) return tr('Connexion au serveur impossible. Vérifiez votre réseau.');
  if (/^(new row|duplicate|update or delete|insert or update|permission denied|null value)/.test(m)) {
    return MESSAGES[e.code] || tr('Opération refusée par la base.');
  }
  return m ? traduireMessage(m) : tr('Erreur inconnue.');
}

/** Exécute une lecture ou un appel de fonction et renvoie les données. */
export async function lire(requete) {
  const { data, error } = await requete;
  if (error) throw error;
  return data;
}

/** Lit toutes les lignes, par pages de 1000 (limite de l'API). */
export async function toutLire(requete) {
  const lignes = [];
  for (let debut = 0; ; debut += 1000) {
    const page = await lire(requete().range(debut, debut + 999));
    lignes.push(...page);
    if (page.length < 1000) return lignes;
  }
}

/** Écrit et vérifie qu'une ligne a bien été touchée : la RLS refuse sans erreur. */
export async function ecrire(requete) {
  const lignes = await lire(requete.select());
  if (!lignes.length) throw { code: '42501', message: MESSAGES['42501'] };
  return lignes;
}
