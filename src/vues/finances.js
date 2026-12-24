import { db, lire, ecrire } from '../supabase.js';
import { roleEst, gereFinances, lireChantiers } from '../session.js';
import { h, aujourdhui, court, eur, eurc, nb, point, couleur, parId, grouper, somme } from '../outils.js';
import { formulaire, toast } from '../ui.js';
import { tr, libelles } from '../langue.js';

const NATURES = libelles({ materiaux: 'Matériaux', sous_traitance: 'Sous-traitance', location: 'Location', frais_chantier: 'Frais de chantier' });
// La base nomme elle-même la ligne sans lot, en français.
const nomLot = (x) => x.lot_id ? x.lot_libelle : tr('Sans lot');

export async function afficher({ filtres, rafraichir }) {
  const [tous, suivi, marches, taux] = await Promise.all([lireChantiers(), lire(db.rpc('suivi_economique')), lire(db.from('marches_chantier').select('*')), lire(db.from('taux_horaires').select('*').order('qualification', { nullsFirst: true }))]);
  if (!tous.length) return { html: h`<section class="wrap head"><h1>Suivi économique</h1></section><section class="wrap"><div class="pan vide">Aucun chantier.</div></section>` };
  const M = new Map(marches.map((m) => [m.chantier_id, m])), SU = grouper(suivi, (x) => x.chantier_id);
  const lignes = tous.map((c) => {
    const L = SU.get(c.chantier_id) || [], marche = M.has(c.chantier_id) ? Number(M.get(c.chantier_id).montant_ht) : null, fin = somme(L, (x) => x.fin_affaire_ht);
    return { c: { ...c, id: c.chantier_id }, L, marche, prevu: somme(L, (x) => x.debourse_prevu_ht), realise: somme(L, (x) => x.realise_ht), raf: somme(L, (x) => x.reste_a_faire_ht), fin, marge: marche === null ? null : marche - fin };
  });
  const sel = lignes.find((x) => x.c.id === filtres.finances) || lignes[0], G = gereFinances(sel.c);
  const depenses = await lire(db.from('depenses_chantier').select('*').eq('chantier_id', sel.c.id).order('jour', { ascending: false }).order('id', { ascending: false }));
  const avec = lignes.filter((x) => x.marche), tot = (k) => somme(avec, (x) => x[k]), margeP = tot('marche') ? tot('marge') / tot('marche') * 100 : 0;
  const lots = sel.L.filter((x) => x.lot_id), LO = parId(lots.map((x) => ({ id: x.lot_id, ...x }))), max = Math.max(1, ...sel.L.map((x) => Math.max(Number(x.debourse_prevu_ht), Number(x.fin_affaire_ht))));
  const fait = async (m) => { await rafraichir(); toast(m); };
  return {
    html: h`<section class="wrap head"><div><h1>Suivi économique</h1><p class="mut">Prévu, réalisé et reste à faire, en euros hors taxes. Le réalisé additionne les heures pointées × taux horaire, les livraisons et les autres dépenses.</p></div>${roleEst('direction') ? h`<div class="hb"><button class="btn" data-act="taux">Taux horaires</button></div>` : ''}</section>
    <section class="wrap kpis"><div class="pan kpi yel"><b>${eur(tot('marche'))}</b><span>marchés HT en portefeuille</span></div><div class="pan kpi"><b>${eur(tot('realise'))}</b><span>déboursé réalisé</span></div><div class="pan kpi"><b>${eur(tot('raf'))}</b><span>reste à faire estimé</span></div><div class="pan kpi ${margeP < 0 ? 'red' : ''}"><b>${nb(margeP, 1)} %</b><span>marge à terminaison</span></div></section>
    <section class="wrap"><div class="pan scroll"><table class="stack fin"><thead><tr><th>Chantier</th><th class="num">Marché</th><th class="num">Avancement</th><th class="num">Réalisé</th><th class="num">Reste à faire</th><th class="num">Fin d'affaire</th><th class="num">Marge à terminaison</th></tr></thead><tbody>${lignes.map((x) => h`<tr data-act="choisir" data-id="${x.c.id}" tabindex="0" style="${x === sel ? 'outline:2px solid var(--yel);outline-offset:-2px' : ''}"><td>${point(x.c.id)} <b>${x.c.nom}</b></td><td class="num">${x.marche === null ? tr('À saisir') : eur(x.marche)}</td><td class="num">${x.c.avancement_pct} %</td><td class="num">${eur(x.realise)}</td><td class="num">${eur(x.raf)}</td><td class="num">${eur(x.fin)}</td><td class="num ${x.marge === null ? '' : x.marge < 0 ? 'neg' : 'pos'}">${x.marche ? `${eur(x.marge)} · ${nb(x.marge / x.marche * 100, 1)} %` : ''}</td></tr>`)}</tbody></table></div></section>
    <section class="wrap"><div class="pan"><div class="head"><div><h2>${sel.c.nom} : budget par lot</h2><p class="mut sm" style="margin-top:4px">Partie foncée : réalisé. Partie colorée : reste à faire. Trait vertical : budget. À droite, l'écart entre la fin d'affaire et le budget.</p></div>${G ? h`<button class="btn" data-act="budget">Marché et budgets</button>` : ''}</div>
      <div class="rows" style="margin-top:14px">${sel.L.map((x) => { const re = Number(x.realise_ht), raf = Number(x.reste_a_faire_ht), b = Number(x.debourse_prevu_ht), e = re + raf - b; return h`<div class="row"><span>${nomLot(x)}</span><div class="track" title="Budget ${eur(b)}, réalisé ${eur(re)}, fin d'affaire ${eur(re + raf)}"><i style="width:${Math.max(0, re / max * 100)}%;background:var(--ink)"></i><i style="left:${Math.max(0, re / max * 100)}%;width:${raf / max * 100}%;background:color-mix(in srgb,${couleur(sel.c.id)} 55%,transparent)"></i>${b ? h`<b style="left:${b / max * 100}%"></b>` : ''}</div><span class="num ${e > b * 0.01 ? 'neg' : ''}">${e > 0 ? '+' : ''}${eur(e)}</span></div>`; })}</div>
      <div class="scroll"><table class="stack fixe" style="margin-top:16px"><thead><tr><th>Lot</th><th class="num">Budget</th><th class="num">Avancement</th><th class="num">Main-d'œuvre</th><th class="num">Matériaux livrés</th><th class="num">Autres dépenses</th><th class="num">Reste à faire</th></tr></thead><tbody>${sel.L.map((x) => h`<tr><td>${nomLot(x)}</td><td class="num">${eur(x.debourse_prevu_ht)}</td><td class="num">${x.lot_id ? `${nb(x.avancement_pct, 0)} %` : ''}</td><td class="num">${eur(x.main_oeuvre_ht)}</td><td class="num">${eur(x.achats_ht)}</td><td class="num">${eur(x.depenses_ht)}</td><td class="num">${eur(x.reste_a_faire_ht)}</td></tr>`)}</tbody></table></div>
      <p class="sample" style="margin-top:12px">« Sans lot » : heures pointées un jour où le salarié n'était pas planifié sur ce chantier, ou dépense sans lot. Taux horaire moyen par qualification, jamais le salaire d'une personne (RGPD).</p></div></section>
    <section class="wrap"><div class="pan"><div class="head" style="align-items:center"><h2>Autres dépenses</h2>${G ? h`<button class="btn" data-act="depense">Ajouter une dépense</button>` : ''}</div>${depenses.length ? h`<table class="stack fixe" style="margin-top:10px"><thead><tr><th>Date</th><th>Nature</th><th>Libellé</th><th>Lot</th><th class="num">Montant HT</th><th></th></tr></thead><tbody>${depenses.map((d) => h`<tr><td>${court(d.jour)}</td><td>${NATURES[d.nature]}</td><td>${d.libelle}</td><td>${LO.get(d.lot_id)?.lot_libelle}</td><td class="num">${eurc(d.montant_ht)}</td><td>${G ? h`<button class="btn pt1" data-act="depense" data-id="${d.id}">Modifier</button>` : ''}</td></tr>`)}</tbody></table>` : h`<p class="vide">Aucune dépense saisie.</p>`}</div></section>`,
    actions: {
      choisir: (el) => { filtres.finances = Number(el.dataset.id); rafraichir(); },
      budget: async () => {
        const b = new Map((await lire(db.from('budgets_lot').select('*').eq('chantier_id', sel.c.id))).map((x) => [x.lot_id, x])), m = M.get(sel.c.id);
        formulaire({ titre: tr('Marché et budgets'), info: tr("Reste à faire vide : calculé d'après l'avancement du lot (budget × part restante)."), champs: [
          { nom: 'montant_ht', libelle: tr('Montant du marché HT (€)'), type: 'number', pas: 0.01, min: 0, requis: true, valeur: m ? Number(m.montant_ht) : '' }, { nom: 'taux', libelle: tr('Retenue de garantie (%)'), type: 'number', pas: 0.01, min: 0, max: 5, requis: true, valeur: m ? Number(m.taux_retenue_garantie) : 5 },
          ...lots.flatMap((l) => { const x = b.get(l.lot_id); return [{ nom: `b${l.lot_id}`, libelle: tr`${l.lot_libelle} : budget`, type: 'number', pas: 0.01, min: 0, valeur: x ? Number(x.debourse_prevu_ht) : '' }, { nom: `r${l.lot_id}`, libelle: tr('Reste à faire réestimé'), type: 'number', pas: 0.01, min: 0, valeur: x?.reste_a_faire_ht == null ? '' : Number(x.reste_a_faire_ht) }]; })],
        envoyer: async (v) => {
          await ecrire(db.from('marches_chantier').upsert({ chantier_id: sel.c.id, montant_ht: v.montant_ht, taux_retenue_garantie: v.taux }));
          const l = lots.filter((x) => v[`b${x.lot_id}`] !== null || v[`r${x.lot_id}`] !== null || b.has(x.lot_id)).map((x) => ({ lot_id: x.lot_id, chantier_id: sel.c.id, debourse_prevu_ht: v[`b${x.lot_id}`] ?? 0, reste_a_faire_ht: v[`r${x.lot_id}`] }));
          if (l.length) await ecrire(db.from('budgets_lot').upsert(l));
          await fait(tr('Budgets enregistrés'));
        } });
      },
      depense: (el) => {
        const d = depenses.find((x) => x.id === Number(el.dataset.id));
        formulaire({ titre: d ? tr('Modifier la dépense') : tr('Ajouter une dépense'), info: tr('Les matériaux commandés dans Approvisionnement sont déjà comptés à la livraison.'), champs: [
          { nom: 'nature', libelle: tr('Nature'), type: 'select', valeur: d?.nature ?? 'sous_traitance', options: Object.entries(NATURES) }, { nom: 'lot_id', libelle: tr('Lot'), type: 'select', nombre: true, valeur: d?.lot_id, options: [['', tr('Sans lot')], ...lots.map((l) => [l.lot_id, l.lot_libelle])] },
          { nom: 'libelle', libelle: tr('Libellé'), requis: true, large: true, valeur: d?.libelle }, { nom: 'jour', libelle: tr('Date'), type: 'date', requis: true, valeur: d?.jour ?? aujourdhui() }, { nom: 'montant_ht', libelle: tr('Montant HT (€)'), type: 'number', pas: 0.01, requis: true, valeur: d ? Number(d.montant_ht) : '', aide: tr('Négatif pour un avoir.') }],
        envoyer: async (v) => { await ecrire(d ? db.from('depenses_chantier').update(v).eq('id', d.id) : db.from('depenses_chantier').insert({ ...v, chantier_id: sel.c.id })); await fait(tr('Dépense enregistrée')); },
        supprimer: d && { action: async () => { await ecrire(db.from('depenses_chantier').delete().eq('id', d.id)); await fait(tr('Dépense supprimée')); } } });
      },
      taux: () => formulaire({ titre: tr('Taux horaires moyens'), info: tr("Un taux par ligne : « qualification ; taux en euros ». La ligne « défaut » s'applique aux autres qualifications."), champs: [{ nom: 't', libelle: tr('Taux'), type: 'texte_long', requis: true, large: true, valeur: taux.map((t) => `${t.qualification ?? tr('défaut')} ; ${nb(t.taux_ht)}`).join('\n') }],
        envoyer: async (v) => {
          const l = v.t.split('\n').map((x) => x.trim()).filter(Boolean).map((x, i) => { const k = x.lastIndexOf(';'), q = x.slice(0, k).trim(), n = Number(x.slice(k + 1).trim().replace(',', '.')); if (k < 1 || !q || !(n > 0 && n < 1000)) throw { message: tr`Ligne ${i + 1} : écrivez « qualification ; taux ».` }; return { qualification: /^d[ée]faut$/i.test(q) || q.toLowerCase() === tr('défaut').toLowerCase() ? null : q, taux_ht: n }; });
          if (!l.some((x) => x.qualification === null)) throw { message: tr('Gardez une ligne « défaut ».') };
          const cle = (q) => (q ?? '').toLowerCase(), avant = new Map(taux.map((t) => [cle(t.qualification), t]));
          if (new Set(l.map((x) => cle(x.qualification))).size < l.length) throw { message: tr('Une qualification apparaît deux fois.') };
          for (const x of l) { const t = avant.get(cle(x.qualification)); if (!t) await ecrire(db.from('taux_horaires').insert(x)); else if (Number(t.taux_ht) !== x.taux_ht) await ecrire(db.from('taux_horaires').update({ taux_ht: x.taux_ht }).eq('id', t.id)); avant.delete(cle(x.qualification)); }
          if (avant.size) await ecrire(db.from('taux_horaires').delete().in('id', [...avant.values()].map((t) => t.id)));
          await fait(tr('Taux enregistrés'));
        } }),
    },
  };
}
