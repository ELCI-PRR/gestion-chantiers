import { tr, libelles, region, gabarit, accorder } from './langue.js';

// ---------- HTML : tout ce qui est interpolé est échappé ----------
class Html { constructor(s) { this.s = s; } toString() { return this.s; } }
const esc = (v) => String(v).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const rendre = (v) => v instanceof Html ? v.s : Array.isArray(v) ? v.map(rendre).join('') : v === null || v === undefined || v === false ? '' : esc(v);
// Le texte écrit dans le gabarit passe dans la langue choisie, les valeurs restent telles quelles.
export const h = (parts, ...vals) => {
  const g = gabarit(parts);
  if (g) { vals = g.ordre.map((i) => vals[i]); parts = g.parts; }
  return new Html(parts.reduce((a, p, i) => a + p + (i < vals.length ? rendre(vals[i]) : ''), ''));
};

// ---------- Dates (chaînes AAAA-MM-JJ, calcul en UTC pour éviter les décalages) ----------
const J = 864e5;
const enDate = (s) => new Date(s + 'T00:00:00Z');
const enTexte = (d) => d.toISOString().slice(0, 10);
export const aujourdhui = () => new Date().toLocaleDateString('sv-SE', { timeZone: 'Europe/Paris' });
export const plus = (s, n) => enTexte(new Date(enDate(s).getTime() + n * J));
export const ecart = (a, b) => Math.round((enDate(b) - enDate(a)) / J);
export const lundi = (s) => plus(s, -((enDate(s).getUTCDay() + 6) % 7));
export const weekend = (s) => [0, 6].includes(enDate(s).getUTCDay());
export const jourOuvre = (s) => { while (weekend(s)) s = plus(s, 1); return s; };
export const semaine = (s, n = 5) => Array.from({ length: n }, (_, i) => plus(lundi(s), i));
export const debutMois = (s, n = 0) => { const d = enDate(s); return enTexte(new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + n, 1))); };
export const fmt = (s, o) => s ? enDate(s).toLocaleDateString(region, { timeZone: 'UTC', ...o }) : '';
export const court = (s) => s ? fmt(s, { day: 'numeric', month: 'short' }) : '?';
export const long = (s) => maj(fmt(s, { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' }));
export const jourCourt = (s) => maj(fmt(s, { weekday: 'short', day: 'numeric' }));
export const maj = (s) => s.charAt(0).toUpperCase() + s.slice(1);

// ---------- Nombres ----------
const euros = (texte) => region === 'en-GB' ? texte.replace(/^-?/, '$&€') : texte + ' €';
export const eur = (n) => euros(Math.round(Number(n) || 0).toLocaleString(region));
export const eurc = (n) => euros((Number(n) || 0).toLocaleString(region, { minimumFractionDigits: 2, maximumFractionDigits: 2 }));
export const nb = (n, d = 2) => (Number(n) || 0).toLocaleString(region, { maximumFractionDigits: d });
export const pl = (n, mot, plur = mot + 's') => `${nb(n)} ${accorder(n, mot, plur)}`;
export const somme = (l, f) => l.reduce((a, x) => a + (Number(f(x)) || 0), 0);
export const parId = (l) => new Map(l.map((x) => [x.id, x]));
export const grouper = (l, f) => { const m = new Map(); l.forEach((x) => { const k = f(x); m.has(k) ? m.get(k).push(x) : m.set(k, [x]); }); return m; };

// ---------- Libellés ----------
export const ROLES = libelles({ administrateur: 'Administrateur', direction: 'Direction', conducteur_travaux: 'Conducteur de travaux', chef_chantier: 'Chef de chantier', ouvrier: 'Ouvrier' });
export const STATUTS_CHANTIER = libelles({ en_preparation: 'En préparation', en_cours: 'En cours', suspendu: 'Suspendu', receptionne: 'Réceptionné', clos: 'Clos' });
export const STATUTS_TACHE = libelles({ a_faire: 'À faire', en_cours: 'En cours', bloquee: 'Bloquée', terminee: 'Terminée' });
export const CRENEAUX = libelles({ journee: 'Journée', matin: 'Matin', apres_midi: 'Après-midi' });
export const ENCHAINEMENTS = libelles({ fin_debut: 'Fin-début', debut_debut: 'Début-début', fin_fin: 'Fin-fin' });
const CSS_TACHE = { a_faire: 'afaire', en_cours: 'cours', bloquee: 'bloque', terminee: 'fait' };
export const pastille = (s) => h`<span class="st st-${CSS_TACHE[s]}">${STATUTS_TACHE[s]}</span>`;

const PALETTE = ['#0a5cff', '#e6261f', '#00a05a', '#ff7a00', '#0aa5a5', '#c2185b', '#6d4c41', '#3949ab'];
export const couleur = (id) => PALETTE[(id - 1) % PALETTE.length];
export const point = (id) => h`<span class="dot" style="background:${couleur(id)}"></span>`;
export const nomDe = (s) => s ? `${s.prenom} ${s.nom}` : '';
export const initiales = (s) => s ? (s.prenom[0] + s.nom[0]).toUpperCase() : '?';
export const metier = (s) => `${s.qualification || ROLES[s.role]}${s.type_contrat === 'interimaire' ? tr(' · intérim') : ''}`;

// ---------- Règles d'affichage (les mêmes que les vues SQL) ----------
export const enRetard = (t, j = aujourdhui()) => t.statut !== 'terminee' && ((t.date_fin_prevue && t.date_fin_prevue < j) || (t.statut === 'a_faire' && t.date_debut_prevue && t.date_debut_prevue < j));
export const creneauxEnConflit = (a, b) => a === b || a === 'journee' || b === 'journee';
export const couvre = (a, jour) => a.date_debut <= jour && jour <= a.date_fin && !weekend(jour);
export const ferme = (c) => ['receptionne', 'clos'].includes(c.statut);

/** Télécharge un tableau en CSV lisible par Excel (point-virgule, accents). */
export function telechargerCsv(nom, entetes, lignes) {
  // Une cellule de texte qui commence par = + - @ serait lue comme une formule.
  const cel = (v) => { let s = typeof v === 'number' ? String(v).replace('.', ',') : String(v ?? '').replace(/^([=+\-@\t\r])/, "'$1"); return /[";\n]/.test(s) ? `"${s.replaceAll('"', '""')}"` : s; };
  const texte = '\ufeff' + [entetes, ...lignes].map((l) => l.map(cel).join(';')).join('\r\n');
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([texte], { type: 'text/csv;charset=utf-8' }));
  a.download = nom; a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}
