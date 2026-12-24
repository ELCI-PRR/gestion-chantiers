import '@fontsource-variable/inter/wght.css';
import '@fontsource-variable/inter-tight/wght.css';
import './style.css';
import { db, configure, lienMotDePasse, erreurLien, messageErreur } from './supabase.js';
import { session, chargerMoi } from './session.js';
import { h, ROLES, initiales, nomDe } from './outils.js';
import { tr, langue, languePrete, choisirLangue, traduirePage } from './langue.js';
import { picto } from './pictos.js';
import { toast, choixLangue } from './ui.js';
import * as connexion from './vues/connexion.js';
import * as tableau from './vues/tableau.js';
import * as chantiers from './vues/chantiers.js';
import * as chantier from './vues/chantier.js';
import * as tache from './vues/tache.js';
import * as taches from './vues/taches.js';
import * as planning from './vues/planning.js';
import * as equipe from './vues/equipe.js';
import * as pointage from './vues/pointage.js';
import * as admin from './vues/admin.js';
import * as journee from './vues/journee.js';
import * as journal from './vues/journal.js';
import * as reserves from './vues/reserves.js';
import * as appro from './vues/appro.js';
import * as charge from './vues/charge.js';
import * as finances from './vues/finances.js';
import * as situations from './vues/situations.js';

const TOUS = ['direction', 'conducteur_travaux', 'chef_chantier', 'administrateur'];
const TERRAIN = ['direction', 'conducteur_travaux', 'chef_chantier'];
const FINANCES = ['direction', 'conducteur_travaux'];
// chemin, libellé, groupe, vue, rôles. Sans libellé : absent du menu.
const ECRANS = [
  ['journee', 'Ma journée', 'Mon planning', journee, ['ouvrier']],
  ['tableau', 'Tableau de bord', 'Pilotage', tableau, TOUS],
  ['chantiers', 'Chantiers', 'Pilotage', chantiers, TOUS],
  ['chantier', null, null, chantier, TOUS],
  ['tache', null, null, tache, TOUS],
  ['planning', 'Planning', 'Pilotage', planning, TOUS],
  ['taches', 'Tâches', 'Pilotage', taches, TOUS],
  ['equipe', 'Équipe', 'Pilotage', equipe, TOUS],
  ['pointage', 'Pointage', 'Terrain', pointage, TERRAIN],
  ['journal', 'Journal', 'Terrain', journal, TERRAIN],
  ['reserves', 'Réserves', 'Terrain', reserves, TERRAIN],
  ['appro', 'Approvision\u00ADnement', 'Gestion', appro, TERRAIN],
  ['charge', 'Plan de charge', 'Gestion', charge, FINANCES],
  ['finances', 'Finances', 'Gestion', finances, FINANCES],
  ['situations', 'Situations', 'Gestion', situations, FINANCES],
  ['admin', 'Administration', 'Réglages', admin, ['administrateur', 'direction']],
];

const $ = (id) => document.getElementById(id);
let mode = 'chargement';     // chargement, connexion, mot_de_passe, sans_fiche, application
let vue = null;              // vue affichée : { html, actions, changements, apres }
let cle = '';
let tour = 0;                // ignore le résultat d'un affichage dépassé
// Filtres gardés d'un affichage à l'autre, propres à la session du navigateur
const filtres = {};

// Barre du bas sur téléphone : les écrans les plus utiles de chaque rôle
const RACCOURCIS = {
  direction: ['tableau', 'chantiers', 'planning', 'finances'],
  conducteur_travaux: ['tableau', 'chantiers', 'planning', 'pointage'],
  chef_chantier: ['tableau', 'planning', 'pointage', 'journal'],
  administrateur: ['tableau', 'chantiers', 'equipe', 'admin'],
  ouvrier: ['journee'],
};

function volet(ouvert) {
  document.body.classList.toggle('menu', ouvert);
  $('ouvrir-menu')?.setAttribute('aria-expanded', ouvert);
  if (ouvert) poser();
}

// Le menu est un immeuble en coupe : un niveau par groupe, une pièce par écran.
// Largeur des pièces (sur 6) selon leur nombre dans le niveau.
const PIECES = { 1: [6], 2: [3, 3], 3: [2, 2, 2], 4: [3, 3, 3, 3], 5: [3, 3, 2, 2, 2] };
let menuDe = null;

