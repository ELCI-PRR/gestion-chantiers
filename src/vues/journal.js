import { db, lire, ecrire } from '../supabase.js';
import { planifie, lireChantiers, lireSalaries, lireAffectations } from '../session.js';
import { h, aujourdhui, long, pl, parId, nomDe, couvre } from '../outils.js';
import { formulaire, toast } from '../ui.js';
import { ajouterPhoto, lirePhotos, vignettes, boutonPhoto } from '../photos.js';
import { tr, libelles } from '../langue.js';

const METEO = libelles({ ensoleille: 'Ensoleillé', couvert: 'Couvert', pluie: 'Pluie', gel: 'Gel', neige: 'Neige', vent_fort: 'Vent fort' });

export async function afficher({ filtres, rafraichir }) {
  const [tous, salaries] = await Promise.all([lireChantiers(), lireSalaries()]);
  const chantiers = tous.map((c) => ({ ...c, id: c.chantier_id }));
  if (!chantiers.length) return { html: h`<section class="wrap head"><h1>Journal de chantier</h1></section><section class="wrap"><div class="pan vide">Aucun chantier.</div></section>` };
  const c = chantiers.find((x) => x.id === filtres.journal) || chantiers.find((x) => planifie(x) && x.statut === 'en_cours') || chantiers[0], P = planifie(c), S = parId(salaries);
  const entrees = await lire(db.from('journal_chantier').select('*').eq('chantier_id', c.id).order('jour', { ascending: false }).limit(60));
  const photos = await lirePhotos('journal_id', entrees.map((e) => e.id));
  const fait = async (m) => { await rafraichir(); toast(m); };
  const effectifPrevu = async (j) => { const l = (await lireAffectations(j, j)).filter((a) => a.chantier_id === c.id && couvre(a, j)); return new Set(l.filter((a) => a.salarie_id).map((a) => a.salarie_id)).size + l.reduce((n, a) => n + (a.effectif_prevu || 0), 0); };
  return {
    html: h`<section class="wrap head"><div><h1>Journal de chantier</h1><p class="mut">Une entrée par jour : météo, effectif, événements, livraisons et photos. Utile en cas d'intempéries ou de litige.</p></div>${P ? h`<div class="hb"><button class="btn pri" data-act="entree">Nouvelle entrée</button></div>` : ''}</section>
    <section class="wrap filters"><label>Chantier<select data-chg="ch">${chantiers.map((x) => h`<option value="${x.id}" ${x.id === c.id ? h`selected` : ''}>${x.nom}</option>`)}</select></label><button class="btn" data-act="imprimer">Imprimer</button></section>
    <section class="wrap"><div class="pan">${entrees.length ? entrees.map((e) => h`<div class="jr"><div class="jrh"><b>${long(e.jour)}</b><span class="chip">${METEO[e.meteo]}</span>${e.intemperie ? h`<span class="st st-bloque">Arrêt intempéries</span>` : ''}<span class="chip">${pl(e.effectif, 'personne')}</span><span class="sm mut">par ${nomDe(S.get(e.saisi_par))}</span></div><p>${e.evenements}</p>${vignettes(photos.filter((p) => p.journal_id === e.id))}${P ? h`<div class="ordre np"><button class="btn pt1" data-act="entree" data-id="${e.id}">Modifier</button>${boutonPhoto(h`data-e="${e.id}"`)}</div>` : ''}</div>`) : h`<p class="vide">Aucune entrée pour ce chantier.</p>`}</div></section>`,
    changements: { ch: (el) => { filtres.journal = Number(el.value); rafraichir(); }, photo: async (el) => { toast(tr('Envoi de la photo…')); await ajouterPhoto(el.files[0], c.id, { journal_id: Number(el.dataset.e) }); await fait(tr('Photo ajoutée')); } },
    actions: { entree: async (el) => {
      const e = entrees.find((x) => x.id === Number(el.dataset.id));
      formulaire({ titre: e ? tr("Modifier l'entrée") : tr('Nouvelle entrée'), champs: [
        { nom: 'jour', libelle: tr('Jour'), type: 'date', requis: true, max: aujourdhui(), valeur: e?.jour ?? aujourdhui() }, { nom: 'meteo', libelle: tr('Météo'), type: 'select', valeur: e?.meteo ?? 'couvert', options: Object.entries(METEO) },
        { nom: 'effectif', libelle: tr('Effectif présent'), type: 'number', min: 0, requis: true, valeur: e?.effectif ?? await effectifPrevu(aujourdhui()), aide: tr("Proposé d'après le planning du jour.") }, { nom: 'intemperie', libelle: tr('Arrêt pour intempéries'), type: 'case', valeur: e?.intemperie },
        { nom: 'evenements', libelle: tr('Événements du jour'), type: 'texte_long', requis: true, large: true, valeur: e?.evenements, exemple: tr('Ex. coulage du plancher haut RDC, 18 m³'), aide: tr("Ne nommez pas de salarié (santé, accident, comportement).") }],
      envoyer: async (v) => { await ecrire(e ? db.from('journal_chantier').update(v).eq('id', e.id) : db.from('journal_chantier').insert({ ...v, chantier_id: c.id })); await fait(tr('Journal enregistré')); } });
    } },
  };
}
