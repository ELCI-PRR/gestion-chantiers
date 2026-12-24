// Vérifie que chaque texte français de l'interface a sa traduction.
// `npm run langues` : liste les manques, les clés inutiles et les valeurs {0} oubliées.
import { readFileSync, readdirSync } from 'node:fs';
import { parseAst } from 'rolldown/parseAst';
import { decouper, cleDe } from '../src/langue.js';

const racine = new URL('..', import.meta.url).pathname;
const lireTexte = (f) => readFileSync(racine + f, 'utf8');
const cles = new Map();                     // clé -> premier fichier où elle est lue
const pluriels = new Map();
// Fragments d'attributs HTML : h`selected`, h`min="${x}"`…
const ATTRIBUT_SEUL = /^(selected|checked|disabled|required|a|div|(a )?[\w-]+="[^<]*)$/;
const noter = (c, f) => { c = c.trim(); if (/\p{L}/u.test(c) && !cles.has(c)) cles.set(c, f); };
const textes = (n) => n.type === 'Literal' ? (typeof n.value === 'string' ? [n.value] : [])
  : n.type === 'ConditionalExpression' ? [...textes(n.consequent), ...textes(n.alternate)] : [];

function visiter(n, f) {
  if (Array.isArray(n)) { n.forEach((x) => visiter(x, f)); return; }
  if (!n || typeof n !== 'object') return;
  if (n.type === 'TaggedTemplateExpression') {
    const parts = n.quasi.quasis.map((q) => q.value.cooked);
    if (n.tag.name === 'h' && !ATTRIBUT_SEUL.test(parts.join('{}').trim())) decouper(parts).forEach(([, c]) => c && noter(c, f));
    if (n.tag.name === 'tr') noter(cleDe(parts), f);
  }
  if (n.type === 'CallExpression') {
    const a = n.arguments;
    if (n.callee.name === 'tr') textes(a[0]).forEach((c) => noter(c, f));
    if (n.callee.name === 'libelles') a[0].properties.forEach((p) => noter(p.value.elements ? p.value.elements[0].value : p.value.value, f));
    if (n.callee.name === 'pl') pluriels.set(`${a[1].value}|${a[2]?.value ?? a[1].value + 's'}`, f);
  }
  // Libellés du menu : traduits à l'affichage
  if (n.type === 'VariableDeclarator' && n.id.name === 'ECRANS') n.init.elements.forEach((e) => e.elements.slice(1, 3).forEach((x) => x.value && noter(x.value, f)));
  for (const k in n) if (typeof n[k] === 'object') visiter(n[k], f);
}
const fichiers = ['src', 'src/vues'].flatMap((d) => readdirSync(racine + d).filter((x) => x.endsWith('.js') && x !== 'langue.js').map((x) => `${d}/${x}`));
fichiers.forEach((f) => visiter(parseAst(lireTexte(f)), f));
for (const m of lireTexte('index.html').matchAll(/data-t(?:-label)?="([^"]+)"/g)) noter(m[1], 'index.html');
// Messages d'erreur écrits dans la base
const sql = readdirSync(racine + 'supabase/migrations').map((f) => lireTexte(`supabase/migrations/${f}`)).join('\n');
for (const m of sql.matchAll(/raise exception\s+'((?:[^']|'')+)'/g)) { let i = 0; noter(m[1].replaceAll("''", "'").replace(/%/g, () => `{${i++}}`), 'base'); }

if (process.argv.includes('--cles')) {
  console.log(JSON.stringify({ textes: Object.fromEntries(cles), pluriels: Object.fromEntries(pluriels) }, null, 1));
  process.exit();
}
let erreurs = 0;
const dire = (m) => { erreurs++; console.log(m); };
const places = (s) => [...new Set(s.match(/\{\d+\}/g) || [])].sort().join();
for (const l of ['en', 'ru', 'el']) {
  const d = JSON.parse(lireTexte(`src/langues/${l}.json`));
  const formes = new Intl.PluralRules(l).resolvedOptions().pluralCategories;
  for (const [c, f] of cles) {
    if (typeof d[c] !== 'string' || !d[c]) dire(`${l} : à traduire (${f}) : ${c}`);
    else if (places(c) !== places(d[c])) dire(`${l} : valeurs {…} différentes : ${c}`);
  }
  for (const [c, f] of pluriels) if (formes.some((x) => !d[c]?.[x])) dire(`${l} : pluriel incomplet (${f}) : ${c}`);
  for (const c of Object.keys(d)) if (!cles.has(c) && !pluriels.has(c)) dire(`${l} : clé inutilisée : ${c}`);
}
console.log(erreurs ? `${erreurs} point(s) à corriger.` : `${cles.size + pluriels.size} textes, trois traductions complètes.`);
process.exit(erreurs ? 1 : 0);
