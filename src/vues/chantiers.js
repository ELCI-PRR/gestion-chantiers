import { db, lire } from '../supabase.js';
import { session, roleEst, lireChantiers, lireSalaries, lirePhases } from '../session.js';
import { h, aujourdhui, court, pl, point, couleur, parId, grouper, nomDe, STATUTS_CHANTIER } from '../outils.js';
import { formulaire, toast } from '../ui.js';
import { tr } from '../langue.js';

const etat = (p) => p.statut === 'terminee' ? 'd' : p.statut === 'a_faire' ? '' : 'c';

export function carte(c, phases, salaries) {
  const courante = phases.find((p) => ['en_cours', 'bloquee'].includes(p.statut)) || phases.find((p) => p.statut !== 'terminee') || phases.at(-1);
  return h`<a class="pan card" href="#/chantier/${c.chantier_id}">
    <div class="ct">${point(c.chantier_id)}<h3>${c.nom}</h3><span class="tag">${STATUTS_CHANTIER[c.statut]}</span></div>
    <p class="mut sm">${[c.maitre_ouvrage, c.ville, nomDe(salaries.get(c.conducteur_id))].filter(Boolean).join(' · ')}</p>
    <div class="pr"><b>${c.avancement_pct} %</b><div class="bar"><i style="width:${c.avancement_pct}%;background:${couleur(c.chantier_id)}"></i></div></div>
    <div class="steps">${phases.map((p) => h`<i class="${etat(p)}" title="${p.libelle}"></i>`)}</div>
    <div class="meta"><span>Phase : <b>${courante?.libelle || tr('aucune')}</b></span><span>${court(c.date_debut_prevue)} → ${court(c.date_fin_prevue)}</span></div>
    <div class="meta"><span>${pl(c.nb_taches, 'tâche')}${c.type_ouvrage ? ` · ${c.type_ouvrage}` : ''}</span>${c.nb_retards ? h`<span class="lt">${c.nb_retards} en retard</span>` : c.en_retard ? h`<span class="lt">Fin dépassée</span>` : ''}</div>
  </a>`;
}

async function nouveau() {
  const [modeles, phases, salaries, chantiers] = await Promise.all([
    lire(db.from('modeles_chantier').select('*').eq('actif', true).order('type_ouvrage')),
    lire(db.from('modeles_phases').select('*').order('ordre')), lireSalaries(), lireChantiers()]);
  if (!modeles.length) return toast(tr("Aucun modèle d'étapes actif : créez-en un dans Administration."));
  const direction = roleEst('direction');
  const annee = aujourdhui().slice(0, 4);
  const numeros = chantiers.map((c) => c.code.match(new RegExp(`^${annee}-(\\d+)$`))?.[1]).filter(Boolean).map(Number);
  const optionsPhases = (id) => phases.filter((p) => String(p.modele_id) === String(id)).map((p) => [p.id, p.libelle, tr`${p.lot_libelle} · ${p.duree_semaines} sem.`]);
  const champPhases = (id) => { const o = optionsPhases(id); return { nom: 'phases', libelle: tr('Phases à reprendre du modèle'), type: 'cases', options: o, valeur: o.map((x) => x[0]) }; };
  const champs = [
    { nom: 'nom', libelle: tr('Nom du chantier'), requis: true },
    { nom: 'code', libelle: tr('Code'), requis: true, valeur: `${annee}-${String(Math.max(0, ...numeros) + 1).padStart(3, '0')}` },
    { nom: 'modele', libelle: tr("Type d'ouvrage"), type: 'select', nombre: true, options: modeles.map((m) => [m.id, m.type_ouvrage]), valeur: modeles[0].id },
    ...(direction ? [{ nom: 'conducteur', libelle: tr('Conducteur de travaux'), type: 'select', nombre: true, requis: true, options: [['', tr('Choisir')], ...salaries.filter((s) => s.actif && s.role === 'conducteur_travaux').map((s) => [s.id, nomDe(s)])] }] : []),
    { nom: 'mo', libelle: tr("Maître d'ouvrage") },
    { nom: 'adresse', libelle: tr('Adresse') },
    { nom: 'cp', libelle: tr('Code postal') }, { nom: 'ville', libelle: tr('Commune') },
    { nom: 'debut', libelle: tr('Début'), type: 'date', requis: true, valeur: aujourdhui() },
    { nom: 'fin', libelle: tr('Fin prévue'), type: 'date', aide: tr('Vide : calculée à partir des durées du modèle.') },
    champPhases(modeles[0].id)];
  formulaire({
    titre: tr('Nouveau chantier'), valider: tr('Créer le chantier'), champs,
    info: tr("Les lots, les phases, les tâches types et leurs enchaînements sont créés à partir du modèle. Vous pourrez ensuite les ajuster."),
    surChangement: (form, nom) => {
      if (nom !== 'modele') return;
      const cases = form.querySelector('fieldset .who');
      cases.innerHTML = h`${optionsPhases(form.modele.value).map(([k, l, d]) => h`<label class="ck"><input type="checkbox" name="phases" value="${k}" checked><span>${l}<small>${d}</small></span></label>`)}`;
    },
    envoyer: async (v) => {
      if (!v.phases.length) throw { message: tr('Gardez au moins une phase.') };
      const id = await lire(db.rpc('creer_chantier_depuis_modele', {
        p_modele_id: v.modele, p_code: v.code, p_nom: v.nom, p_date_debut: v.debut, p_date_fin: v.fin, p_maitre_ouvrage: v.mo,
        p_adresse: v.adresse, p_code_postal: v.cp, p_ville: v.ville, p_conducteur_id: v.conducteur ?? session.moi.id,
        p_phases_exclues: optionsPhases(v.modele).map((x) => x[0]).filter((x) => !v.phases.includes(String(x))) }));
      toast(tr('Chantier créé. Composez son équipe, puis lancez-le.'));
      location.hash = `#/chantier/${id}`;
    },
  });
}

export async function afficher({ params, filtres, rafraichir }) {
  const [chantiers, salaries, phases] = await Promise.all([lireChantiers(), lireSalaries(), lirePhases()]);
  const s = parId(salaries), p = grouper(phases, (x) => x.chantier_id);
  const f = filtres.statutChantier || '';
  const l = chantiers.filter((c) => !f || c.statut === f);
  const creer = roleEst('direction', 'conducteur_travaux');
  return {
    html: h`<section class="wrap head"><div><h1>Chantiers</h1><p class="mut">${pl(chantiers.length, 'chantier')}. Ouvrez un chantier pour voir ses lots, ses phases et ses tâches.</p></div>${creer ? h`<div class="hb"><button class="btn pri" data-act="nouveau">Nouveau chantier</button></div>` : ''}</section>
    <section class="wrap filters"><label>Statut<select data-chg="statut"><option value="">Tous</option>${Object.entries(STATUTS_CHANTIER).map(([k, v]) => h`<option value="${k}" ${k === f ? h`selected` : ''}>${v}</option>`)}</select></label></section>
    <section class="wrap cards">${l.length ? l.map((c) => carte(c, p.get(c.chantier_id) || [], s)) : h`<div class="pan vide">Aucun chantier.</div>`}</section>`,
    actions: { nouveau },
    changements: { statut: (el) => { filtres.statutChantier = el.value; rafraichir(); } },
    apres: () => { if (params[0] === 'nouveau' && creer) { history.replaceState(null, '', '#/chantiers'); nouveau().catch((e) => toast(e.message)); } },
  };
}
