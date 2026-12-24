import { db, lire, ecrire } from '../supabase.js';
import { planifie, gere, lireSalaries, lirePhases, lireTaches } from '../session.js';
import { h, court, aujourdhui, jourOuvre, plus, pl, point, parId, nomDe, metier, pastille, enRetard, STATUTS_TACHE, CRENEAUX, ENCHAINEMENTS } from '../outils.js';
import { formulaire, toast } from '../ui.js';
import { ajouterPhoto, lirePhotos, vignettes, boutonPhoto } from '../photos.js';
import { tr } from '../langue.js';

/** Création ou modification d'une tâche. */
export async function formulaireTache({ chantierId, phaseId, phases, tache, apres }) {
  phases ||= await lirePhases(chantierId);
  if (!phases.length) return toast(tr("Ajoutez d'abord une phase à ce chantier."));
  const debut = jourOuvre(aujourdhui());
  const majMotif = (form) => { form.motif_blocage.closest('label').hidden = form.statut.value !== 'bloquee'; };
  const form = formulaire({
    titre: tache ? tr('Modifier la tâche') : tr('Nouvelle tâche'),
    champs: [
      { nom: 'libelle', libelle: tr('Intitulé'), requis: true, valeur: tache?.libelle, large: true, exemple: tr('Ex. Coffrage voiles R+1') },
      { nom: 'phase_id', libelle: tr('Phase'), type: 'select', nombre: true, valeur: tache?.phase_id ?? phaseId, options: phases.map((p) => [p.id, p.libelle]) },
      { nom: 'statut', libelle: tr('Statut'), type: 'select', valeur: tache?.statut ?? 'a_faire', options: Object.entries(STATUTS_TACHE) },
      { nom: 'date_debut_prevue', libelle: tr('Début prévu'), type: 'date', requis: true, valeur: tache?.date_debut_prevue ?? debut },
      { nom: 'date_fin_prevue', libelle: tr('Fin prévue'), type: 'date', requis: true, valeur: tache?.date_fin_prevue ?? jourOuvre(plus(debut, 4)) },
      { nom: 'avancement_pct', libelle: tr('Avancement (%)'), type: 'number', min: 0, max: 100, valeur: tache?.avancement_pct ?? 0 },
      { nom: 'motif_blocage', libelle: tr('Motif du blocage'), valeur: tache?.motif_blocage, exemple: tr('Ex. attente livraison acier') },
      { nom: 'description', libelle: tr('Note'), type: 'texte_long', valeur: tache?.description, large: true, aide: tr('Pas de donnée personnelle dans les notes.') }],
    surChangement: majMotif,
    envoyer: async (v) => {
      if (v.date_fin_prevue < v.date_debut_prevue) throw { message: tr('La date de fin précède la date de début.') };
      if (v.statut === 'bloquee' && !v.motif_blocage) throw { message: tr('Indiquez le motif du blocage.') };
      v.avancement_pct ??= 0;
      if (v.statut === 'a_faire' && v.avancement_pct > 0) v.statut = 'en_cours';
      if (v.avancement_pct === 100 && v.statut === 'en_cours') v.statut = 'terminee';
      await ecrire(tache ? db.from('taches').update(v).eq('id', tache.id) : db.from('taches').insert({ ...v, chantier_id: chantierId, ordre: 99 }));
      await apres();
    },
    supprimer: tache && { action: async () => { await ecrire(db.from('taches').delete().eq('id', tache.id)); location.hash = `#/chantier/${chantierId}`; toast(tr('Tâche supprimée')); } },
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
      <dl class="def" style="margin:16px 0 0"><dt>Prévu</dt><dd>${court(t.date_debut_prevue)} → ${court(t.date_fin_prevue)}</dd>${t.date_debut_reelle ? h`<dt>Réel</dt><dd>${court(t.date_debut_reelle)} → ${t.date_fin_reelle ? court(t.date_fin_reelle) : tr('en cours')}</dd>` : ''}${t.motif_blocage ? h`<dt>Blocage</dt><dd class="lt">${t.motif_blocage}</dd>` : ''}${t.description ? h`<dt>Note</dt><dd>${t.description}</dd>` : ''}</dl></div>
    <div class="pan"><div class="head" style="align-items:center"><h3>Affectations</h3>${P ? h`<button class="btn pt1" data-act="affecter">Affecter</button>` : ''}</div>
      <ul class="liste">${affs.length ? affs.map((a) => h`<li><span><b>${a.salarie_id ? nomDe(s.get(a.salarie_id)) : sst.get(a.sous_traitant_id)?.raison_sociale}</b>${a.effectif_prevu ? ` (${pl(a.effectif_prevu, 'compagnon')})` : ''}${a.equipe_id ? h` <span class="mut sm">${eq.get(a.equipe_id)?.nom}</span>` : ''}<br><span class="sm mut">${court(a.date_debut)} → ${court(a.date_fin)} · ${CRENEAUX[a.creneau].toLowerCase()}</span>${enConflit.has(a.id) ? h` <span class="lt sm">Conflit</span>` : ''}</span>${P ? h`<button class="btn pt1" data-act="retirer" data-id="${a.id}">Retirer</button>` : ''}</li>`) : h`<li class="mut">Personne n'est affecté.</li>`}</ul></div>
    <div class="pan"><div class="head" style="align-items:center"><h3>Enchaînements</h3>${P ? h`<button class="btn pt1" data-act="enchainer">Ajouter</button>` : ''}</div>
      <ul class="liste">${liens.length ? liens.map((e) => { const avant = e.tache_suivante_id === id, autre = T.get(avant ? e.tache_precedente_id : e.tache_suivante_id); return h`<li><span><span class="sm mut">${avant ? tr('Après') : tr('Avant')} · ${ENCHAINEMENTS[e.type_enchainement].toLowerCase()}${e.decalage_jours ? tr` · ${e.decalage_jours > 0 ? '+' : ''}${e.decalage_jours} j` : ''}</span><br><a href="#/tache/${autre?.id}" style="color:inherit"><b>${autre?.libelle}</b></a></span>${P ? h`<button class="btn pt1" data-act="delier" data-id="${e.id}">Retirer</button>` : ''}</li>`; }) : h`<li class="mut">Aucun enchaînement.</li>`}</ul></div>
    <div class="pan"><div class="head" style="align-items:center"><h3>Photos</h3>${P ? boutonPhoto('') : ''}</div><div style="margin-top:10px">${photos.length ? vignettes(photos) : h`<p class="mut">Aucune photo.</p>`}</div></div></section>`;

  return { html, changements: { photo: async (el) => { toast(tr('Envoi de la photo…')); await ajouterPhoto(el.files[0], c.id, { tache_id: id }); await fait(tr('Photo ajoutée')); } },
    actions: {
      modifier: () => formulaireTache({ chantierId: c.id, phases, tache: t, apres: () => fait(tr('Tâche enregistrée')) }),
      retirer: async (el) => { await ecrire(db.from('affectations_tache').delete().eq('id', el.dataset.id)); await fait(tr('Affectation retirée')); },
      delier: async (el) => { await ecrire(db.from('enchainements_taches').delete().eq('id', el.dataset.id)); await fait(tr('Enchaînement retiré')); },
      enchainer: () => formulaire({ titre: tr('Ajouter un enchaînement'), champs: [
        { nom: 'precedente', libelle: tr('Cette tâche vient après'), type: 'select', nombre: true, large: true, options: toutes.filter((x) => x.id !== id).map((x) => [x.id, `${phases.find((p) => p.id === x.phase_id)?.libelle} · ${x.libelle}`]) },
        { nom: 'type', libelle: tr("Type d'enchaînement"), type: 'select', options: [['fin_debut', tr("Fin-début : commence quand l'autre finit")], ['debut_debut', tr("Début-début : commencent ensemble")], ['fin_fin', tr('Fin-fin : finissent ensemble')]] },
        { nom: 'decalage', libelle: tr('Décalage (jours)'), type: 'number', valeur: 0, aide: tr('Ex. 2 jours de séchage. Négatif : recouvrement.') }],
      envoyer: async (v) => { await ecrire(db.from('enchainements_taches').insert({ chantier_id: c.id, tache_precedente_id: v.precedente, tache_suivante_id: id, type_enchainement: v.type, decalage_jours: v.decalage ?? 0 })); await fait(tr('Enchaînement ajouté')); } }),
      affecter: () => formulaire({ titre: tr('Affecter à la tâche'), valider: tr('Affecter'), champs: [
        { nom: 'equipe', libelle: tr('Équipe entière'), type: 'select', nombre: true, options: [['', tr('Aucune')], ...equipes.map((e) => [e.id, `${e.nom} (${membres.filter((m) => m.equipe_id === e.id).length})`])] },
        { nom: 'creneau', libelle: tr('Créneau'), type: 'select', options: Object.entries(CRENEAUX) },
        { nom: 'debut', libelle: tr('Du'), type: 'date', requis: true, valeur: t.date_debut_prevue }, { nom: 'fin', libelle: tr('Au'), type: 'date', requis: true, valeur: t.date_fin_prevue },
        { nom: 'st', libelle: tr('Sous-traitant'), type: 'select', nombre: true, options: [['', tr('Aucun')], ...st.filter((x) => x.actif).map((x) => [x.id, x.raison_sociale])] },
        { nom: 'effectif', libelle: tr('Effectif du sous-traitant'), type: 'number', min: 1 },
        { nom: 'qui', libelle: tr('Salariés du chantier'), type: 'cases', vide: tr("L'équipe du chantier est vide : composez-la depuis la fiche du chantier."), options: salaries.filter((x) => x.actif && presents.has(x.id)).map((x) => [x.id, nomDe(x), metier(x)]) }],
      envoyer: async (v) => {
        if (v.fin < v.debut) throw { message: tr('La date de fin précède la date de début.') };
        const qui = new Set(v.qui.map(Number));
        if (!qui.size && !v.equipe && !v.st) throw { message: tr('Choisissez une équipe, un salarié ou un sous-traitant.') };
        const deLEquipe = membres.filter((m) => m.equipe_id === v.equipe && s.get(m.salarie_id)?.actif).map((m) => m.salarie_id);
        const manquants = deLEquipe.filter((x) => !presents.has(x));
        if (manquants.length) {
          if (!gere(c)) throw { message: tr`Pas dans l'équipe du chantier : ${manquants.map((x) => nomDe(s.get(x))).join(', ')}. Le conducteur doit les ajouter.` };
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
        await fait(noms.length ? tr`Enregistré, avec un conflit d'affectation : ${noms.join(', ')}` : tr('Affectation enregistrée'));
      } }),
    } };
}