/** Amène la plaque jaune (et le chariot de la grue) sur l'entrée active, dans #nav et #bas. */
function poser(anime = false) {
  for (const zone of [$('nav'), $('bas')]) {
    const on = zone.querySelector('.on'), plaque = zone.querySelector('.plaque');
    if (!plaque || !zone.offsetWidth) continue;
    zone.classList.toggle('vide', !on);
    if (!on) continue;
    zone.classList.toggle('pose', !anime);        // pose directe, sans déplacement
    const v = { x: 0, y: 0, l: on.offsetWidth, h: on.offsetHeight };
    for (let e = on; e && e !== zone; e = e.offsetParent) {
      v.x += e.offsetLeft + (e === on ? 0 : e.clientLeft);
      v.y += e.offsetTop + (e === on ? 0 : e.clientTop);
    }
    Object.entries(v).forEach(([k, n]) => zone.style.setProperty(`--${k}`, `${n}px`));
    if (anime) {
      zone.classList.add('levage');
      clearTimeout(zone.fin);
      zone.fin = setTimeout(() => zone.classList.remove('levage'), 620);
    }
  }
}

function menu(actif) {
  const s = session.moi;
  const visibles = ECRANS.filter((e) => e[1] && e[4].includes(session.role));
  const cleMenu = `${s.id}|${s.role}|${nomDe(s)}|${langue}`;
  const nouveau = cleMenu !== menuDe;
  if (nouveau) {                                  // construit une fois, pour que les déplacements s'animent
    menuDe = cleMenu;
    $('me').innerHTML = h`<span class="avb s">${initiales(s)}</span><span><b>${nomDe(s)}</b><small>${ROLES[s.role]}</small></span>${choixLangue()}<button data-act="deconnexion">Se déconnecter</button>`;
    const piece = ([k, l], n) => h`<a href="#/${k}" data-ecran="${k}" ${n ? h`style="grid-column:span ${n}"` : ''}>${picto(k)}<span>${tr(l)}</span></a>`;
    const groupes = [...new Set(visibles.map((e) => e[2]))];
    $('nav').innerHTML = h`<div class="grue" aria-hidden="true"><i class="mat"></i><i class="fleche"></i><i class="cabine"></i><i class="chariot"></i></div><i class="cable" aria-hidden="true"></i><i class="plaque" aria-hidden="true"></i>${groupes.map((g, i) => {
      const l = visibles.filter((e) => e[2] === g);
      return h`<div class="ng" style="--r:${l.length > 3 ? 2 : 1};--n:${groupes.length - i}"><h2>${tr(g)}</h2>${l.map((e, j) => piece(e, PIECES[l.length][j]))}</div>`;
    })}<i class="sol" aria-hidden="true"></i>`;
    const bas = RACCOURCIS[session.role].map((k) => visibles.find((e) => e[0] === k));
    $('bas').innerHTML = h`<i class="plaque" aria-hidden="true"></i>${bas.map((e) => piece(e[0] === 'tableau' ? ['tableau', tr('Tableau')] : e[0] === 'admin' ? ['admin', tr('Réglages')] : e))}<button id="ouvrir-menu" data-act="menu" aria-expanded="false" aria-controls="volet">${picto('menu')}<span>Menu</span></button>`;
  }
  document.querySelectorAll('[data-ecran]').forEach((a) => {
    const on = a.dataset.ecran === actif;
    a.classList.toggle('on', on);
    if (on) a.setAttribute('aria-current', 'page'); else a.removeAttribute('aria-current');
  });
  $('ouvrir-menu').classList.toggle('on', !$('bas').querySelector('a.on'));
  volet(false);
  poser(!nouveau);
}
new ResizeObserver(() => poser()).observe($('nav'));
new ResizeObserver(() => poser()).observe($('bas'));

const cadreErreur = (e) => h`<section class="wrap"><div class="erreur"><b>L'écran n'a pas pu être chargé.</b><p>${messageErreur(e)}</p><button class="btn" data-act="rafraichir" style="margin-top:10px">Réessayer</button></div></section>`;

