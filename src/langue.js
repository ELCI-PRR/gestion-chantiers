// ---------- Langue de l'interface ----------
// Les écrans s'écrivent en français. Le texte français sert de clé dans
// langues/en.json, ru.json et el.json ; {0}, {1}… y remplacent les valeurs.
// Une traduction absente laisse le français. `npm run langues` liste les manques.

export const LANGUES = { fr: 'Français', en: 'English', ru: 'Русский', el: 'Ελληνικά' };
const REGIONS = { fr: 'fr-FR', en: 'en-GB', ru: 'ru-RU', el: 'el-GR' };
const CHARGEURS = { en: () => import('./langues/en.json'), ru: () => import('./langues/ru.json'), el: () => import('./langues/el.json') };
const CLE = 'suivi-chantiers.langue';

export let langue = 'fr';
export let region = REGIONS.fr;
let mots = {}, regles = new Intl.PluralRules('fr'), motifs = null;

const existe = (l) => Object.hasOwn(LANGUES, l);
const memoire = () => { try { return localStorage.getItem(CLE); } catch { return null; } };

/** Applique une langue à l'interface. Le choix est gardé sur cet appareil. */
export async function choisirLangue(l) {
  if (!existe(l)) l = 'fr';
  const nouveaux = l === 'fr' ? {} : (await CHARGEURS[l]()).default;
  langue = l; region = REGIONS[l]; mots = nouveaux; regles = new Intl.PluralRules(l); motifs = null;
  try { localStorage.setItem(CLE, l); } catch { /* stockage refusé : le choix vaut pour la visite */ }
  traduirePage();
}

/** Au démarrage : langue gardée sur l'appareil, sinon le français. */
export const languePrete = (async () => {
  const l = memoire();
  if (l && l !== 'fr') await choisirLangue(l).catch(() => {});
})();

/** Textes fixes de index.html : data-t (contenu) et data-t-label (aria-label). */
export function traduirePage() {
  document.documentElement.lang = langue;
  document.title = traduire('Suivi chantiers');
  document.querySelectorAll('[data-t]').forEach((e) => { e.textContent = traduire(e.dataset.t); });
  document.querySelectorAll('[data-t-label]').forEach((e) => { e.setAttribute('aria-label', traduire(e.dataset.tLabel)); });
}

/** Cherche le texte sans ses espaces de bord, puis les remet. */
function traduire(texte) {
  const cle = texte.trim(), m = mots[cle];
  return typeof m === 'string' ? texte.replace(cle, () => m) : texte;
}
const remplir = (texte, vals) => texte.replace(/\{(\d+)\}/g, (_, i) => vals[i] ?? '');
export const cleDe = (parts) => parts.reduce((a, p, i) => `${a}{${i - 1}}${p}`);

/** tr('Enregistrer') ou tr`Semaine du ${a} au ${b}` : renvoie du texte, à échapper comme tout texte. */
export const tr = (x, ...vals) => typeof x === 'string' ? traduire(x) : remplir(traduire(cleDe(x)), vals);

/** Table de libellés dont chaque valeur se lit dans la langue du moment. */
export const libelles = (table) => new Proxy(table, { get: (o, k) => {
  const v = o[k];
  return typeof v === 'string' ? traduire(v) : Array.isArray(v) ? [traduire(v[0]), ...v.slice(1)] : v;
} });

/** Accord d'un mot avec un nombre (le russe a trois formes). */
export function accorder(n, mot, plur) {
  const f = mots[`${mot}|${plur}`];
  if (!f) return n > 1 ? plur : mot;
  return f[regles.select(n)] ?? f.other;
}

/** Message écrit en français par la base, avec ou sans valeurs (« % » en SQL, {0} dans la clé). */
export function traduireMessage(m) {
  if (typeof mots[m] === 'string') return mots[m];
  motifs ??= Object.keys(mots).filter((c) => /\{\d+\}/.test(c) && /\p{L}{4}/u.test(c)).map((c) => {
    const ordre = [];
    const source = c.split(/\{(\d+)\}/).map((p, i) => i % 2 ? (ordre.push(p), '(.+?)') : p.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('');
    return { c, ordre, re: new RegExp(`^${source}$`, 'u') };
  });
  for (const { c, ordre, re } of motifs) {
    const r = re.exec(m);
    if (!r) continue;
    const vals = [];
    ordre.forEach((i, k) => { vals[i] = r[k + 1]; });
    return remplir(mots[c], vals);
  }
  return m;
}

// ---------- Traduction des gabarits h`…` ----------
// Seul le texte écrit dans le gabarit est traduit : les valeurs insérées (noms de
// chantiers, notes…) ne sont jamais touchées. L'unité est le texte entre deux
// balises, ou un attribut title, aria-label, placeholder ou alt.
const ATTRIBUTS = /(\s(?:title|aria-label|placeholder|alt)=")([^"]*)(")/g;
const LETTRES = /\p{L}/u;

export function decouper(parts) {
  const brut = parts.reduce((a, p, i) => `${a}\u0001${i - 1}\u0002${p}`);
  // Dans la clé, les valeurs sont numérotées à partir de {0} ; `nums` garde leur place dans le gabarit.
  const versCle = (s) => { const nums = []; return [s.replace(/\u0001(\d+)\u0002/g, (_, n) => `{${nums.push(n) - 1}}`).replace(/\s+/g, ' ').trim(), nums]; };
  const morceaux = [];                       // [texte brut, clé ou null, nums]
  for (const m of brut.match(/<[^>]*>|[^<]+/g) || []) {
    if (m[0] !== '<') { const [c, nums] = versCle(m); morceaux.push([m, LETTRES.test(c) ? c : null, nums]); continue; }
    let fin = 0;
    for (const a of m.matchAll(ATTRIBUTS)) {
      const [c, nums] = versCle(a[2]), debut = a.index + a[1].length;
      if (!LETTRES.test(c)) continue;
      morceaux.push([m.slice(fin, debut), null], [a[2], c, nums]);
      fin = debut + a[2].length;
    }
    morceaux.push([m.slice(fin), null]);
  }
  return morceaux;
}

const cache = new WeakMap();
const echapper = (s) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

/** Gabarit dans la langue du moment : { parts, ordre } (ordre = numéros des valeurs). */
export function gabarit(parts) {
  if (langue === 'fr') return null;
  let g = cache.get(parts);
  if (g?.langue === langue) return g;
  let brut = '';
  for (const [texte, cle, nums] of decouper(parts)) {
    const tr = cle && typeof mots[cle] === 'string' ? mots[cle] : null;
    brut += tr === null ? texte : texte.match(/^\s*/)[0] + echapper(tr).replace(/\{(\d+)\}/g, (_, i) => `\u0001${nums[i]}\u0002`) + texte.match(/\s*$/)[0];
  }
  if (langue !== 'ru') brut = brut.replaceAll('\u0002 %', '\u0002%');   // 62 % en français et en russe
  const l = brut.split(/\u0001(\d+)\u0002/);
  g = { langue, parts: l.filter((_, i) => i % 2 === 0), ordre: l.filter((_, i) => i % 2).map(Number) };
  cache.set(parts, g);
  return g;
}
