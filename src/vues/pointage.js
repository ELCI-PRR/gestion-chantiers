import { db, lire, ecrire, toutLire } from '../supabase.js';
import { roleEst, pointe, lireChantiers, lireSalaries, lireEquipesChantier, lireAffectations, chefsParChantier } from '../session.js';
import { h, aujourdhui, lundi, plus, semaine, court, jourCourt, nb, pl, point, parId, grouper, somme, nomDe, metier, couvre, ferme, telechargerCsv } from '../outils.js';
import { formulaire, toast, confirmer } from '../ui.js';
import { tr } from '../langue.js';

async function totaux() {
  const debut = lundi(aujourdhui()), sem = [-21, -14, -7, 0].map((n) => plus(debut, n));
  const [chantiers, t] = await Promise.all([lireChantiers(), lire(db.rpc('totaux_pointage_chantier'))]);
  const T = new Map(t.map((x) => [`${x.chantier_id}|${x.semaine}`, x]));
  return { html: h`<section class="wrap head"><div><h1>Heures pointées</h1><p class="mut">Totaux par chantier et par semaine. Le détail par salarié n'est visible que du conducteur et du chef du chantier (RGPD).</p></div></section>
    <section class="wrap"><div class="pan scroll"><table class="stack fixe"><thead><tr><th>Chantier</th>${sem.map((s) => h`<th>Semaine du ${court(s)}</th>`)}</tr></thead><tbody>${chantiers.map((c) => h`<tr><td>${point(c.chantier_id)} <b>${c.nom}</b></td>${sem.map((s) => { const x = T.get(`${c.chantier_id}|${s}`); return h`<td>${x ? h`<b>${nb(x.heures_saisies)} h</b> <span class="badge ${Number(x.heures_validees) === Number(x.heures_saisies) ? 'ok' : 'wait'}">${Number(x.heures_validees) === Number(x.heures_saisies) ? tr('validé') : tr`${nb(x.heures_validees)} h validées`}</span>` : h`<span class="mut">Aucune</span>`}</td>`; })}</tr>`)}</tbody></table></div></section>` };
}