async function afficher() {
  const n = ++tour;
  document.body.classList.toggle('out', mode !== 'application');
  if (mode === 'chargement') { $('view').innerHTML = h`<p class="charge">Chargement…</p>`; return; }
  if (mode !== 'application') {
    $('nav').innerHTML = ''; $('me').innerHTML = ''; $('bas').innerHTML = ''; menuDe = null; volet(false);
    vue = connexion.afficher(mode, { rafraichir: demarrerSession, erreur: erreurLien });
    cle = mode;
    $('view').innerHTML = vue.html;
    return;
  }
  const [chemin, ...params] = location.hash.replace(/^#\/?/, '').split('/');
  const permis = ECRANS.filter((e) => e[4].includes(session.role));
  const ecran = permis.find((e) => e[0] === chemin) || permis[0];
  const nouvelle = [ecran[0], ...params].join('/');
  menu({ chantier: 'chantiers', tache: 'taches' }[ecran[0]] || ecran[0]);
  if (nouvelle !== cle) {
    $('view').innerHTML = h`<p class="charge">Chargement…</p>`;
    scrollTo(0, 0);
  }
  try {
    const v = await ecran[3].afficher({ params, filtres, rafraichir: afficher });
    if (n !== tour) return;
    vue = v;
    const fraiche = nouvelle !== cle;
    cle = nouvelle;
    $('view').innerHTML = v.html;
    // Sur téléphone, chaque cellule affiche l'intitulé de sa colonne
    $('view').querySelectorAll('table.stack').forEach((t) => {
      const titres = [...t.querySelectorAll('thead th')].map((x) => x.textContent);
      t.querySelectorAll('tbody tr').forEach((tr) => [...tr.cells].forEach((c, i) => { c.dataset.l = titres[i] ?? ''; }));
    });
    $('view').classList.toggle('anim', fraiche);
    v.apres?.($('view'));
  } catch (e) {
    if (n !== tour) return;
    console.error(e);
    vue = null; cle = '';
    $('view').innerHTML = cadreErreur(e);
  }
}

async function demarrerSession() {
  const { data } = await db.auth.getSession();
  if (!data.session) { mode = 'connexion'; session.moi = null; session.role = null; return afficher(); }
  try {
    await chargerMoi(data.session.user.id);
    mode = session.moi ? 'application' : 'sans_fiche';
  } catch (e) {
    document.body.classList.add('out');
    vue = null;
    $('view').innerHTML = cadreErreur(e);
    return;
  }
  return afficher();
}

const communes = {
  rafraichir: () => demarrerSession(),
  deconnexion: async () => { await db.auth.signOut(); Object.keys(filtres).forEach((k) => delete filtres[k]); location.hash = ''; },
  imprimer: () => print(),
  menu: () => volet(!document.body.classList.contains('menu')),
};
const changementsCommuns = {
  langue: async (el) => { await choisirLangue(el.value); await afficher(); },
};

async function lancer(action, el, e) {
  if (!action) return;
  try { await action(el, e); } catch (err) { console.error(err); toast(messageErreur(err)); }
}
document.addEventListener('click', (e) => {
  const el = e.target.closest('[data-act]');
  if (el && !el.disabled) lancer(vue?.actions?.[el.dataset.act] || communes[el.dataset.act], el, e);
});
// Un lien vers l'écran déjà affiché ne déclenche pas de changement d'adresse
$('volet').addEventListener('click', (e) => { if (e.target.closest('a')) volet(false); });
$('bas').addEventListener('click', (e) => { if (e.target.closest('a')) volet(false); });
addEventListener('keydown', (e) => { if (e.key === 'Escape' && document.body.classList.contains('menu')) { volet(false); $('ouvrir-menu').focus(); } });
document.addEventListener('change', (e) => {
  const el = e.target.closest('[data-chg]');
  if (el) lancer(vue?.changements?.[el.dataset.chg] || changementsCommuns[el.dataset.chg], el, e);
});
document.addEventListener('submit', (e) => {
  const el = e.target.closest('[data-env]');
  if (el) { e.preventDefault(); lancer(vue?.envois?.[el.dataset.env], el, e); }
});
addEventListener('hashchange', () => { if (mode === 'application') afficher(); });

await languePrete;
traduirePage();
if (!configure) {
  $('view').innerHTML = h`<section class="wrap"><div class="login pan"><h1>Configuration à compléter</h1><p>Renseignez l'adresse et la clé publique du projet Supabase dans le fichier <b>.env.production</b>, puis publiez à nouveau le site.</p></div></section>`;
} else {
  afficher();
  let utilisateur;
  db.auth.onAuthStateChange((evt, s) => {
    // Appels Supabase interdits dans ce rappel (blocage) : on les diffère.
    setTimeout(() => {
      if (evt === 'INITIAL_SESSION' && lienMotDePasse && s) { mode = 'mot_de_passe'; utilisateur = s.user.id; afficher(); return; }
      if (evt === 'PASSWORD_RECOVERY') { mode = 'mot_de_passe'; utilisateur = s?.user.id; afficher(); return; }
      if (mode === 'mot_de_passe' && s) return;
      const id = s?.user.id ?? null;
      if (id === utilisateur) return;       // simple renouvellement du jeton
      utilisateur = id;
      demarrerSession();
    }, 0);
  });
}
