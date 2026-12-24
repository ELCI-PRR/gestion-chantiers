import { h, ecart, plus, court, debutMois, fmt, aujourdhui, enRetard, couleur, STATUTS_TACHE } from './outils.js';
import { tr } from './langue.js';

/** Diagramme de Gantt d'un chantier : lots, tâches, enchaînements, planning de référence. */
export function gantt({ chantier, lots, phases, taches, liens, reference, mauvais }) {
  const datees = taches.filter((t) => t.date_debut_prevue && t.date_fin_prevue);
  if (!datees.length) return h`<p class="mut">Aucune tâche datée.</p>`;
  const lignes = [];
  const ajouter = (titre, ph) => {
    if (!ph.length) return;
    lignes.push({ titre });
    ph.forEach((p) => datees.filter((t) => t.phase_id === p.id).forEach((t) => lignes.push({ t, p })));
  };
  lots.forEach((l) => ajouter(tr`Lot ${l.code} · ${l.libelle}`, phases.filter((p) => p.lot_id === l.id)));
  ajouter(tr('Sans lot'), phases.filter((p) => !p.lot_id));
  const dates = datees.flatMap((t) => [t.date_debut_prevue, t.date_fin_prevue, ...(reference.has(t.id) ? [reference.get(t.id).date_debut, reference.get(t.id).date_fin] : [])]).sort();
  const A = dates[0], B = plus(dates.at(-1), 1), T = Math.max(1, ecart(A, B));
  const LW = 270, GW = 1000, RH = 30, TOP = 30, H = TOP + lignes.length * RH + 8;
  const x = (d) => LW + ecart(A, d) / T * (GW - LW - 12), y = (i) => TOP + i * RH + RH / 2;
  const col = couleur(chantier.id), idx = new Map();
  lignes.forEach((r, i) => { if (r.t) idx.set(r.t.id, i); });
  const mois = [];
  for (let m = debutMois(A); m < B; m = debutMois(m, 1)) mois.push(m < A ? A : m);
  const parId = new Map(datees.map((t) => [t.id, t]));
  const auj = aujourdhui();
  const large = (s) => /[\u0370-\u04ff]/.test(s);   // lettres grecques et russes, plus larges
  const coupe = (s, n) => s.length > n ? s.slice(0, n - 1) + '…' : s;
  return h`<svg class="gsv" viewBox="0 0 ${GW} ${H}" data-jour="${(GW - LW - 12) / T}" role="img" aria-label="Diagramme de Gantt du chantier ${chantier.nom}">
    <defs><marker id="fl" viewBox="0 0 6 6" refX="5" refY="3" markerWidth="6" markerHeight="6" orient="auto"><path d="M0 0L6 3L0 6z" fill="var(--mut)"/></marker><marker id="flr" viewBox="0 0 6 6" refX="5" refY="3" markerWidth="6" markerHeight="6" orient="auto"><path d="M0 0L6 3L0 6z" fill="var(--red)"/></marker></defs>
    ${mois.map((m, i) => h`<line x1="${x(m)}" x2="${x(m)}" y1="${TOP - 6}" y2="${H}" stroke="var(--lin)"/>${i + 1 < mois.length && x(mois[i + 1]) - x(m) < 46 ? '' : h`<text x="${x(m) + 4}" y="16" font-size="12" class="m">${fmt(m, { month: 'short', year: '2-digit' })}</text>`}`)}
    ${lignes.map((r, i) => {
    if (r.titre) return h`<rect x="0" y="${TOP + i * RH + 3}" width="${GW}" height="${RH - 6}" fill="var(--soft)" rx="4"/><text x="8" y="${y(i) + 4}" font-size="13" font-weight="700">${r.titre}</text>`;
    const { t, p } = r, x0 = x(t.date_debut_prevue), w = Math.max(4, x(plus(t.date_fin_prevue, 1)) - x0), rf = reference.get(t.id), ret = enRetard(t);
    return h`<text x="10" y="${y(i) + 4}" font-size="12.5"><tspan class="m">${coupe(p.libelle, large(p.libelle) ? 12 : 15)} · </tspan>${coupe(t.libelle, large(t.libelle) ? 21 : 26)}</text>
      ${rf ? h`<rect x="${x(rf.date_debut)}" y="${y(i) + 9}" width="${Math.max(3, x(plus(rf.date_fin, 1)) - x(rf.date_debut))}" height="3" rx="1.5" fill="var(--mut)"/>` : ''}
      <g class="poignee" data-tache="${t.id}" tabindex="0" role="link" aria-label="${t.libelle}"><rect x="${x0}" y="${y(i) - 8}" width="${w}" height="16" rx="3" fill="color-mix(in srgb,${col} 25%,transparent)" ${ret ? h`stroke="var(--red)" stroke-width="2"` : ''}/><rect x="${x0}" y="${y(i) - 8}" width="${w * t.avancement_pct / 100}" height="16" rx="3" fill="${col}"/><title>${t.libelle} · ${court(t.date_debut_prevue)} → ${court(t.date_fin_prevue)} · ${STATUTS_TACHE[t.statut]}${ret ? tr(' · en retard') : ''}</title></g>`;
  })}
    ${liens.map((e) => {
    const a = parId.get(e.tache_precedente_id), b = parId.get(e.tache_suivante_id);
    if (!a || !b) return '';
    const ko = mauvais.has(e.id), ia = idx.get(a.id), ib = idx.get(b.id);
    const x1 = e.type_enchainement === 'debut_debut' ? x(a.date_debut_prevue) : x(plus(a.date_fin_prevue, 1));
    const x2 = e.type_enchainement === 'fin_fin' ? x(plus(b.date_fin_prevue, 1)) : x(b.date_debut_prevue);
    const sens = ib > ia ? -9 : 9;
    return h`<path d="M${x1} ${y(ia)} h5 V${y(ib) + sens * 1.5} H${x2 + 3} V${y(ib) + sens}" fill="none" stroke="${ko ? 'var(--red)' : 'var(--mut)'}" stroke-width="1.2" pointer-events="none" ${ko ? h`stroke-dasharray="4 3"` : ''} marker-end="url(#${ko ? 'flr' : 'fl'})"/>`;
  })}
    ${auj >= A && auj < B ? h`<line x1="${x(auj)}" x2="${x(auj)}" y1="${TOP - 6}" y2="${H}" stroke="var(--red)" stroke-width="2"/>` : ''}
  </svg>`;
}

