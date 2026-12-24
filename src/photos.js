import { db, lire, ecrire } from './supabase.js';
import { h } from './outils.js';
import { tr } from './langue.js';

/** Réduit la photo. Le nouveau fichier ne contient plus la position GPS (RGPD). */
async function preparer(fichier) {
  let img;
  try { img = await createImageBitmap(fichier); } catch { throw { message: tr("Ce fichier n'est pas une photo lisible.") }; }
  const k = Math.min(1, 1600 / Math.max(img.width, img.height));
  const toile = Object.assign(document.createElement('canvas'), { width: Math.round(img.width * k), height: Math.round(img.height * k) });
  toile.getContext('2d').drawImage(img, 0, 0, toile.width, toile.height);
  return new Promise((ok, ko) => toile.toBlob((b) => b ? ok(b) : ko({ message: tr("La photo n'a pas pu être préparée.") }), 'image/jpeg', 0.82));
}

/** `lien` : { journal_id } ou { reserve_id } ou { tache_id }. */
export async function ajouterPhoto(fichier, chantierId, lien) {
  const image = await preparer(fichier);
  const chemin = `${chantierId}/${crypto.randomUUID()}.jpg`;
  const { error } = await db.storage.from('photos').upload(chemin, image, { contentType: 'image/jpeg' });
  if (error) throw { message: tr("La photo n'a pas pu être envoyée.") };
  await ecrire(db.from('photos').insert({ chantier_id: chantierId, chemin, ...lien }));
}

/** Ajoute à chaque photo une adresse temporaire (1 h). */
export async function lirePhotos(colonne, ids) {
  if (!ids.length) return [];
  const photos = await lire(db.from('photos').select('*').in(colonne, ids).order('id'));
  if (!photos.length) return [];
  const { data } = await db.storage.from('photos').createSignedUrls(photos.map((p) => p.chemin), 3600);
  const url = new Map((data || []).map((d) => [d.path, d.signedUrl]));
  return photos.map((p) => ({ ...p, url: url.get(p.chemin) }));
}

export const vignettes = (photos) => photos.length ? h`<div class="photos">${photos.map((p) => p.url ? h`<figure><a href="${p.url}" target="_blank" rel="noopener"><img src="${p.url}" alt="${p.legende || tr('Photo de chantier')}" loading="lazy"></a></figure>` : h`<span class="photo">Photo</span>`)}</div>` : '';
export const boutonPhoto = (donnees) => h`<label class="btn pt1 np" style="display:inline-flex;align-items:center">Ajouter une photo<input type="file" accept="image/*" hidden data-chg="photo" ${donnees}></label>`;
