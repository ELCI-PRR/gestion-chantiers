import { db, lire, ecrire } from '../supabase.js';
import { roleEst, lireSalaries } from '../session.js';
import { h, pl, somme, nomDe, metier, grouper, ROLES } from '../outils.js';
import { formulaire, toast } from '../ui.js';
import { tr } from '../langue.js';

export async function afficher({ filtres, rafraichir }) {
  const admin = roleEst('administrateur');
  const [salaries, modeles, phases, taches] = await Promise.all([lireSalaries(), lire(db.from('modeles_chantier').select('*').order('type_ouvrage')), lire(db.from('modeles_phases').select('*').order('ordre').order('id')), lire(db.from('modeles_taches').select('*').order('ordre').order('id'))]);
  const m = modeles.find((x) => x.id === filtres.modele) || modeles[0];
  const siennes = m ? phases.filter((p) => p.modele_id === m.id) : [], T = grouper(taches, (t) => t.modele_phase_id);
  const fait = async (x) => { await rafraichir(); toast(x); };
  const compte = (s) => !s.actif ? h`<span class="mut sm">Archivé</span>` : s.utilisateur_id ? h`<span class="badge ok">Compte relié</span>` : s.email_connexion ? h`<span class="badge wait">Compte à créer ou à confirmer</span>` : h`<span class="mut sm">Fiche sans compte</span>`;
  const ordre = Object.keys(ROLES);
  const comptes = admin ? h`<section class="wrap"><div class="pan adm"><div class="head" style="align-items:center"><h2>Salariés et comptes</h2><button class="btn pri" data-act="salarie">Nouvelle fiche</button></div>
    <p class="mut sm">Pour ouvrir un accès : renseignez l'adresse de connexion dans la fiche, puis invitez cette même adresse dans Supabase (Authentication, Users, Invite user). Le compte se relie tout seul à la fiche.</p>
    <div class="scroll"><table class="stack fixe"><thead><tr><th>Nom</th><th>Rôle</th><th>Adresse de connexion</th><th>Compte</th><th></th></tr></thead><tbody>${[...salaries].sort((a, b) => b.actif - a.actif || ordre.indexOf(a.role) - ordre.indexOf(b.role) || a.nom.localeCompare(b.nom)).map((s) => h`<tr><td><b>${nomDe(s)}</b><br><span class="mut sm">${metier(s)}</span></td><td>${ROLES[s.role]}</td><td class="sm">${s.email_connexion}</td><td>${compte(s)}</td><td><button class="btn pt1" data-act="salarie" data-id="${s.id}">Modifier</button></td></tr>`)}</tbody></table></div>
    <p class="sm mut">Un salarié a un seul rôle, le même sur tous ses chantiers. On archive une fiche au lieu de la supprimer.</p></div></section>` : '';
  const blocModeles = h`<section class="wrap"><div class="pan adm"><div class="head"><div><h2>Modèles d'étapes</h2><p class="mut sm">Un modèle actif par type d'ouvrage. Un modèle modifié ne change pas les chantiers déjà créés.</p></div>
      <div class="filters">${m ? h`<label>Type d'ouvrage<select data-chg="modele">${modeles.map((x) => h`<option value="${x.id}" ${x.id === m.id ? h`selected` : ''}>${x.type_ouvrage}${x.actif ? '' : tr(' (archivé)')}</option>`)}</select></label>` : ''}<button class="btn" data-act="modele">Nouveau modèle</button></div></div>
    ${m ? h`<div class="scroll"><table class="stack fixe"><thead><tr><th>Lot</th><th>Phase</th><th>Tâches types (jours ouvrés)</th><th>Durée</th><th></th></tr></thead><tbody>${siennes.map((p) => h`<tr><td>${p.lot_libelle}</td><td><b>${p.libelle}</b></td><td class="sm">${(T.get(p.id) || []).map((t) => tr`${t.libelle} (${t.duree_jours} j)`).join(', ') || h`<span class="mut">Aucune</span>`}</td><td>${pl(p.duree_semaines, 'semaine')}</td><td><button class="btn pt1" data-act="phase" data-id="${p.id}">Modifier</button></td></tr>`)}</tbody></table></div>
      <div class="mf" style="align-items:center"><p class="sm mut">Durée totale : <b>${pl(somme(siennes, (p) => p.duree_semaines), 'semaine')}</b>. Les phases s'enchaînent en fin-début.</p><span></span><button class="btn" data-act="modele" data-id="${m.id}">Modifier le modèle</button><button class="btn" data-act="phase">Ajouter une phase</button></div>` : h`<p class="vide">Aucun modèle.</p>`}</div></section>`;

  return { html: h`<section class="wrap head"><div><h1>Administration</h1><p class="mut">${admin ? tr("Fiches, comptes, rôles et modèles. L'administrateur n'a accès ni aux pointages ni aux montants.") : tr("La direction gère les modèles d'étapes. Les fiches et les comptes sont gérés par l'administrateur.")}</p></div></section>${comptes}${blocModeles}`,
    changements: { modele: (el) => { filtres.modele = Number(el.value); rafraichir(); } },
    actions: {
      salarie: (el) => {
        const s = salaries.find((x) => x.id === Number(el.dataset.id));
        formulaire({ titre: s ? tr('Modifier la fiche') : tr('Nouvelle fiche'), champs: [
          { nom: 'prenom', libelle: tr('Prénom'), requis: true, valeur: s?.prenom }, { nom: 'nom', libelle: tr('Nom'), requis: true, valeur: s?.nom },
          { nom: 'role', libelle: tr('Rôle'), type: 'select', valeur: s?.role ?? 'ouvrier', options: Object.entries(ROLES) }, { nom: 'qualification', libelle: tr('Qualification'), valeur: s?.qualification, exemple: tr('Ex. Coffreur-bancheur N3P2') },
          { nom: 'type_contrat', libelle: tr('Contrat'), type: 'select', valeur: s?.type_contrat ?? 'salarie', options: [['salarie', tr('Salarié')], ['interimaire', tr('Intérimaire')]] }, { nom: 'agence_interim', libelle: tr("Agence d'intérim"), valeur: s?.agence_interim },
          { nom: 'telephone_pro', libelle: tr('Téléphone professionnel'), valeur: s?.telephone_pro }, { nom: 'email_connexion', libelle: tr('Adresse de connexion'), type: 'email', valeur: s?.email_connexion, desactive: Boolean(s?.utilisateur_id), aide: s?.utilisateur_id ? tr('Compte déjà relié.') : tr('Seulement si la personne a un compte.') },
          ...(s ? [{ nom: 'actif', libelle: tr('Fiche active (décocher pour archiver et couper l\'accès)'), type: 'case', valeur: s.actif }] : [])],
        envoyer: async (v) => {
          if (v.type_contrat !== 'interimaire') v.agence_interim = null;
          if (s?.utilisateur_id) delete v.email_connexion;
          await ecrire(s ? db.from('salaries').update(v).eq('id', s.id) : db.from('salaries').insert(v)); await fait(tr('Fiche enregistrée'));
        } });
      },
      modele: (el) => {
        const x = modeles.find((y) => y.id === Number(el.dataset.id));
        formulaire({ titre: x ? tr('Modifier le modèle') : tr('Nouveau modèle'), champs: [{ nom: 'type_ouvrage', libelle: tr("Type d'ouvrage"), requis: true, valeur: x?.type_ouvrage, large: true, exemple: tr('Ex. Ouvrage d\'art') }, ...(x ? [{ nom: 'actif', libelle: tr('Modèle actif'), type: 'case', valeur: x.actif }] : [])],
          envoyer: async (v) => { const [r] = await ecrire(x ? db.from('modeles_chantier').update({ ...v, libelle: `Modèle ${v.type_ouvrage}` }).eq('id', x.id) : db.from('modeles_chantier').insert({ ...v, libelle: `Modèle ${v.type_ouvrage}` })); filtres.modele = r.id; await fait(tr('Modèle enregistré')); } });
      },
      phase: (el) => {
        const p = siennes.find((y) => y.id === Number(el.dataset.id)), avant = p ? T.get(p.id) || [] : [];
        formulaire({ titre: p ? tr('Modifier la phase type') : tr('Ajouter une phase type'), champs: [
          { nom: 'libelle', libelle: tr('Phase'), requis: true, valeur: p?.libelle }, { nom: 'lot_libelle', libelle: tr('Lot'), requis: true, valeur: p?.lot_libelle ?? siennes.at(-1)?.lot_libelle },
          { nom: 'ordre', libelle: tr('Ordre'), type: 'number', requis: true, valeur: p?.ordre ?? Math.max(0, ...siennes.map((x) => x.ordre)) + 1 }, { nom: 'duree_semaines', libelle: tr('Durée (semaines)'), type: 'number', min: 1, max: 104, requis: true, valeur: p?.duree_semaines ?? 1 },
          { nom: 'taches', libelle: tr('Tâches types, une par ligne'), type: 'texte_long', large: true, valeur: avant.map((t) => `${t.libelle} ; ${t.duree_jours}`).join('\n'), exemple: tr('Ferraillage des semelles ; 5'), aide: tr('Format : intitulé ; durée en jours ouvrés') }],
        envoyer: async (v) => {
          const lignes = (v.taches || '').split('\n').map((x) => x.trim()).filter(Boolean).map((x, i) => {
            const k = x.lastIndexOf(';'), duree = k < 0 ? 1 : Number(x.slice(k + 1).trim()), libelle = (k < 0 ? x : x.slice(0, k)).trim();
            if (!libelle || !Number.isInteger(duree) || duree < 1 || duree > 520) throw { message: tr`Ligne ${i + 1} : écrivez « intitulé ; nombre de jours ».` };
            return { libelle, duree_jours: duree, ordre: i + 1 };
          });
          delete v.taches;
          const [r] = await ecrire(p ? db.from('modeles_phases').update(v).eq('id', p.id) : db.from('modeles_phases').insert({ ...v, modele_id: m.id }));
          // Nouvelles tâches d'abord : si l'envoi échoue, les anciennes restent.
          if (lignes.length) await ecrire(db.from('modeles_taches').insert(lignes.map((t) => ({ ...t, modele_phase_id: r.id }))));
          if (avant.length) await ecrire(db.from('modeles_taches').delete().in('id', avant.map((t) => t.id)));
          await fait(tr('Phase type enregistrée'));
        },
        supprimer: p && { action: async () => { await ecrire(db.from('modeles_phases').delete().eq('id', p.id)); await fait(tr('Phase type supprimée')); } } });
      },
    } };
}
