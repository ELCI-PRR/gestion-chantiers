import { db, lire, toutLire } from './supabase.js';
import { parId } from './outils.js';

// La personne connectée (sa fiche salarié). Les droits réels sont dans la base :
// les fonctions ci-dessous servent seulement à n'afficher que les boutons utiles.
export const session = { moi: null, role: null };

export const roleEst = (...r) => r.includes(session.role);
export const estReferent = (c) => roleEst('conducteur_travaux') && c.conducteur_id === session.moi.id;
export const gere = (c) => roleEst('direction', 'administrateur') || estReferent(c);
export const planifie = (c) => gere(c) || roleEst('chef_chantier');   // un chef ne lit que ses chantiers
export const pointe = (c) => estReferent(c) || roleEst('chef_chantier');
export const gereFinances = (c) => roleEst('direction') || estReferent(c);

export async function chargerMoi(utilisateurId) {
  session.moi = await lire(db.from('salaries').select('*').eq('utilisateur_id', utilisateurId).eq('actif', true).maybeSingle());
  session.role = session.moi?.role ?? null;
}

// ---------- Lectures communes à plusieurs écrans ----------
export const lireSalaries = () => toutLire(() => db.from('salaries').select('*').order('nom').order('id'));
export const lireChantiers = () => lire(db.from('v_synthese_chantiers').select('*').order('code'));
export const lireTaches = (chantierId) => toutLire(() => {
  const q = db.from('taches').select('*').order('date_debut_prevue').order('id');
  return chantierId ? q.eq('chantier_id', chantierId) : q;
});
export const lirePhases = (chantierId) => toutLire(() => {
  const q = db.from('phases').select('*').order('ordre').order('id');
  return chantierId ? q.eq('chantier_id', chantierId) : q;
});
/** Affectations qui touchent la période donnée. */
export const lireAffectations = (debut, fin) => toutLire(() => db.from('affectations_tache').select('*').lte('date_debut', fin).gte('date_fin', debut).order('id'));
export const lireEquipesChantier = () => toutLire(() => db.from('affectations_chantier').select('*').order('id'));

export function chefsParChantier(equipes, salaries) {
  const s = parId(salaries);
  const m = new Map();
  equipes.forEach((a) => { const x = s.get(a.salarie_id); if (x?.role === 'chef_chantier' && !m.has(a.chantier_id)) m.set(a.chantier_id, x); });
  return m;
}
