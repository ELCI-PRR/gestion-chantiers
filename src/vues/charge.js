import { lireSalaries, lireAffectations } from '../session.js';
import { h, aujourdhui, jourOuvre, lundi, plus, semaine, court, nb, pl, grouper, somme, nomDe, metier, couvre } from '../outils.js';
import { tr } from '../langue.js';

export async function afficher() {
  const debut = lundi(jourOuvre(aujourdhui())), sem = Array.from({ length: 8 }, (_, i) => plus(debut, 7 * i));
  const [salaries, affs] = await Promise.all([lireSalaries(), lireAffectations(debut, plus(debut, 55))]);
  const actifs = salaries.filter((s) => s.actif && s.role === 'ouvrier'), parS = grouper(affs.filter((a) => a.salarie_id), (a) => a.salarie_id);
  const jour = (l, j) => { const x = l.filter((a) => couvre(a, j)); return x.some((a) => a.creneau === 'journee') ? 1 : new Set(x.map((a) => a.creneau)).size / 2; };
  const charge = new Map(actifs.map((s) => [s.id, sem.map((w) => somme(semaine(w), (j) => jour(parS.get(s.id) || [], j)))]));
  const cap = actifs.length * 5;
  const fond = (v) => v >= 5 ? 'color-mix(in srgb,var(--yel) 75%,transparent)' : v >= 3 ? 'color-mix(in srgb,var(--yel) 45%,transparent)' : v > 0 ? 'color-mix(in srgb,var(--yel) 18%,transparent)' : 'transparent';
  return { html: h`<section class="wrap head"><div><h1>Plan de charge</h1><p class="mut">Jours planifiés par compagnon sur 8 semaines, comparés à la capacité (${pl(actifs.length, 'compagnon')} × 5 jours, congés et jours fériés non déduits). Aide à décider d'une embauche, d'un intérimaire ou d'une sous-traitance.</p></div></section>
    <section class="wrap"><div class="pan"><h2>Charge de l'entreprise</h2><div class="rows" style="margin-top:12px">${sem.map((w, i) => { const p = cap ? somme(actifs, (s) => charge.get(s.id)[i]) / cap * 100 : 0; return h`<div class="row"><span>Sem. du ${court(w)}</span><div class="track"><i style="width:${Math.min(100, p)}%;background:${p > 90 ? 'var(--red)' : 'var(--ink)'}"></i></div><span class="num">${Math.round(p)} %</span></div>`; })}</div><p class="sample" style="margin-top:10px">Une semaine lointaine paraît peu chargée tant que ses tâches ne sont pas affectées.</p></div></section>
    <section class="wrap"><div class="pan scroll"><table class="heat" style="min-width:760px"><thead><tr><th>Compagnon</th>${sem.map((w) => h`<th style="text-align:center">${court(w)}</th>`)}</tr></thead><tbody>${actifs.map((s) => h`<tr><td style="text-align:left"><b>${nomDe(s)}</b><br><span class="mut sm" style="font-weight:500">${metier(s)}</span></td>${charge.get(s.id).map((v) => h`<td style="background:${fond(v)}">${v ? tr`${nb(v, 1)} j` : ''}</td>`)}</tr>`)}</tbody></table></div></section>` };
}
