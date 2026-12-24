import { db, lire, ecrire } from '../supabase.js';
import { planifie, gere, lireSalaries, lirePhases, lireTaches } from '../session.js';
import { h, court, aujourdhui, jourOuvre, plus, pl, point, parId, nomDe, metier, pastille, enRetard, STATUTS_TACHE, CRENEAUX, ENCHAINEMENTS } from '../outils.js';
import { formulaire, toast } from '../ui.js';
import { ajouterPhoto, lirePhotos, vignettes, boutonPhoto } from '../photos.js';

/** Création ou modification d'une tâche. */
export async function formulaireTache({ chantierId, phaseId, phases, tache, apres }) {
  phases ||= await lirePhases(chantierId);
  if (!phases.length) return toast("Ajoutez d'abord une phase à ce chantier.");
  const debut = jourOuvre(aujourdhui());
  const majMotif = (form) => { form.motif_blocage.closest('label').hidden = form.statut.value !== 'bloquee'; };
  const form = formulaire({
    titre: tache ? 'Modifier la tâche' : 'Nouvelle tâche',
    champs: [
      { nom: 'libelle', libelle: 'Intitulé', requis: true, valeur: tache?.libelle, large: true, exemple: 'Ex. Coffrage voiles R+1' },
      { nom: 'phase_id', libelle: 'Phase', type: 'select', nombre: true, valeur: tache?.phase_id ?? phaseId, options: phases.map((p) => [p.id, p.libelle]) },
      { nom: 'statut', libelle: 'Statut', type: 'select', valeur: tache?.statut ?? 'a_faire', options: Object.entries(STATUTS_TACHE) },
      { nom: 'date_debut_prevue', libelle: 'Début prévu', type: 'date', requis: true, valeur: tache?.date_debut_prevue ?? debut },
      { nom: 'date_fin_prevue', libelle: 'Fin prévue', type: 'date', requis: true, valeur: tache?.date_fin_prevue ?? jourOuvre(plus(debut, 4)) },
      { nom: 'avancement_pct', libelle: 'Avancement (%)', type: 'number', min: 0, max: 100, valeur: tache?.avancement_pct ?? 0 },
      { nom: 'motif_blocage', libelle: 'Motif du blocage', valeur: tache?.motif_blocage, exemple: 'Ex. attente livraison acier' },
      { nom: 'description', libelle: 'Note', type: 'texte_long', valeur: tache?.description, large: true, aide: 'Pas de donnée personnelle dans les notes.' }],
    surChangement: majMotif,
    envoyer: async (v) => {
      if (v.date_fin_prevue < v.date_debut_prevue) throw { message: 'La date de fin précède la date de début.' };
      if (v.statut === 'bloquee' && !v.motif_blocage) throw { message: 'Indiquez le motif du blocage.' };
      v.avancement_pct ??= 0;
      if (v.statut === 'a_faire' && v.avancement_pct > 0) v.statut = 'en_cours';
      if (v.avancement_pct === 100 && v.statut === 'en_cours') v.statut = 'terminee';
      await ecrire(tache ? db.from('taches').update(v).eq('id', tache.id) : db.from('taches').insert({ ...v, chantier_id: chantierId, ordre: 99 }));
      await apres();
    },
    supprimer: tache && { action: async () => { await ecrire(db.from('taches').delete().eq('id', tache.id)); location.hash = `#/chantier/${chantierId}`; toast('Tâche supprimée'); } },
  });
  majMotif(form);
}