/** Glisser une barre décale la tâche ; un simple clic l'ouvre. */
export function activerGantt(racine, { ouvrir, decaler }) {
  const svg = racine.querySelector('.gsv');
  if (!svg) return;
  svg.addEventListener('keydown', (e) => { const g = e.target.closest('.poignee'); if (g && e.key === 'Enter') ouvrir(g.dataset.tache); });
  svg.addEventListener('pointerdown', (e) => {
    const g = e.target.closest('.poignee');
    if (!g || e.button) return;
    e.preventDefault();
    const echelle = 1000 / svg.getBoundingClientRect().width, pas = Number(svg.dataset.jour), depart = e.clientX;
    let jours = 0;
    const bouger = (ev) => {
      if (!decaler) return;
      jours = Math.round((ev.clientX - depart) * echelle / pas);
      g.classList.toggle('tire', jours !== 0);
      g.setAttribute('transform', `translate(${jours * pas} 0)`);
    };
    const fin = (ev) => {
      removeEventListener('pointermove', bouger); removeEventListener('pointerup', fin); removeEventListener('pointercancel', fin);
      g.classList.remove('tire');
      if (ev.type === 'pointercancel') g.removeAttribute('transform');
      else if (jours) decaler(Number(g.dataset.tache), jours).catch(() => g.removeAttribute('transform'));
      else if (Math.abs(ev.clientX - depart) < 5) ouvrir(g.dataset.tache);
    };
    addEventListener('pointermove', bouger); addEventListener('pointerup', fin); addEventListener('pointercancel', fin);
  });
}