export async function afficher({ filtres, rafraichir }) {
  if (roleEst('direction')) return totaux();
  const f = filtres.pointage ||= { lundi: lundi(aujourdhui()), ch: null, ajoutes: {} };
  const [tous, salaries, equipes] = await Promise.all([lireChantiers(), lireSalaries(), lireEquipesChantier()]);
  const chantiers = tous.map((c) => ({ ...c, id: c.chantier_id })).filter((c) => pointe(c) && c.statut !== 'en_preparation');
  if (!chantiers.length) return { html: h`<section class="wrap head"><h1>Pointage</h1></section><section class="wrap"><div class="pan vide">Aucun de vos chantiers n'est lancé.</div></section>` };
  const c = chantiers.find((x) => x.id === f.ch) || chantiers.find((x) => x.statut === 'en_cours') || chantiers[0];
  f.ch = c.id;
  const jours = semaine(f.lundi, 6), S = parId(salaries), chef = chefsParChantier(equipes, salaries).get(c.id);
  const [lignes, affs, alertes] = await Promise.all([
    toutLire(() => db.from('pointages').select('*').eq('chantier_id', c.id).gte('jour', jours[0]).lte('jour', plus(jours[0], 6)).order('id')),
    lireAffectations(jours[0], jours[5]), lire(db.rpc('alertes_duree_travail', { p_chantier_id: c.id, p_jour: jours[0] }))]);
  const cases = grouper(lignes, (p) => `${p.salarie_id}|${p.jour}`), prevues = affs.filter((a) => a.chantier_id === c.id && a.salarie_id);
  const cleAjout = `${c.id}|${jours[0]}`;
  const ids = new Set([...prevues.map((a) => a.salarie_id), ...lignes.map((p) => p.salarie_id), ...(f.ajoutes[cleAjout] || [])]);
  const rangs = [...ids].map((x) => S.get(x)).filter(Boolean).sort((a, b) => a.nom.localeCompare(b.nom));
  const autres = equipes.filter((a) => a.chantier_id === c.id && !ids.has(a.salarie_id)).map((a) => S.get(a.salarie_id)).filter((s) => s?.actif);
  const aValider = lignes.filter((p) => p.statut === 'saisi').length, clos = ferme(c);
  const alerteJour = new Map(alertes.filter((a) => a.periode === 'jour').map((a) => [`${a.salarie_id}|${a.jour}`, a.heures])), alerteSem = new Map(alertes.filter((a) => a.periode === 'semaine').map((a) => [a.salarie_id, a.heures]));
  const tot = (l) => somme(l, (p) => p.heures);
  const fait = async (m) => { await rafraichir(); toast(m); };

  const cellule = (s, j) => {
    const k = `${s.id}|${j}`, l = cases.get(k) || [], al = alerteJour.get(k);
    const libre = !l.length || (l.length === 1 && l[0].statut === 'saisi' && !l[0].regularise_id);
    const contenu = libre && !(clos && !l.length)
      ? h`<input type="number" min="0" max="24" step="0.25" inputmode="decimal" data-k="${k}" value="${l.length ? Number(l[0].heures) : ''}" aria-label="${nomDe(s)}, ${court(j)}">`
      : l.length ? h`<button class="val" data-act="detail" data-k="${k}" title="Voir ou régulariser">${nb(tot(l))} h</button>` : '';
    return h`<td class="${al ? 'over' : ''}">${contenu}${al ? h`<br><span class="sm">${nb(al)} h ce jour</span>` : ''}</td>`;
  };
  const html = h`<section class="wrap head"><div><h1>Pointage</h1><p class="mut">Le conducteur ou le chef saisit les heures, le chef de chantier valide. Un pointage validé est verrouillé.</p></div>
    <div class="wnav"><button class="btn" data-act="sem" data-n="-7" aria-label="Semaine précédente">←</button><button class="btn" data-act="sem" data-n="0">Cette semaine</button><button class="btn" data-act="sem" data-n="7" aria-label="Semaine suivante">→</button></div></section>
  <section class="wrap filters"><label>Chantier<select data-chg="ch">${chantiers.map((x) => h`<option value="${x.id}" ${x.id === c.id ? h`selected` : ''}>${x.nom}</option>`)}</select></label>
    <div style="align-self:center">${!lignes.length ? h`<span class="mut sm">Aucune heure saisie</span>` : aValider ? h`<span class="badge wait">${pl(aValider, 'ligne à valider', 'lignes à valider')} par ${nomDe(chef) || tr('le chef de chantier')}</span>` : h`<span class="badge ok">Semaine validée</span>`}</div></section>
  <section class="wrap"><div class="pan"><div class="scroll"><table class="pt" style="min-width:760px"><thead><tr><th>Semaine du ${court(jours[0])}</th>${jours.map((j) => h`<th>${jourCourt(j)}</th>`)}<th>Total</th></tr></thead>
    <tbody>${rangs.length ? rangs.map((s) => h`<tr><td><b>${nomDe(s)}</b><br><span class="mut sm">${metier(s)}</span></td>${jours.map((j) => cellule(s, j))}<td class="${alerteSem.has(s.id) ? 'over' : ''}"><b>${nb(tot(lignes.filter((p) => p.salarie_id === s.id)))} h</b>${alerteSem.has(s.id) ? h`<br><span class="sm">${nb(alerteSem.get(s.id))} h en tout</span>` : ''}</td></tr>`) : h`<tr><td colspan="8" class="mut">Personne de planifié sur ce chantier cette semaine.</td></tr>`}</tbody>
    <tfoot><tr><td>Total enregistré</td>${jours.map((j) => h`<td>${nb(tot(lignes.filter((p) => p.jour === j)))} h</td>`)}<td>${nb(tot(lignes))} h</td></tr></tfoot></table></div>
    <div class="mf" style="margin-top:14px;align-items:center">${autres.length && !clos ? h`<button class="btn" data-act="ajouter">Ajouter un salarié</button>` : ''}${prevues.length && !clos ? h`<button class="btn" data-act="reprendre">Reprendre le planning</button>` : ''}${lignes.length ? h`<button class="btn" data-act="exporter">Exporter (CSV)</button>` : ''}<span></span>
      ${rangs.length ? h`<button class="btn ${roleEst('chef_chantier') ? '' : 'pri'}" data-act="enregistrer">Enregistrer</button>` : ''}${roleEst('chef_chantier') && rangs.length ? h`<button class="btn pri" data-act="valider">Valider la semaine</button>` : ''}</div>
    <p class="sample" style="margin-top:12px">Données personnelles : visibles du conducteur et du chef de ce chantier, et du salarié concerné. Alerte au-delà de 10 h par jour ou 48 h par semaine, tous chantiers confondus.</p></div></section>`;

  const enregistrer = async () => {
    const plusL = [], majs = [], moins = [];
    for (const i of document.querySelectorAll('.pt input[data-k]')) {
      const p = (cases.get(i.dataset.k) || [])[0], v = i.value.trim() === '' ? 0 : Number(i.value);
      if (!i.checkValidity() || Number.isNaN(v)) throw { message: tr`${i.getAttribute('aria-label')} : saisissez un nombre d'heures entre 0 et 24, au quart d'heure.` };
      const [salarie, jour] = i.dataset.k.split('|');
      if (!p && v) plusL.push({ chantier_id: c.id, salarie_id: Number(salarie), jour, heures: v });
      else if (p && !v) moins.push(p.id);
      else if (p && v !== Number(p.heures)) majs.push([p.id, v]);
    }
    if (plusL.length) await ecrire(db.from('pointages').insert(plusL));
    if (moins.length) await ecrire(db.from('pointages').delete().in('id', moins));
    for (const [id, heures] of majs) await ecrire(db.from('pointages').update({ heures }).eq('id', id));
    return plusL.length + moins.length + majs.length;
  };
  return { html,
    changements: { ch: (el) => { f.ch = Number(el.value); rafraichir(); } },
    actions: {
      sem: (el) => { const n = Number(el.dataset.n); f.lundi = n ? plus(f.lundi, n) : lundi(aujourdhui()); rafraichir(); },
      enregistrer: async () => { const n = await enregistrer(); await fait(n ? tr('Heures enregistrées') : tr('Aucun changement')); },
      valider: () => confirmer(tr('Valider la semaine'), tr('Les heures affichées sont enregistrées, puis verrouillées. Une erreur se corrige ensuite par une régularisation.'), tr('Valider'), async () => {
        await enregistrer();
        const n = await lire(db.rpc('valider_pointages_semaine', { p_chantier_id: c.id, p_jour: jours[0] }));
        await fait(n ? `${pl(n, 'ligne validée', 'lignes validées')}` : tr('Rien à valider'));
      }),
      reprendre: () => {
        let n = 0;
        document.querySelectorAll('.pt input[data-k]').forEach((i) => {
          const [sid, j] = i.dataset.k.split('|');
          const l = prevues.filter((a) => a.salarie_id === Number(sid) && couvre(a, j));
          if (i.value === '' && l.length && j <= aujourdhui()) { i.value = l.some((a) => a.creneau === 'journee') || new Set(l.map((a) => a.creneau)).size === 2 ? 7 : 3.5; n++; }
        });
        toast(n ? tr`${pl(n, 'case remplie', 'cases remplies')} d'après le planning. Vérifiez, puis enregistrez.` : tr("Rien à reprendre jusqu'à aujourd'hui."));
      },
      ajouter: () => formulaire({ titre: tr('Ajouter un salarié à la semaine'), valider: tr('Ajouter'), champs: [{ nom: 's', libelle: tr('Salarié du chantier'), type: 'select', nombre: true, large: true, options: autres.map((s) => [s.id, `${nomDe(s)} · ${metier(s)}`]) }], envoyer: async (v) => { (f.ajoutes[cleAjout] ||= []).push(v.s); await rafraichir(); } }),
      detail: (el) => {
        const l = cases.get(el.dataset.k), v = l.find((p) => p.statut === 'valide' && !p.regularise_id), s = S.get(l[0].salarie_id);
        const info = l.map((p) => tr`${p.regularise_id ? tr('Régularisation ') : ''}${nb(p.heures)} h, ${p.statut === 'valide' ? tr`validé par ${nomDe(S.get(p.valide_par))}` : tr('à valider')}`).join(' ; ');
        if (!v) return toast(info);
        return formulaire({ titre: tr('Régulariser un pointage validé'), info: `${nomDe(s)}, ${court(l[0].jour)} : ${info}.`, champs: [{ nom: 'ecart', libelle: tr('Écart en heures'), type: 'number', pas: 0.25, min: -24, max: 24, requis: true, aide: tr('Ex. -1 pour retirer une heure, 0,5 pour en ajouter une demie.') }],
          envoyer: async (x) => { if (tot(l) + x.ecart < 0) throw { message: tr('Le total du jour deviendrait négatif.') }; await ecrire(db.from('pointages').insert({ chantier_id: c.id, salarie_id: s.id, jour: v.jour, heures: x.ecart, regularise_id: v.id })); await fait(tr('Régularisation enregistrée, à valider')); } });
      },
      exporter: () => telechargerCsv(`pointage-${c.code}-${jours[0]}.csv`, [tr('Chantier'), tr('Nom'), tr('Prénom'), tr('Contrat'), tr('Jour'), tr('Heures'), tr('Statut'), tr('Régularisation')],
        lignes.map((p) => { const s = S.get(p.salarie_id); return [c.code, s?.nom, s?.prenom, s?.type_contrat === 'interimaire' ? tr('Intérimaire') : tr('Salarié'), p.jour, Number(p.heures), p.statut === 'valide' ? tr('Validé') : tr('Saisi'), p.regularise_id ? tr('Oui') : '']; })),
    } };
}
