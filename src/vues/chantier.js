import { db, lire, ecrire, messageErreur } from '../supabase.js';
import { gere, planifie, estReferent, roleEst, lireSalaries, lireTaches, lirePhases } from '../session.js';
import { h, court, plus, pl, point, couleur, parId, grouper, nomDe, metier, enRetard, initiales, pastille, ferme, STATUTS_CHANTIER } from '../outils.js';
import { formulaire, toast, confirmer } from '../ui.js';
import { gantt, activerGantt } from '../gantt.js';
import { formulaireTache } from './tache.js';
import { tr, libelles } from '../langue.js';

const SUITES = { en_preparation: ['suspendu'], en_cours: ['suspendu', 'receptionne'], suspendu: ['en_cours', 'receptionne'], receptionne: ['clos', 'en_cours'], clos: ['receptionne'] };
const VERBES = libelles({ en_cours: 'Reprendre les travaux', suspendu: 'Suspendre', receptionne: 'Prononcer la réception', clos: 'Clore le chantier' });

export async function afficher({ params, rafraichir }) {
  const id = Number(params[0]);
  const [c, synthese, lots, phases, taches, liens, mauvais, equipe, salaries, affs, ref, st] = await Promise.all([
    lire(db.from('chantiers').select('*').eq('id', id).maybeSingle()),
    lire(db.from('v_synthese_chantiers').select('*').eq('chantier_id', id).maybeSingle()),
    lire(db.from('lots').select('*').eq('chantier_id', id).order('ordre')),
    lirePhases(id), lireTaches(id),
    lire(db.from('enchainements_taches').select('*').eq('chantier_id', id)),
    lire(db.from('enchainements_non_respectes').select('*').eq('chantier_id', id)),
    lire(db.from('affectations_chantier').select('*').eq('chantier_id', id)),
    lireSalaries(),
    lire(db.from('affectations_tache').select('*').eq('chantier_id', id)),
    lire(db.from('planning_reference').select('*').eq('chantier_id', id)),
    lire(db.from('sous_traitants').select('id, raison_sociale'))]);
  if (!c) return { html: h`<section class="wrap"><div class="pan vide">Ce chantier n'existe pas ou n'est pas visible avec votre compte.<br><a class="lnk" href="#/chantiers">Voir les chantiers</a></div></section>` };

  const s = parId(salaries), sst = parId(st), affT = grouper(affs, (a) => a.tache_id), parPhase = grouper(taches, (t) => t.phase_id);
  const membres = equipe.map((a) => s.get(a.salarie_id)).filter(Boolean).sort((a, b) => a.nom.localeCompare(b.nom));
  const chefs = membres.filter((m) => m.role === 'chef_chantier');
  const G = gere(c), P = planifie(c), reference = new Map(ref.map((r) => [r.tache_id, r]));
  const glissement = taches.filter((t) => reference.has(t.id) && t.date_fin_prevue > reference.get(t.id).date_fin).length;

  const quiFait = (t) => {
    const l = affT.get(t.id) || [];
    const noms = [...new Set(l.filter((a) => a.salarie_id).map((a) => a.salarie_id))].map((x) => s.get(x)).filter(Boolean);
    const ent = [...new Set(l.filter((a) => a.sous_traitant_id).map((a) => sst.get(a.sous_traitant_id)?.raison_sociale))];
    if (!l.length) return h`<span class="mut sm">À affecter</span>`;
    return h`${noms.length ? h`<span class="av">${noms.slice(0, 6).map((m) => h`<i title="${nomDe(m)}">${initiales(m)}</i>`)}</span>${noms.length > 6 ? h` <span class="sm">+${noms.length - 6}</span>` : ''}` : ''} ${ent.map((e) => h`<span class="chip">${e}</span>`)}`;
  };
  const blocPhase = (p) => {
    const l = parPhase.get(p.id) || [];
    return h`<section class="wrap"><div class="pan ptab"><h3>${p.libelle} ${pastille(p.statut)} <span class="mut sm" style="font-weight:500">${court(p.date_debut_prevue)} → ${court(p.date_fin_prevue)} · ${p.avancement_pct} %</span>
      <span class="ordre np" style="margin-left:auto">${G ? h`<button class="btn pt1" data-act="phase" data-id="${p.id}">Modifier</button>` : ''}${P && !ferme(c) ? h`<button class="btn pt1" data-act="tache" data-phase="${p.id}">Ajouter une tâche</button>` : ''}</span></h3>
      ${l.length ? h`<table class="stack"><thead><tr><th>Tâche</th><th>Équipe</th><th>Dates</th><th>Avancement</th><th>Statut</th></tr></thead><tbody>${l.map((t) => h`<tr data-act="ouvrir" data-id="${t.id}"><td><a href="#/tache/${t.id}" style="color:inherit;text-decoration:none"><b>${t.libelle}</b></a>${t.motif_blocage ? h`<br><span class="lt sm">${t.motif_blocage}</span>` : ''}</td><td>${quiFait(t)}</td><td class="${enRetard(t) ? 'lt' : ''}">${court(t.date_debut_prevue)} → ${court(t.date_fin_prevue)}</td><td>${t.avancement_pct} %</td><td>${pastille(t.statut)}</td></tr>`)}</tbody></table>` : h`<p class="mut">Aucune tâche.</p>`}</div></section>`;
  };
  const groupes = [...lots.map((l) => ({ l, ph: phases.filter((p) => p.lot_id === l.id) })), { l: null, ph: phases.filter((p) => !p.lot_id) }].filter((g) => g.l || g.ph.length);

  const html = h`<section class="wrap head"><div><a class="lnk" href="#/chantiers">← Tous les chantiers</a><h1>${c.nom}</h1>
      <p class="mut">${[c.code, c.maitre_ouvrage, [c.adresse, c.code_postal, c.ville].filter(Boolean).join(' '), c.type_ouvrage].filter(Boolean).join(' · ')}</p></div>
    <div class="hb">${estReferent(c) && c.statut === 'en_preparation' ? h`<button class="btn pri" data-act="lancer">Lancer le chantier</button>` : ''}
      ${G ? h`<button class="btn" data-act="modifier">Modifier</button>` : ''}
      ${estReferent(c) ? SUITES[c.statut].map((x) => h`<button class="btn" data-act="statut" data-s="${x}">${VERBES[x]}</button>`) : ''}</div></section>
  ${P ? '' : h`<section class="wrap"><p class="ro">Lecture seule : ce chantier est piloté par ${nomDe(s.get(c.conducteur_id)) || tr('un autre conducteur')}.</p></section>`}
  <section class="wrap deux"><div class="pan"><div class="pr"><b>${synthese.avancement_pct} %</b><div class="bar" style="height:12px"><i style="width:${synthese.avancement_pct}%;background:${couleur(id)}"></i></div></div>
      <dl class="def" style="margin:16px 0 0"><dt>Statut</dt><dd><b>${STATUTS_CHANTIER[c.statut]}</b></dd><dt>Dates prévues</dt><dd>${court(c.date_debut_prevue)} → ${court(c.date_fin_prevue)}</dd>
      <dt>Conducteur</dt><dd>${nomDe(s.get(c.conducteur_id)) || tr('À désigner')}</dd><dt>Tâches</dt><dd>${taches.filter((t) => t.statut === 'terminee').length} terminées sur ${taches.length}${synthese.nb_retards ? h`, <span class="lt">${synthese.nb_retards} en retard</span>` : ''}</dd></dl></div>
    <div class="pan"><div class="head" style="align-items:center"><h3>Équipe du chantier</h3>${G ? h`<button class="btn pt1 np" data-act="equipe">Composer l'équipe</button>` : ''}</div>
      <p style="margin:10px 0">Chef de chantier : <b>${chefs.map(nomDe).join(', ') || tr('à désigner')}</b></p>
      <div class="hab">${membres.filter((m) => m.role !== 'chef_chantier').map((m) => h`<span class="chip" title="${metier(m)}">${nomDe(m)}${m.type_contrat === 'interimaire' ? tr(' · intérim') : ''}</span>`)}${membres.length ? '' : h`<span class="mut sm">Personne pour le moment.</span>`}</div></div></section>
  <section class="wrap"><div class="pan"><div class="head" style="align-items:center"><div><h2>Planning du chantier</h2>${mauvais.length ? h`<p class="lt">${pl(mauvais.length, 'enchaînement non respecté', 'enchaînements non respectés')}</p>` : ''}${ref.length ? h`<p class="mut sm">Planning de référence figé le ${court(ref[0].fige_le.slice(0, 10))}${glissement ? ` : ${pl(glissement, 'tâche a glissé', 'tâches ont glissé')}` : tr(' : aucun glissement')}</p>` : ''}</div>
      <div class="hb">${P && mauvais.length ? h`<button class="btn" data-act="recalculer">Recalculer les dates</button>` : ''}${G ? h`<button class="btn" data-act="figer">Figer le planning</button>` : ''}</div></div>
    <div class="scroll" style="margin-top:10px">${gantt({ chantier: c, lots, phases, taches, liens, reference, mauvais: new Set(mauvais.map((m) => m.enchainement_id)) })}</div>
    <div class="legend"><span>Partie foncée : avancement</span><span class="lt">Contour rouge : en retard</span><span>Flèche pointillée rouge : enchaînement non respecté</span>${ref.length ? h`<span>Trait gris : planning de référence</span>` : ''}${P ? h`<span>Glissez une barre pour décaler la tâche</span>` : ''}</div></div></section>
  ${groupes.map((g) => h`<section class="wrap"><h2 class="lot">${g.l ? tr`Lot ${g.l.code} · ${g.l.libelle}` : tr('Sans lot')} <small>${pl(g.ph.length, 'phase')}</small> ${G && g.l ? h`<button class="lnk np" data-act="lot" data-id="${g.l.id}">Modifier</button>` : ''}</h2></section>${g.ph.map(blocPhase)}`)}
  ${G && !ferme(c) ? h`<section class="wrap hb"><button class="btn" data-act="lot">Ajouter un lot</button><button class="btn" data-act="phase">Ajouter une phase</button></section>` : ''}`;

  const fait = async (m) => { await rafraichir(); if (m) toast(m); };
  const actions = {
    ouvrir: (el) => { location.hash = `#/tache/${el.dataset.id}`; },
    tache: (el) => formulaireTache({ chantierId: id, phaseId: Number(el.dataset.phase), phases, apres: () => fait(tr('Tâche créée')) }),
    lancer: () => confirmer(tr('Lancer le chantier'), tr`Le chantier passe en cours et devient visible pour son équipe.${chefs.length ? '' : tr(" Aucun chef de chantier n'est encore affecté.")}`, tr('Lancer'), async () => { await lire(db.rpc('lancer_chantier', { p_chantier_id: id })); await fait(tr('Chantier lancé')); }),
    statut: (el) => confirmer(VERBES[el.dataset.s], tr`Nouveau statut : ${STATUTS_CHANTIER[el.dataset.s].toLowerCase()}.${el.dataset.s === 'receptionne' ? tr(' Le chantier n\'acceptera plus de nouvelle tâche ni de pointage.') : ''}`, tr('Confirmer'), async () => { await ecrire(db.from('chantiers').update({ statut: el.dataset.s }).eq('id', id)); await fait(tr('Statut modifié')); }),
    modifier: () => formulaire({ titre: tr('Modifier le chantier'), champs: [
      { nom: 'nom', libelle: tr('Nom du chantier'), requis: true, valeur: c.nom }, { nom: 'code', libelle: tr('Code'), requis: true, valeur: c.code },
      { nom: 'maitre_ouvrage', libelle: tr("Maître d'ouvrage"), valeur: c.maitre_ouvrage }, { nom: 'adresse', libelle: tr('Adresse'), valeur: c.adresse },
      { nom: 'code_postal', libelle: tr('Code postal'), valeur: c.code_postal }, { nom: 'ville', libelle: tr('Commune'), valeur: c.ville },
      { nom: 'date_debut_prevue', libelle: tr('Début prévu'), type: 'date', valeur: c.date_debut_prevue }, { nom: 'date_fin_prevue', libelle: tr('Fin prévue'), type: 'date', valeur: c.date_fin_prevue },
      ...(roleEst('direction', 'administrateur') ? [{ nom: 'conducteur_id', libelle: tr('Conducteur de travaux'), type: 'select', nombre: true, valeur: c.conducteur_id, options: [['', tr('À désigner')], ...salaries.filter((x) => x.role === 'conducteur_travaux' && x.actif).map((x) => [x.id, nomDe(x)])] }] : [])],
    envoyer: async (v) => { await ecrire(db.from('chantiers').update(v).eq('id', id)); await fait(tr('Chantier modifié')); } }),
    equipe: () => {
      const actuels = new Set(equipe.map((a) => a.salarie_id));
      const options = salaries.filter((x) => (x.actif && ['chef_chantier', 'ouvrier'].includes(x.role)) || actuels.has(x.id)).sort((a, b) => (a.role === 'ouvrier') - (b.role === 'ouvrier') || a.nom.localeCompare(b.nom));
      const champs = [{ nom: 'membres', libelle: tr('Chefs de chantier, ouvriers et intérimaires'), type: 'cases', valeur: [...actuels], options: options.map((x) => [x.id, nomDe(x), metier(x)]) }];
      formulaire({ titre: tr("Équipe du chantier"), champs, envoyer: async (v) => {
        const voulus = new Set(v.membres.map(Number));
        const retires = [...actuels].filter((x) => !voulus.has(x)), ajoutes = [...voulus].filter((x) => !actuels.has(x));
        const planifies = retires.filter((x) => affs.some((a) => a.salarie_id === x));
        if (planifies.length) throw { message: tr`Encore au planning du chantier : ${planifies.map((x) => nomDe(s.get(x))).join(', ')}. Retirez d'abord ses affectations.` };
        if (ajoutes.length) await ecrire(db.from('affectations_chantier').insert(ajoutes.map((x) => ({ chantier_id: id, salarie_id: x }))));
        if (retires.length) await ecrire(db.from('affectations_chantier').delete().eq('chantier_id', id).in('salarie_id', retires));
        await fait(tr('Équipe enregistrée'));
      } });
    },
    lot: (el) => {
      const l = lots.find((x) => x.id === Number(el.dataset.id));
      const suivant = Math.max(0, ...lots.map((x) => x.ordre)) + 1;
      formulaire({ titre: l ? tr('Modifier le lot') : tr('Ajouter un lot'), champs: [{ nom: 'code', libelle: tr('Code'), requis: true, valeur: l?.code ?? String(suivant).padStart(2, '0') }, { nom: 'libelle', libelle: tr('Libellé'), requis: true, valeur: l?.libelle }],
        envoyer: async (v) => { await ecrire(l ? db.from('lots').update(v).eq('id', l.id) : db.from('lots').insert({ ...v, chantier_id: id, ordre: suivant })); await fait(tr('Lot enregistré')); },
        supprimer: l && { action: async () => { await ecrire(db.from('lots').delete().eq('id', l.id)); await fait(tr('Lot supprimé')); } } });
    },
    phase: (el) => {
      const p = phases.find((x) => x.id === Number(el.dataset.id));
      formulaire({ titre: p ? tr('Modifier la phase') : tr('Ajouter une phase'), info: tr("Les dates et l'avancement suivent les tâches de la phase."), champs: [
        { nom: 'libelle', libelle: tr('Libellé'), requis: true, valeur: p?.libelle }, { nom: 'lot_id', libelle: tr('Lot'), type: 'select', nombre: true, valeur: p?.lot_id, options: [['', tr('Sans lot')], ...lots.map((l) => [l.id, `${l.code} · ${l.libelle}`])] },
        { nom: 'ordre', libelle: tr('Ordre'), type: 'number', requis: true, valeur: p?.ordre ?? Math.max(0, ...phases.map((x) => x.ordre)) + 1 }],
      envoyer: async (v) => { await ecrire(p ? db.from('phases').update(v).eq('id', p.id) : db.from('phases').insert({ ...v, chantier_id: id })); await fait(tr('Phase enregistrée')); },
      supprimer: p && { libelle: tr('Supprimer la phase et ses tâches'), action: async () => { await ecrire(db.from('phases').delete().eq('id', p.id)); await fait(tr('Phase supprimée')); } } });
    },
    recalculer: () => confirmer(tr('Recalculer les dates'), tr('Les tâches « à faire » dont la précédente finit trop tard sont repoussées, avec leurs affectations. Leur durée ne change pas et aucune tâche n\'est avancée.'), tr('Recalculer'), async () => { const n = await lire(db.rpc('recalculer_dates', { p_chantier_id: id })); await fait(pl(n, 'tâche déplacée', 'tâches déplacées')); }),
    figer: () => confirmer(tr('Figer le planning de référence'), ref.length ? tr('Le planning de référence actuel sera remplacé par les dates prévues aujourd\'hui.') : tr('Les dates prévues aujourd\'hui serviront de référence pour mesurer les glissements.'), tr('Figer'), async () => { await lire(db.rpc('figer_planning', { p_chantier_id: id })); await fait(tr('Planning de référence figé')); }),
  };
  return { html, actions, apres: (vue) => activerGantt(vue, {
    ouvrir: (t) => { location.hash = `#/tache/${t}`; },
    decaler: P ? async (tid, jours) => {
      const t = taches.find((x) => x.id === tid);
      try {
        await lire(db.rpc('deplacer_tache', { p_tache_id: tid, p_debut: plus(t.date_debut_prevue, jours) }));
      } catch (e) { toast(messageErreur(e)); throw e; }
      await fait(tr`« ${t.libelle} » déplacée avec ses affectations`);
    } : null }) };
}
