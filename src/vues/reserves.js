import { db, lire, ecrire } from '../supabase.js';
import { planifie, estReferent, roleEst, lireChantiers } from '../session.js';
import { h, aujourdhui, court, point, parId } from '../outils.js';
import { formulaire, toast } from '../ui.js';
import { ajouterPhoto, lirePhotos, vignettes, boutonPhoto } from '../photos.js';
import { tr, libelles } from '../langue.js';

const STATUTS = libelles({ ouverte: ['Ouverte', 'bloque'], levee_declaree: ['Levée déclarée', 'cours'], levee_validee: ['Levée validée', 'fait'] });

export async function afficher({ filtres, rafraichir }) {
  const f = filtres.reserves ||= { ch: '', st: '' };
  const [tous, reserves, lots] = await Promise.all([lireChantiers(), lire(db.from('reserves').select('*').order('statut').order('id', { ascending: false })), lire(db.from('lots').select('*').order('ordre'))]);
  const chantiers = tous.map((c) => ({ ...c, id: c.chantier_id })), C = parId(chantiers), L = parId(lots), miens = chantiers.filter((c) => planifie(c));
  const l = reserves.filter((r) => (!f.ch || r.chantier_id === Number(f.ch)) && (!f.st || r.statut === f.st));
  const photos = await lirePhotos('reserve_id', l.map((r) => r.id));
  const fait = async (m) => { await rafraichir(); toast(m); };
  const passer = (statut, m) => async (el) => { await ecrire(db.from('reserves').update({ statut }).eq('id', el.dataset.id)); await fait(m); };
  const boutons = (r) => { const c = C.get(r.chantier_id); if (!c) return ''; return h`<div class="ordre">${r.statut === 'ouverte' && roleEst('chef_chantier') ? h`<button class="btn pt1" data-act="declarer" data-id="${r.id}">Déclarer levée</button>` : ''}${r.statut === 'levee_declaree' && estReferent(c) ? h`<button class="btn pt1 pri" data-act="valider" data-id="${r.id}">Valider la levée</button><button class="btn pt1" data-act="refuser" data-id="${r.id}">Refuser</button>` : ''}${planifie(c) && r.statut !== 'levee_validee' ? boutonPhoto(h`data-r="${r.id}" data-c="${c.id}"`) : ''}</div>`; };
  return {
    html: h`<section class="wrap head"><div><h1>Réserves</h1><p class="mut">Réserves internes et réserves de réception (OPR). Le chef de chantier déclare la levée, le conducteur la valide.</p></div>${miens.length ? h`<div class="hb"><button class="btn" data-act="imprimer">Imprimer</button><button class="btn pri" data-act="nouvelle">Ouvrir une réserve</button></div>` : ''}</section>
    <section class="wrap filters"><label>Chantier<select data-chg="ch"><option value="">Tous</option>${chantiers.map((c) => h`<option value="${c.id}" ${String(c.id) === f.ch ? h`selected` : ''}>${c.nom}</option>`)}</select></label><label>Statut<select data-chg="st"><option value="">Tous</option>${Object.entries(STATUTS).map(([k, v]) => h`<option value="${k}" ${k === f.st ? h`selected` : ''}>${v[0]}</option>`)}</select></label></section>
    <section class="wrap"><div class="pan scroll">${l.length ? h`<table class="stack fixe"><thead><tr><th>Chantier</th><th>Localisation</th><th>Description</th><th>Statut</th><th>Action</th></tr></thead><tbody>${l.map((r) => h`<tr><td>${point(r.chantier_id)} ${C.get(r.chantier_id)?.nom}<br><span class="sm mut">${L.get(r.lot_id)?.libelle}</span></td><td>${r.localisation}</td><td>${r.description}<br><span class="sm mut">${r.type_reserve === 'opr' ? tr('OPR') : tr('Interne')} · ouverte le ${court(r.ouverte_le.slice(0, 10))}</span>${r.echeance ? h` <span class="sm ${r.statut !== 'levee_validee' && r.echeance < aujourdhui() ? 'lt' : 'mut'}">· à lever avant le ${court(r.echeance)}</span>` : ''}${vignettes(photos.filter((p) => p.reserve_id === r.id))}</td><td><span class="st st-${STATUTS[r.statut][1]}">${STATUTS[r.statut][0]}</span></td><td>${boutons(r)}</td></tr>`)}</tbody></table>` : h`<p class="vide">Aucune réserve.</p>`}</div></section>`,
    changements: { ch: (el) => { f.ch = el.value; rafraichir(); }, st: (el) => { f.st = el.value; rafraichir(); }, photo: async (el) => { toast(tr('Envoi de la photo…')); await ajouterPhoto(el.files[0], Number(el.dataset.c), { reserve_id: Number(el.dataset.r) }); await fait(tr('Photo ajoutée')); } },
    actions: {
      declarer: passer('levee_declaree', tr('Levée déclarée, à valider par le conducteur')), valider: passer('levee_validee', tr('Levée validée')), refuser: passer('ouverte', tr('Levée refusée, la réserve est de nouveau ouverte')),
      nouvelle: () => {
        const optionsLots = (id) => [['', tr('Sans lot')], ...lots.filter((x) => x.chantier_id === Number(id)).map((x) => [x.id, x.libelle])], premier = miens.find((c) => String(c.id) === f.ch) || miens[0];
        formulaire({ titre: tr('Ouvrir une réserve'), champs: [
          { nom: 'chantier_id', libelle: tr('Chantier'), type: 'select', nombre: true, valeur: premier.id, options: miens.map((c) => [c.id, c.nom]) }, { nom: 'lot_id', libelle: tr('Lot'), type: 'select', nombre: true, options: optionsLots(premier.id) },
          { nom: 'type_reserve', libelle: tr('Type'), type: 'select', options: [['interne', tr('Interne')], ['opr', tr('OPR (réception)')]] }, { nom: 'echeance', libelle: tr('À lever avant le'), type: 'date' },
          { nom: 'localisation', libelle: tr('Localisation'), requis: true, large: true, exemple: tr('Ex. Bâtiment A, R+1, voile V3') }, { nom: 'description', libelle: tr('Description'), type: 'texte_long', requis: true, large: true, exemple: tr('Ex. Armatures apparentes en sous-face de dalle') }],
        surChangement: (form, nom) => { if (nom === 'chantier_id') form.lot_id.innerHTML = h`${optionsLots(form.chantier_id.value).map(([k, v]) => h`<option value="${k}">${v}</option>`)}`; },
        envoyer: async (v) => { await ecrire(db.from('reserves').insert(v)); await fait(tr('Réserve ouverte')); } });
      } },
  };
}