export async function afficher({ params, rafraichir }) {
  const id = Number(params[0]);
  const t = await lire(db.from('taches').select('*').eq('id', id).maybeSingle());
  if (!t) return { html: h`<section class="wrap"><div class="pan vide">Cette tâche n'existe plus ou n'est pas visible avec votre compte.<br><a class="lnk" href="#/taches">Voir les tâches</a></div></section>` };
  const [c, phases, toutes, affs, liens, salaries, st, equipes, membres, duChantier, conflits, photos] = await Promise.all([
    lire(db.from('chantiers').select('*').eq('id', t.chantier_id).single()), lirePhases(t.chantier_id), lireTaches(t.chantier_id),
    lire(db.from('affectations_tache').select('*').eq('tache_id', id).order('date_debut')),
    lire(db.from('enchainements_taches').select('*').or(`tache_precedente_id.eq.${id},tache_suivante_id.eq.${id}`)),
    lireSalaries(), lire(db.from('sous_traitants').select('*').order('raison_sociale')), lire(db.from('equipes').select('*').eq('actif', true).order('nom')),
    lire(db.from('membres_equipe').select('*')), lire(db.from('affectations_chantier').select('salarie_id').eq('chantier_id', t.chantier_id)),
    lire(db.from('conflits_affectation').select('*').or(`tache_1_id.eq.${id},tache_2_id.eq.${id}`)), lirePhotos('tache_id', [id])]);
  const s = parId(salaries), T = parId(toutes), sst = parId(st), eq = parId(equipes), P = planifie(c);
  const phase = phases.find((p) => p.id === t.phase_id);
  const enConflit = new Set(conflits.flatMap((x) => [x.affectation_1_id, x.affectation_2_id]));
  const presents = new Set(duChantier.map((x) => x.salarie_id));
  const fait = async (m) => { await rafraichir(); if (m) toast(m); };

  const html = h`<section class="wrap head"><div><a class="lnk" href="#/chantier/${c.id}">← ${c.nom}</a><h1>${t.libelle}</h1><p class="mut">${point(c.id)} ${phase?.libelle}</p></div>
    ${P ? h`<div class="hb"><button class="btn pri" data-act="modifier">Modifier</button></div>` : ''}</section>
  <section class="wrap deux"><div class="pan"><div style="margin-bottom:14px">${pastille(t.statut)} ${enRetard(t) ? h`<span class="lt sm">En retard</span>` : ''}</div>
      <div class="pr"><b>${t.avancement_pct} %</b><div class="bar"><i style="width:${t.avancement_pct}%;background:var(--ink)"></i></div></div>
      <dl class="def" style="margin:16px 0 0"><dt>Prévu</dt><dd>${court(t.date_debut_prevue)} → ${court(t.date_fin_prevue)}</dd>${t.date_debut_reelle ? h`<dt>Réel</dt><dd>${court(t.date_debut_reelle)} → ${t.date_fin_reelle ? court(t.date_fin_reelle) : 'en cours'}</dd>` : ''}${t.motif_blocage ? h`<dt>Blocage</dt><dd class="lt">${t.motif_blocage}</dd>` : ''}${t.description ? h`<dt>Note</dt><dd>${t.description}</dd>` : ''}</dl></div>
    <div class="pan"><div class="head" style="align-items:center"><h3>Affectations</h3>${P ? h`<button class="btn pt1" data-act="affecter">Affecter</button>` : ''}</div>
      <ul class="liste">${affs.length ? affs.map((a) => h`<li><span><b>${a.salarie_id ? nomDe(s.get(a.salarie_id)) : sst.get(a.sous_traitant_id)?.raison_sociale}</b>${a.effectif_prevu ? ` (${pl(a.effectif_prevu, 'compagnon')})` : ''}${a.equipe_id ? h` <span class="mut sm">${eq.get(a.equipe_id)?.nom}</span>` : ''}<br><span class="sm mut">${court(a.date_debut)} → ${court(a.date_fin)} · ${CRENEAUX[a.creneau].toLowerCase()}</span>${enConflit.has(a.id) ? h` <span class="lt sm">Conflit</span>` : ''}</span>${P ? h`<button class="btn pt1" data-act="retirer" data-id="${a.id}">Retirer</button>` : ''}</li>`) : h`<li class="mut">Personne n'est affecté.</li>`}</ul></div>
    <div class="pan"><div class="head" style="align-items:center"><h3>Enchaînements</h3>${P ? h`<button class="btn pt1" data-act="enchainer">Ajouter</button>` : ''}</div>
      <ul class="liste">${liens.length ? liens.map((e) => { const avant = e.tache_suivante_id === id, autre = T.get(avant ? e.tache_precedente_id : e.tache_suivante_id); return h`<li><span><span class="sm mut">${avant ? 'Après' : 'Avant'} · ${ENCHAINEMENTS[e.type_enchainement].toLowerCase()}${e.decalage_jours ? ` · ${e.decalage_jours > 0 ? '+' : ''}${e.decalage_jours} j` : ''}</span><br><a href="#/tache/${autre?.id}" style="color:inherit"><b>${autre?.libelle}</b></a></span>${P ? h`<button class="btn pt1" data-act="delier" data-id="${e.id}">Retirer</button>` : ''}</li>`; }) : h`<li class="mut">Aucun enchaînement.</li>`}</ul></div>
    <div class="pan"><div class="head" style="align-items:center"><h3>Photos</h3>${P ? boutonPhoto('') : ''}</div><div style="margin-top:10px">${photos.length ? vignettes(photos) : h`<p class="mut">Aucune photo.</p>`}</div></div></section>`;

  return { html, changements: { photo: async (el) => { toast('Envoi de la photo…'); await ajouterPhoto(el.files[0], c.id, { tache_id: id }); await fait('Photo ajoutée'); } },
    actions: {
      modifier: () => formulaireTache({ chantierId: c.id, phases, tache: t, apres: () => fait('Tâche enregistrée') }),
      retirer: async (el) => { await ecrire(db.from('affectations_tache').delete().eq('id', el.dataset.id)); await fait('Affectation retirée'); },
      delier: async (el) => { await ecrire(db.from('enchainements_taches').delete().eq('id', el.dataset.id)); await fait('Enchaînement retiré'); },
      enchainer: () => formulaire({ titre: 'Ajouter un enchaînement', champs: [
        { nom: 'precedente', libelle: 'Cette tâche vient après', type: 'select', nombre: true, large: true, options: toutes.filter((x) => x.id !== id).map((x) => [x.id, `${phases.find((p) => p.id === x.phase_id)?.libelle} · ${x.libelle}`]) },
        { nom: 'type', libelle: "Type d'enchaînement", type: 'select', options: [['fin_debut', "Fin-début : commence quand l'autre finit"], ['debut_debut', "Début-début : commencent ensemble"], ['fin_fin', 'Fin-fin : finissent ensemble']] },
        { nom: 'decalage', libelle: 'Décalage (jours)', type: 'number', valeur: 0, aide: 'Ex. 2 jours de séchage. Négatif : recouvrement.' }],
      envoyer: async (v) => { await ecrire(db.from('enchainements_taches').insert({ chantier_id: c.id, tache_precedente_id: v.precedente, tache_suivante_id: id, type_enchainement: v.type, decalage_jours: v.decalage ?? 0 })); await fait('Enchaînement ajouté'); } }),
      affecter: () => formulaire({ titre: 'Affecter à la tâche', valider: 'Affecter', champs: [
        { nom: 'equipe', libelle: 'Équipe entière', type: 'select', nombre: true, options: [['', 'Aucune'], ...equipes.map((e) => [e.id, `${e.nom} (${membres.filter((m) => m.equipe_id === e.id).length})`])] },
        { nom: 'creneau', libelle: 'Créneau', type: 'select', options: Object.entries(CRENEAUX) },
        { nom: 'debut', libelle: 'Du', type: 'date', requis: true, valeur: t.date_debut_prevue }, { nom: 'fin', libelle: 'Au', type: 'date', requis: true, valeur: t.date_fin_prevue },
        { nom: 'st', libelle: 'Sous-traitant', type: 'select', nombre: true, options: [['', 'Aucun'], ...st.filter((x) => x.actif).map((x) => [x.id, x.raison_sociale])] },
        { nom: 'effectif', libelle: 'Effectif du sous-traitant', type: 'number', min: 1 },
        { nom: 'qui', libelle: 'Salariés du chantier', type: 'cases', vide: "L'équipe du chantier est vide : composez-la depuis la fiche du chantier.", options: salaries.filter((x) => x.actif && presents.has(x.id)).map((x) => [x.id, nomDe(x), metier(x)]) }],
      envoyer: async (v) => {
        if (v.fin < v.debut) throw { message: 'La date de fin précède la date de début.' };
        const qui = new Set(v.qui.map(Number));
        if (!qui.size && !v.equipe && !v.st) throw { message: 'Choisissez une équipe, un salarié ou un sous-traitant.' };
        const deLEquipe = membres.filter((m) => m.equipe_id === v.equipe && s.get(m.salarie_id)?.actif).map((m) => m.salarie_id);
        const manquants = deLEquipe.filter((x) => !presents.has(x));
        if (manquants.length) {
          if (!gere(c)) throw { message: `Pas dans l'équipe du chantier : ${manquants.map((x) => nomDe(s.get(x))).join(', ')}. Le conducteur doit les ajouter.` };
          await ecrire(db.from('affectations_chantier').insert(manquants.map((x) => ({ chantier_id: c.id, salarie_id: x }))));
        }
        const base = { chantier_id: c.id, tache_id: id, date_debut: v.debut, date_fin: v.fin, creneau: v.creneau };
        deLEquipe.forEach((x) => qui.delete(x));   // déjà affectés avec l'équipe
        const lignes = [...deLEquipe.map((x) => ({ ...base, salarie_id: x, equipe_id: v.equipe, sous_traitant_id: null, effectif_prevu: null })),
          ...[...qui].map((x) => ({ ...base, salarie_id: x, equipe_id: null, sous_traitant_id: null, effectif_prevu: null }))];
        if (v.st) lignes.push({ ...base, salarie_id: null, equipe_id: null, sous_traitant_id: v.st, effectif_prevu: v.effectif });
        const crees = new Set((await ecrire(db.from('affectations_tache').insert(lignes))).map((a) => a.id));
        const cf = await lire(db.from('conflits_affectation').select('*').or(`tache_1_id.eq.${id},tache_2_id.eq.${id}`));
        const noms = [...new Set(cf.filter((x) => crees.has(x.affectation_1_id) || crees.has(x.affectation_2_id)).map((x) => `${x.prenom} ${x.nom}`))];
        await fait(noms.length ? `Enregistré, avec un conflit d'affectation : ${noms.join(', ')}` : 'Affectation enregistrée');
      } }),
    } };
}
