import { db, ecrire, toutLire } from '../supabase.js';
import { planifie, lireChantiers, lireSalaries, lireTaches, lirePhases } from '../session.js';
import { h, court, pl, point, parId, grouper, nomDe, initiales, enRetard, pastille, STATUTS_TACHE } from '../outils.js';
import { toast, formulaire } from '../ui.js';
import { formulaireTache } from './tache.js';
import { tr } from '../langue.js';

export async function afficher({ filtres, rafraichir }) {
  const [chantiers, salaries, taches, phases, affs] = await Promise.all([lireChantiers(), lireSalaries(), lireTaches(), lirePhases(),
    toutLire(() => db.from('affectations_tache').select('id, tache_id, salarie_id').not('salarie_id', 'is', null).order('id'))]);
  const cs = chantiers.map((c) => ({ ...c, id: c.chantier_id })), C = parId(cs), PH = parId(phases), S = parId(salaries), qui = grouper(affs, (a) => a.tache_id);
  const f = filtres.taches ||= { ch: '', sa: '', q: '' };
  const visibles = () => {
    const q = f.q.trim().toLowerCase();
    return taches.filter((t) => (f.ch ? t.chantier_id === Number(f.ch) : !['receptionne', 'clos'].includes(C.get(t.chantier_id)?.statut)) && (!f.sa || (qui.get(t.id) || []).some((a) => a.salarie_id === Number(f.sa))) && (!q || t.libelle.toLowerCase().includes(q)));
  };
  const carte = (t) => {
    const l = enRetard(t), noms = [...new Set((qui.get(t.id) || []).map((a) => a.salarie_id))].map((x) => S.get(x)).filter(Boolean);
    return h`<article class="tk ${l ? 'late' : ''}" draggable="${planifie(C.get(t.chantier_id)) ? 'true' : 'false'}" data-id="${t.id}"><div class="tkc">${point(t.chantier_id)}${C.get(t.chantier_id)?.nom}<span class="mut" style="font-weight:500">· ${PH.get(t.phase_id)?.libelle}</span></div>
      <a href="#/tache/${t.id}" draggable="false" style="color:inherit;text-decoration:none"><b>${t.libelle}</b></a><div class="tkf"><span class="${l ? 'lt' : 'mut'}">${court(t.date_debut_prevue)} → ${court(t.date_fin_prevue)}${l ? tr(' · en retard') : ''}</span>${noms.length ? h`<span class="av">${noms.slice(0, 5).map((s) => h`<i title="${nomDe(s)}">${initiales(s)}</i>`)}</span>` : h`<span class="mut">À affecter</span>`}</div>${t.motif_blocage ? h`<small class="note">${t.motif_blocage}</small>` : ''}</article>`;
  };
  const colonnes = () => { const v = visibles(); return h`${Object.keys(STATUTS_TACHE).map((s) => {
    const l = v.filter((t) => t.statut === s), max = s === 'terminee' ? 10 : 60;
    if (s === 'terminee') l.sort((a, b) => (b.date_fin_reelle || '').localeCompare(a.date_fin_reelle || ''));
    return h`<div class="col"><h3>${pastille(s)}<span class="mut sm">${l.length}</span></h3><div class="drop" data-st="${s}">${l.slice(0, max).map(carte)}${l.length > max ? h`<p class="more">et ${l.length - max} autres</p>` : ''}</div></div>`;
  })}`; };
  const modifiables = cs.filter((c) => planifie(c) && !['receptionne', 'clos'].includes(c.statut));
  const redessiner = () => { document.getElementById('kb').innerHTML = colonnes(); };

  const changer = async (id, statut) => {
    const t = taches.find((x) => x.id === id);
    if (!t || t.statut === statut) return;
    if (!planifie(C.get(t.chantier_id))) return toast(tr('Lecture seule sur ce chantier'));
    const enregistrer = async (v) => { await ecrire(db.from('taches').update(v).eq('id', id)); await rafraichir(); toast(`« ${t.libelle} » : ${STATUTS_TACHE[statut].toLowerCase()}`); };
    if (statut === 'bloquee') return formulaire({ titre: tr('Tâche bloquée'), champs: [{ nom: 'motif_blocage', libelle: tr('Motif du blocage'), requis: true, large: true }], envoyer: (v) => enregistrer({ ...v, statut }) });
    return enregistrer({ statut, ...(statut === 'en_cours' && t.statut === 'terminee' ? { avancement_pct: 90 } : {}) });
  };
  return {
    html: h`<section class="wrap head"><div><h1>Tâches</h1><p class="mut">Glissez une carte d'une colonne à l'autre pour changer son statut. Ouvrez-la pour la modifier.</p></div>${modifiables.length ? h`<div class="hb"><button class="btn pri" data-act="nouvelle">Nouvelle tâche</button></div>` : ''}</section>
    <section class="wrap filters"><label>Chantier<select data-chg="ch"><option value="">Chantiers ouverts</option>${cs.map((c) => h`<option value="${c.id}" ${String(c.id) === f.ch ? h`selected` : ''}>${c.nom}</option>`)}</select></label>
      <label>Salarié<select data-chg="sa"><option value="">Tous les salariés</option>${salaries.filter((s) => s.role === 'ouvrier').map((s) => h`<option value="${s.id}" ${String(s.id) === f.sa ? h`selected` : ''}>${nomDe(s)}</option>`)}</select></label>
      <label>Recherche<input type="search" id="q" value="${f.q}" placeholder="Ex. coulage" autocomplete="off"></label></section>
    <section class="wrap scroll"><div class="kb" id="kb">${colonnes()}</div></section>`,
    changements: { ch: (el) => { f.ch = el.value; redessiner(); }, sa: (el) => { f.sa = el.value; redessiner(); } },
    actions: { nouvelle: () => {
      const creer = (id) => formulaireTache({ chantierId: id, apres: async () => { await rafraichir(); toast(tr('Tâche créée')); } });
      if (modifiables.length === 1) return creer(modifiables[0].id);
      return formulaire({ titre: tr('Nouvelle tâche'), valider: tr('Continuer'), champs: [{ nom: 'c', libelle: tr('Chantier'), type: 'select', nombre: true, large: true, valeur: f.ch, options: modifiables.map((c) => [c.id, c.nom]) }], envoyer: async (v) => { setTimeout(() => creer(v.c), 0); } });
    } },
    apres: (vue) => {
      vue.querySelector('#q').addEventListener('input', (e) => { f.q = e.target.value; redessiner(); });
      const kb = vue.querySelector('#kb');
      const zone = (e) => e.target.closest?.('.drop');
      kb.addEventListener('dragstart', (e) => { const c = e.target.closest('.tk'); if (c) { e.dataTransfer.setData('text/plain', c.dataset.id); c.classList.add('drag'); } });
      kb.addEventListener('dragend', (e) => e.target.classList?.remove('drag'));
      kb.addEventListener('dragover', (e) => { const z = zone(e); if (z) { e.preventDefault(); z.classList.add('ov'); } });
      kb.addEventListener('dragleave', (e) => { const z = zone(e); if (z && !z.contains(e.relatedTarget)) z.classList.remove('ov'); });
      kb.addEventListener('drop', (e) => { const z = zone(e); if (!z) return; e.preventDefault(); z.classList.remove('ov'); changer(Number(e.dataTransfer.getData('text/plain')), z.dataset.st).catch((err) => toast(err.message)); });
    },
  };
}
