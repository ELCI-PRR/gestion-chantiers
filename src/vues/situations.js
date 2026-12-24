import { db, lire, ecrire } from '../supabase.js';
import { gereFinances, lireChantiers } from '../session.js';
import { h, aujourdhui, fmt, maj, eurc, nb, telechargerCsv, debutMois } from '../outils.js';
import { formulaire, toast, confirmer } from '../ui.js';

const STATUTS = { brouillon: ['Brouillon', 'afaire'], transmise: ['Transmise', 'cours'], payee: ['Payée', 'fait'] };
const mois = (m) => maj(fmt(m, { month: 'long', year: 'numeric' }));

function document_(c, s, toutes) {
  const avant = toutes.find((x) => x.numero === s.numero - 1);
  const ligne = (l, v, fort) => h`<tr><td>${fort ? h`<b>${l}</b>` : l}</td><td class="num">${fort ? h`<b>${v}</b>` : v}</td></tr>`;
  return { html: h`<section class="wrap head np"><a class="lnk" href="#/situations">← Situations</a><div class="hb"><button class="btn pri" data-act="imprimer">Imprimer ou enregistrer en PDF</button></div></section>
    <section class="wrap"><div class="doc"><div><h1>Situation de travaux n° ${s.numero}</h1><p class="mut">${mois(s.mois)}${s.statut === 'brouillon' ? ' · brouillon, ne pas transmettre' : ''}</p></div>
      <dl class="def" style="margin:0"><dt>Chantier</dt><dd><b>${c.nom}</b> (${c.code})</dd><dt>Maître d'ouvrage</dt><dd>${c.maitre_ouvrage || 'À préciser'}</dd><dt>Commune</dt><dd>${c.ville}</dd></dl>
      <table class="fixe"><tbody>${ligne('Montant du marché HT', eurc(s.montant_marche_ht))}${ligne(`Travaux réalisés à ce jour (${nb(s.avancement_pct)} %)`, eurc(s.montant_cumule_ht))}${ligne('Situations précédentes', eurc(avant?.montant_cumule_ht || 0))}${ligne('Montant de la situation HT', eurc(s.montant_ht), true)}${ligne('Retenue de garantie', '- ' + eurc(s.retenue_garantie_ht))}${ligne('Net à facturer HT', eurc(s.net_ht), true)}</tbody></table>
      <p class="sm mut">Montants hors taxes. La TVA, ou l'autoliquidation en sous-traitance, est appliquée sur la facture.</p></div></section>` };
}

