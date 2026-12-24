import { db, lire } from '../supabase.js';
import { session, lireAffectations } from '../session.js';
import { h, aujourdhui, jourOuvre, lundi, plus, semaine, court, long, fmt, maj, couleur, parId, couvre, CRENEAUX } from '../outils.js';
import { toast } from '../ui.js';
import { ajouterPhoto, lirePhotos, vignettes, boutonPhoto } from '../photos.js';
import { tr } from '../langue.js';

/** Écran de l'ouvrier : son propre planning, rien d'autre. */
export async function afficher({ filtres, rafraichir }) {
  const jour = filtres.jour ||= jourOuvre(aujourdhui());
  const jours = semaine(jour);
  const miennes = await lireAffectations(jours[0], jours[4]);
  const [taches, chantiers] = await Promise.all([
    miennes.length ? lire(db.from('taches').select('*, phases(libelle)').in('id', [...new Set(miennes.map((a) => a.tache_id))])) : [],
    lire(db.from('chantiers').select('id, nom, adresse, code_postal, ville'))]);
  const T = parId(taches), C = parId(chantiers), duJour = miennes.filter((a) => couvre(a, jour) && T.has(a.tache_id));
  const photos = await lirePhotos('tache_id', duJour.map((a) => a.tache_id));
  return {
    html: h`<section class="wrap"><div class="phone"><div><h1>Bonjour ${session.moi.prenom}</h1><p class="mut">${long(jour)}</p></div>
      <div class="wnav"><button class="btn" data-act="sem" data-n="-7" aria-label="Semaine précédente">←</button><button class="btn" data-act="sem" data-n="0">Aujourd'hui</button><button class="btn" data-act="sem" data-n="7" aria-label="Semaine suivante">→</button></div>
      <div class="days">${jours.map((j) => { const a = miennes.find((x) => couvre(x, j)); return h`<button data-act="jour" data-j="${j}" class="${j === jour ? 'on' : ''}" aria-label="${long(j)}">${maj(fmt(j, { weekday: 'short' }))}<br>${Number(j.slice(8))}${a ? h`<i style="background:${couleur(a.chantier_id)}"></i>` : ''}</button>`; })}</div>
      ${duJour.length ? duJour.map((a) => { const t = T.get(a.tache_id), c = C.get(a.chantier_id); return h`<article class="pan job" style="--c:${couleur(a.chantier_id)}"><span class="sm mut">${CRENEAUX[a.creneau]} · ${t.phases?.libelle}</span><h3>${t.libelle}</h3>
        <p><b>${c?.nom}</b><br><span class="mut">${[c?.adresse, c?.code_postal, c?.ville].filter(Boolean).join(' ')}</span></p>${t.description ? h`<p class="note">${t.description}</p>` : ''}<p class="sm mut">Jusqu'au ${court(a.date_fin)}</p>
        ${vignettes(photos.filter((p) => p.tache_id === t.id))}<div>${boutonPhoto(h`data-t="${t.id}" data-c="${a.chantier_id}"`)}</div></article>`; }) : h`<div class="pan vide">Rien de planifié ce jour-là.</div>`}
      <p class="sample">Évitez de photographier des visages. La position GPS est retirée des photos avant l'envoi.</p></div></section>`,
    actions: { jour: (el) => { filtres.jour = el.dataset.j; rafraichir(); }, sem: (el) => { const n = Number(el.dataset.n); filtres.jour = n ? plus(lundi(jour), n) : jourOuvre(aujourdhui()); rafraichir(); } },
    changements: { photo: async (el) => { toast(tr('Envoi de la photo…')); await ajouterPhoto(el.files[0], Number(el.dataset.c), { tache_id: Number(el.dataset.t) }); await rafraichir(); toast(tr('Photo ajoutée')); } },
  };
}
