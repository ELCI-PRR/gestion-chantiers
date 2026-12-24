import { db, lire } from '../supabase.js';
import { roleEst, lireChantiers, lireSalaries, lireAffectations, lirePhases } from '../session.js';
import { h, aujourdhui, jourOuvre, court, long, pl, pastille, point, couvre, parId, grouper } from '../outils.js';
import { carte } from './chantiers.js';
import { tr } from '../langue.js';

export async function afficher() {
  const auj = aujourdhui(), jour = jourOuvre(auj);
  const [chantiers, retards, bloquees, conflits, salaries, aff, phases] = await Promise.all([
    lireChantiers(),
    lire(db.from('taches_en_retard').select('*').order('jours_retard', { ascending: false }).limit(200)),
    lire(db.from('taches').select('*').eq('statut', 'bloquee').limit(200)),
    lire(db.from('conflits_affectation').select('*').lte('date_debut', jour).gte('date_fin', jour)),
    lireSalaries(), lireAffectations(jour, jour), lirePhases()]);
  const c = parId(chantiers.map((x) => ({ ...x, id: x.chantier_id })));
  const s = parId(salaries);
  const ouverts = chantiers.filter((x) => x.statut === 'en_cours');
  const moyen = ouverts.length ? Math.round(ouverts.reduce((a, x) => a + x.avancement_pct, 0) / ouverts.length) : 0;
  const compagnons = salaries.filter((x) => x.actif && x.role === 'ouvrier');
  const presents = aff.filter((a) => a.salarie_id && couvre(a, jour));
  const nbPresents = new Set(presents.map((a) => a.salarie_id)).size;
  const nbConflits = new Set(conflits.map((x) => x.salarie_id)).size;
  const parChantier = grouper(presents, (a) => a.chantier_id);
  const vus = new Set(bloquees.filter((t) => ['en_cours', 'en_preparation', 'suspendu'].includes(c.get(t.chantier_id)?.statut)).map((t) => t.id));
  const traiter = [
    ...bloquees.filter((t) => vus.has(t.id)).map((t) => ({ id: t.id, t, detail: t.motif_blocage })),
    ...retards.filter((t) => !vus.has(t.tache_id)).map((t) => ({ id: t.tache_id, t, detail: tr`${pl(t.jours_retard, 'jour ouvré', 'jours ouvrés')} de retard` }))];
  const phasesDe = grouper(phases, (p) => p.chantier_id);
  return { html: h`<section class="wrap head"><div><h1>Tableau de bord</h1><p class="mut">${long(auj)} · ${pl(chantiers.length, 'chantier')}</p></div>
    ${roleEst('direction', 'conducteur_travaux') ? h`<div class="hb"><a class="btn pri" href="#/chantiers/nouveau">Nouveau chantier</a></div>` : ''}</section>
  <section class="wrap kpis">
    <div class="pan kpi yel"><b>${ouverts.length}</b><span>chantiers en cours sur ${chantiers.length}</span></div>
    <div class="pan kpi"><b>${moyen} %</b><span>avancement moyen des chantiers en cours</span></div>
    <div class="pan kpi ${retards.length ? 'red' : ''}"><b>${retards.length}</b><span>tâches en retard, ${pl(vus.size, 'bloquée')}</span></div>
    <div class="pan kpi"><b>${nbPresents}<small class="mut" style="font-size:24px"> / ${compagnons.length}</small></b><span>compagnons planifiés ${jour === auj ? tr("aujourd'hui") : tr`le ${court(jour)}`}</span></div>
    <a class="pan kpi card ${nbConflits ? 'red' : ''}" href="#/planning"><b>${nbConflits}</b><span>${nbConflits > 1 ? tr("conflits d'affectation") : tr("conflit d'affectation")} le ${court(jour)}</span></a>
  </section>
  <section class="wrap dash">
    <div class="cards">${chantiers.length ? chantiers.map((x) => carte(x, phasesDe.get(x.chantier_id) || [], s)) : h`<div class="pan vide">Aucun chantier pour le moment.</div>`}</div>
    <aside class="pan"><h3>À traiter</h3><div class="alerts">${traiter.length ? traiter.slice(0, 12).map((x) => h`<a class="al" href="#/tache/${x.id}" style="color:inherit;text-decoration:none"><div>${pastille(x.t.statut)}</div><b>${x.t.libelle}</b><span class="sm mut">${point(x.t.chantier_id)} ${c.get(x.t.chantier_id)?.nom} · ${x.detail}</span></a>`) : h`<p class="mut">Rien à signaler.</p>`}
      ${traiter.length > 12 ? h`<a class="lnk" href="#/taches">Voir toutes les tâches</a>` : ''}</div>
      <div class="today"><h3>Sur les chantiers ${jour === auj ? tr("aujourd'hui") : tr`le ${court(jour)}`}</h3>${parChantier.size ? [...parChantier].map(([id, l]) => h`<div>${point(id)}<span><b>${c.get(id)?.nom}</b> · ${[...new Set(l.map((a) => s.get(a.salarie_id)?.prenom))].join(', ')}</span></div>`) : h`<p class="mut sm">Aucune équipe planifiée.</p>`}</div></aside>
  </section>` };
}
