import { db, lire, ecrire } from '../supabase.js';
import { roleEst, lireSalaries, lireChantiers, lireAffectations } from '../session.js';
import { h, aujourdhui, jourOuvre, semaine, pl, couleur, parId, grouper, nomDe, metier, initiales, couvre } from '../outils.js';
import { formulaire, toast } from '../ui.js';
import { tr } from '../langue.js';

export async function afficher({ rafraichir }) {
  const jours = semaine(jourOuvre(aujourdhui()));
  const [salaries, equipes, membres, st, chantiers, affs] = await Promise.all([lireSalaries(), lire(db.from('equipes').select('*').order('nom')), lire(db.from('membres_equipe').select('*')),
    lire(db.from('sous_traitants').select('*').order('raison_sociale')), lireChantiers(), lireAffectations(jours[0], jours[4])]);
  const S = parId(salaries), C = parId(chantiers.map((c) => ({ ...c, id: c.chantier_id }))), parS = grouper(affs.filter((a) => a.salarie_id), (a) => a.salarie_id), M = grouper(membres, (m) => m.equipe_id);
  const actifs = salaries.filter((s) => s.actif && s.role === 'ouvrier'), entreprises = roleEst('direction', 'administrateur', 'conducteur_travaux');
  const fait = async (m) => { await rafraichir(); toast(m); };
  return {
    html: h`<section class="wrap head"><div><h1>Équipe</h1><p class="mut">${pl(actifs.length, 'compagnon')} dont ${pl(actifs.filter((s) => s.type_contrat === 'interimaire').length, 'intérimaire')} · ${pl(equipes.filter((e) => e.actif).length, 'équipe nommée', 'équipes nommées')} · ${pl(st.filter((x) => x.actif).length, 'sous-traitant')}</p></div></section>
    <section class="wrap head"><div><h2>Équipes nommées</h2><p class="mut sm">Une équipe s'affecte en bloc à une tâche, depuis la fiche de la tâche.</p></div><button class="btn" data-act="equipe">Nouvelle équipe</button></section>
    <section class="wrap team">${equipes.length ? equipes.map((e) => h`<article class="pan sal"><h3>${e.nom}${e.actif ? '' : h` <span class="tag">archivée</span>`}</h3><p class="mut sm">Chef d'équipe : ${nomDe(S.get(e.chef_equipe_id)) || tr('à désigner')}</p><div class="hab">${(M.get(e.id) || []).map((m) => h`<span class="chip">${nomDe(S.get(m.salarie_id))}</span>`)}</div><button class="lnk" style="justify-self:start" data-act="equipe" data-id="${e.id}">Modifier</button></article>`) : h`<div class="pan vide">Aucune équipe.</div>`}</section>
    <section class="wrap head"><h2>Sous-traitants</h2>${entreprises ? h`<button class="btn" data-act="st">Nouveau sous-traitant</button>` : ''}</section>
    <section class="wrap team">${st.length ? st.map((x) => h`<article class="pan sal"><h3>${x.raison_sociale}${x.actif ? '' : h` <span class="tag">archivé</span>`}</h3><p class="mut sm">${[x.specialite, x.siret && tr`SIRET ${x.siret}`, x.contact_nom, x.contact_telephone].filter(Boolean).join(' · ')}</p>${entreprises ? h`<button class="lnk" style="justify-self:start" data-act="st" data-id="${x.id}">Modifier</button>` : ''}</article>`) : h`<div class="pan vide">Aucun sous-traitant.</div>`}</section>
    <section class="wrap"><h2>Compagnons</h2></section>
    <section class="wrap team">${actifs.map((s) => { const l = parS.get(s.id) || [], occ = jours.filter((j) => l.some((a) => couvre(a, j))).length; return h`<article class="pan sal"><div class="sh"><span class="avb">${initiales(s)}</span><div><h3>${nomDe(s)}</h3><p class="mut sm">${metier(s)}${s.agence_interim ? ` (${s.agence_interim})` : ''}</p></div></div>
      <div><p class="sm" style="margin-bottom:6px">Planifié <b>${pl(occ, 'jour')} sur 5</b> cette semaine</p><div class="bar"><i style="width:${occ * 20}%;background:var(--ink)"></i></div></div><div class="hab">${[...new Set(l.map((a) => a.chantier_id))].map((c) => h`<span class="chip" style="--c:${couleur(c)}">${C.get(c)?.nom}</span>`)}</div></article>`; })}</section>`,
    actions: {
      equipe: (el) => {
        const e = equipes.find((x) => x.id === Number(el.dataset.id)), avant = e ? (M.get(e.id) || []).map((m) => m.salarie_id) : [];
        formulaire({ titre: e ? tr("Modifier l'équipe") : tr('Nouvelle équipe'), champs: [
          { nom: 'nom', libelle: tr("Nom de l'équipe"), requis: true, valeur: e?.nom, exemple: tr('Ex. Équipe coffrage') }, { nom: 'chef', libelle: tr("Chef d'équipe"), type: 'select', nombre: true, valeur: e?.chef_equipe_id, options: [['', tr('À désigner')], ...actifs.map((s) => [s.id, nomDe(s)])] },
          ...(e ? [{ nom: 'actif', libelle: tr('Équipe active'), type: 'case', valeur: e.actif }] : []),
          { nom: 'membres', libelle: tr('Membres'), type: 'cases', valeur: avant, options: actifs.map((s) => [s.id, nomDe(s), metier(s)]) }],
        envoyer: async (v) => {
          const ligne = { nom: v.nom, chef_equipe_id: v.chef, actif: v.actif ?? true }, apres = v.membres.map(Number);
          const [r] = await ecrire(e ? db.from('equipes').update(ligne).eq('id', e.id) : db.from('equipes').insert(ligne));
          const plus = apres.filter((x) => !avant.includes(x)), moins = avant.filter((x) => !apres.includes(x));
          if (plus.length) await ecrire(db.from('membres_equipe').insert(plus.map((x) => ({ equipe_id: r.id, salarie_id: x }))));
          if (moins.length) await ecrire(db.from('membres_equipe').delete().eq('equipe_id', r.id).in('salarie_id', moins));
          await fait(tr('Équipe enregistrée'));
        } });
      },
      st: (el) => {
        const x = st.find((y) => y.id === Number(el.dataset.id));
        formulaire({ titre: x ? tr('Modifier le sous-traitant') : tr('Nouveau sous-traitant'), champs: [
          { nom: 'raison_sociale', libelle: tr('Raison sociale'), requis: true, valeur: x?.raison_sociale }, { nom: 'specialite', libelle: tr('Spécialité'), valeur: x?.specialite }, { nom: 'siret', libelle: tr('SIRET (14 chiffres)'), valeur: x?.siret },
          { nom: 'contact_nom', libelle: tr('Contact'), valeur: x?.contact_nom }, { nom: 'contact_telephone', libelle: tr('Téléphone professionnel'), valeur: x?.contact_telephone }, ...(x ? [{ nom: 'actif', libelle: tr('Actif'), type: 'case', valeur: x.actif }] : [])],
        envoyer: async (v) => { v.siret = v.siret?.replace(/\s/g, '') || null; if (v.siret && !/^\d{14}$/.test(v.siret)) throw { message: tr('Le SIRET compte 14 chiffres.') }; await ecrire(x ? db.from('sous_traitants').update(v).eq('id', x.id) : db.from('sous_traitants').insert(v)); await fait(tr('Sous-traitant enregistré')); } });
      },
    },
  };
}