export async function afficher({ params, filtres, rafraichir }) {
  const [tous, toutes, marches] = await Promise.all([lireChantiers(), lire(db.from('situations_travaux').select('*').order('numero', { ascending: false })), lire(db.from('marches_chantier').select('*'))]);
  const chantiers = tous.map((c) => ({ ...c, id: c.chantier_id }));
  if (params[0]) {
    const s = toutes.find((x) => x.id === Number(params[0]));
    if (s) return document_(chantiers.find((c) => c.id === s.chantier_id), s, toutes.filter((x) => x.chantier_id === s.chantier_id));
  }
  if (!chantiers.length) return { html: h`<section class="wrap head"><h1>Situations de travaux</h1></section><section class="wrap"><div class="pan vide">Aucun chantier.</div></section>` };
  const c = chantiers.find((x) => x.id === filtres.situations) || chantiers.find((x) => toutes.some((s) => s.chantier_id === x.id)) || chantiers[0], G = gereFinances(c);
  const l = toutes.filter((s) => s.chantier_id === c.id), marche = marches.find((m) => m.chantier_id === c.id);
  const fait = async (m) => { await rafraichir(); toast(m); };
  const trouver = (el) => l.find((x) => x.id === Number(el.dataset.id));
  return {
    html: h`<section class="wrap head"><div><h1>Situations de travaux</h1><p class="mut">Situation mensuelle calculée à partir de l'avancement, moins les situations précédentes et la retenue de garantie.</p></div><div class="hb">${l.length ? h`<button class="btn" data-act="exporter">Exporter (CSV)</button>` : ''}${G && marche ? h`<button class="btn pri" data-act="creer">Préparer une situation</button>` : ''}</div></section>
    <section class="wrap filters"><label>Chantier<select data-chg="ch">${chantiers.map((x) => h`<option value="${x.id}" ${x.id === c.id ? h`selected` : ''}>${x.nom}</option>`)}</select></label><div style="align-self:center" class="sm mut">${marche ? h`Marché HT : <b>${eurc(marche.montant_ht)}</b> · avancement actuel : <b>${c.avancement_pct} %</b>` : h`Marché non renseigné. <a class="lnk" href="#/finances">Le saisir dans Finances</a>`}</div></section>
    <section class="wrap"><div class="pan scroll">${l.length ? h`<table class="stack fixe"><thead><tr><th>N°</th><th>Mois</th><th class="num">Avancement cumulé</th><th class="num">Montant HT</th><th class="num">Retenue de garantie</th><th class="num">Net HT</th><th>Statut</th><th>Action</th></tr></thead><tbody>${l.map((s, i) => h`<tr><td>${s.numero}</td><td>${mois(s.mois)}</td><td class="num">${nb(s.avancement_pct)} %</td><td class="num">${eurc(s.montant_ht)}</td><td class="num">${eurc(s.retenue_garantie_ht)}</td><td class="num"><b>${eurc(s.net_ht)}</b></td><td><span class="st st-${STATUTS[s.statut][1]}">${STATUTS[s.statut][0]}</span></td><td><div class="ordre"><a class="btn pt1" href="#/situations/${s.id}">Voir</a>${G && s.statut === 'brouillon' && i === 0 ? h`<button class="btn pt1" data-act="ajuster" data-id="${s.id}">Ajuster</button><button class="btn pt1" data-act="transmettre" data-id="${s.id}">Marquer transmise</button>` : ''}${G && s.statut === 'transmise' ? h`<button class="btn pt1" data-act="payer" data-id="${s.id}">Marquer payée</button>` : ''}</div></td></tr>`)}</tbody></table>` : h`<p class="vide">Aucune situation pour ce chantier.</p>`}</div></section>`,
    changements: { ch: (el) => { filtres.situations = Number(el.value); rafraichir(); } },
    actions: {
      creer: () => formulaire({ titre: 'Préparer une situation', info: `L'avancement actuel du chantier (${c.avancement_pct} %) est repris. Vous pourrez l'ajuster tant que la situation est en brouillon.`, valider: 'Préparer', champs: [{ nom: 'mois', libelle: 'Mois', type: 'month', requis: true, valeur: debutMois(aujourdhui()).slice(0, 7), exemple: 'AAAA-MM' }],
        envoyer: async (v) => { if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(v.mois)) throw { message: 'Mois attendu au format AAAA-MM.' }; await lire(db.rpc('creer_situation', { p_chantier_id: c.id, p_mois: `${v.mois}-01` })); await fait('Situation préparée en brouillon'); } }),
      ajuster: (el) => { const s = trouver(el); formulaire({ titre: `Situation n° ${s.numero}`, champs: [{ nom: 'avancement_pct', libelle: 'Avancement cumulé (%)', type: 'number', pas: 0.01, min: 0, max: 100, requis: true, valeur: Number(s.avancement_pct) }], envoyer: async (v) => { await ecrire(db.from('situations_travaux').update(v).eq('id', s.id)); await fait('Situation ajustée'); }, supprimer: { libelle: 'Supprimer le brouillon', action: async () => { await ecrire(db.from('situations_travaux').delete().eq('id', s.id)); await fait('Brouillon supprimé'); } } }); },
      transmettre: (el) => { const s = trouver(el); confirmer(`Transmettre la situation n° ${s.numero}`, `Net HT : ${eurc(s.net_ht)}. La situation est verrouillée. L'application ne l'envoie pas : imprimez-la et transmettez-la vous-même.`, 'Marquer transmise', async () => { await ecrire(db.from('situations_travaux').update({ statut: 'transmise' }).eq('id', s.id)); await fait('Situation transmise'); }); },
      payer: async (el) => { await ecrire(db.from('situations_travaux').update({ statut: 'payee' }).eq('id', el.dataset.id)); await fait('Situation payée'); },
      exporter: () => telechargerCsv(`situations-${c.code}.csv`, ['Chantier', "Maître d'ouvrage", 'N°', 'Mois', 'Avancement cumulé %', 'Montant HT', 'Retenue de garantie HT', 'Net HT', 'Statut'], [...l].reverse().map((s) => [c.nom, c.maitre_ouvrage, s.numero, s.mois.slice(0, 7), Number(s.avancement_pct), Number(s.montant_ht), Number(s.retenue_garantie_ht), Number(s.net_ht), STATUTS[s.statut][0]])),
    },
  };
}
