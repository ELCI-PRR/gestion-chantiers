import { lireChantiers, lirePhases, lireSalaries, lireAffectations, roleEst } from '../session.js';
import { h, aujourdhui, lundi, jourOuvre, plus, ecart, court, fmt, jourCourt, semaine, debutMois, pl, point, couleur, parId, grouper, nomDe, metier, couvre, creneauxEnConflit } from '../outils.js';
import { libelles } from '../langue.js';

const COURT = libelles({ journee: '', matin: ' · matin', apres_midi: ' · ap.-midi' });

export async function afficher({ filtres, rafraichir }) {
  const auj = aujourdhui();
  const f = filtres.planning ||= { lundi: lundi(jourOuvre(auj)), replies: new Set() };
  const jours = semaine(f.lundi);
  const [chantiers, phases, salaries, affs] = await Promise.all([lireChantiers(), lirePhases(), lireSalaries(), lireAffectations(jours[0], jours[4])]);
  const dates = chantiers.filter((c) => c.date_debut_prevue && c.date_fin_prevue && c.statut !== 'clos'), PH = grouper(phases, (p) => p.chantier_id), C = parId(chantiers.map((c) => ({ ...c, id: c.chantier_id })));
  let general = h`<div class="pan vide">Aucun chantier daté.</div>`;
  if (dates.length) {
    const toutes = [...dates, ...dates.flatMap((c) => PH.get(c.chantier_id) || [])];
    const A = debutMois(toutes.map((x) => x.date_debut_prevue).filter(Boolean).sort()[0]), B = debutMois(toutes.map((x) => x.date_fin_prevue).filter(Boolean).sort().at(-1), 1), T = ecart(A, B);
    const x = (d) => ecart(A, d) / T * 100;
    const mois = []; for (let m = A; m < B; m = debutMois(m, 1)) mois.push(m);
    const barre = (d, fi, col, p, id) => d && fi ? h`<${id ? h`a href="#/chantier/${id}"` : h`div`} class="gb ${id ? 'main' : ''}" style="left:${x(d)}%;width:${Math.max(0.5, x(plus(fi, 1)) - x(d))}%;background:color-mix(in srgb,${col} 28%,transparent)" title="${court(d)} → ${court(fi)} · ${p} %"><i style="width:${p}%;background:${col}"></i></${id ? 'a' : 'div'}>` : '';
    general = h`<div class="pan scroll"><div class="gantt"><div class="gr"><span></span><div class="gm">${mois.map((m, i) => h`<span style="left:${x(m)}%">${mois.length > 14 && i % 2 ? '' : fmt(m, { month: 'short' }) + (i === 0 || m.slice(5, 7) === '01' ? ' ' + m.slice(0, 4) : '')}</span>`)}</div></div>
      <div style="position:relative">${dates.map((c) => { const ouvert = !f.replies.has(c.chantier_id), col = couleur(c.chantier_id); return h`<div class="gr gc"><button class="gl" data-act="plier" data-id="${c.chantier_id}" aria-expanded="${ouvert}"><span class="car">${ouvert ? '▾' : '▸'}</span>${point(c.chantier_id)}<b>${c.nom}</b></button><div class="gt">${barre(c.date_debut_prevue, c.date_fin_prevue, col, c.avancement_pct, c.chantier_id)}</div></div>${ouvert ? (PH.get(c.chantier_id) || []).map((p) => h`<div class="gr"><span class="gl sub">${p.libelle}</span><div class="gt">${barre(p.date_debut_prevue, p.date_fin_prevue, col, p.avancement_pct)}</div></div>`) : ''}`; })}
      ${auj >= A && auj < B ? h`<div class="now" style="left:calc(200px + (100% - 200px) * ${x(auj) / 100})"><span>Aujourd'hui</span></div>` : ''}</div></div></div>`;
  }
  let nbConflits = 0;
  const parSalarie = grouper(affs.filter((a) => a.salarie_id), (a) => a.salarie_id);
  const lignes = salaries.filter((s) => s.actif && s.role === 'ouvrier' && (!roleEst('chef_chantier') || parSalarie.has(s.id))).map((s) => h`<tr><td><b>${nomDe(s)}</b><br><span class="mut sm">${metier(s)}</span></td>${jours.map((j) => {
    const l = (parSalarie.get(s.id) || []).filter((a) => couvre(a, j));
    const conflit = l.some((a, i) => l.slice(i + 1).some((b) => creneauxEnConflit(a.creneau, b.creneau)));
    if (conflit) nbConflits++;
    return h`<td class="${conflit ? 'conf' : ''} ${j === auj ? 'tdy' : ''}"><div class="cell">${l.length ? l.map((a) => h`<a class="chip" href="#/tache/${a.tache_id}" style="--c:${couleur(a.chantier_id)};color:inherit;text-decoration:none">${C.get(a.chantier_id)?.nom}${COURT[a.creneau]}</a>`) : h`<span class="mut sm">Disponible</span>`}${conflit ? h`<span class="lt sm">Conflit</span>` : ''}</div></td>`;
  })}</tr>`);
  return {
    html: h`<section class="wrap head np"><div><h1>Planning</h1><p class="mut">Phases des chantiers. La partie foncée de chaque barre montre l'avancement.</p></div></section><section class="wrap np">${general}</section>
    <section class="wrap head"><div><h2>Planning des équipes</h2><p class="mut">Semaine du ${court(jours[0])} au ${court(jours[4])}${nbConflits ? h` · <span class="lt">${pl(nbConflits, "conflit d'affectation", "conflits d'affectation")}</span>` : ''}</p></div>
      <div class="wnav"><button class="btn" data-act="sem" data-n="-7" aria-label="Semaine précédente">←</button><button class="btn" data-act="sem" data-n="0">Cette semaine</button><button class="btn" data-act="sem" data-n="7" aria-label="Semaine suivante">→</button><button class="btn" data-act="imprimer">Imprimer</button></div></section>
    <section class="wrap"><div class="pan scroll">${lignes.length ? h`<table class="wk"><thead><tr><th>Salarié</th>${jours.map((j) => h`<th class="${j === auj ? 'tdy' : ''}">${jourCourt(j)}</th>`)}</tr></thead><tbody>${lignes}</tbody></table>` : h`<p class="vide">Aucun compagnon planifié cette semaine.</p>`}</div></section>`,
    actions: {
      plier: (el) => { const id = Number(el.dataset.id); f.replies.has(id) ? f.replies.delete(id) : f.replies.add(id); rafraichir(); },
      sem: (el) => { const n = Number(el.dataset.n); f.lundi = n ? plus(f.lundi, n) : lundi(jourOuvre(auj)); rafraichir(); },
    },
  };
}
