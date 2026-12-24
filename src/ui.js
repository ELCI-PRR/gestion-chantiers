import { h } from './outils.js';
import { messageErreur } from './supabase.js';
import { tr, langue, LANGUES } from './langue.js';

const toastEl = document.getElementById('toast');
let minuterie;
export function toast(message) {
  toastEl.innerHTML = h`<span style="padding:8px 10px 8px 0">${message}</span>`;
  toastEl.classList.add('on');
  clearTimeout(minuterie);
  minuterie = setTimeout(() => toastEl.classList.remove('on'), 5000);
}

const boite = document.getElementById('dialogue');
boite.addEventListener('click', (e) => { if (e.target.closest('[data-fermer]')) boite.close(); });

function champ(c) {
  const v = c.valeur ?? '';
  const attr = h`name="${c.nom}" ${c.requis ? h`required` : ''} ${c.desactive ? h`disabled` : ''}`;
  let corps;
  if (c.type === 'select') {
    corps = h`<select ${attr}>${c.options.map(([k, l]) => h`<option value="${k}" ${String(k) === String(v) ? h`selected` : ''}>${l}</option>`)}</select>`;
  } else if (c.type === 'cases') {
    const choisis = new Set((v || []).map(String));
    return h`<fieldset class="large"><legend>${c.libelle}</legend><div class="who">${c.options.length ? c.options.map(([k, l, d]) => h`<label class="ck"><input type="checkbox" name="${c.nom}" value="${k}" ${choisis.has(String(k)) ? h`checked` : ''}><span>${l}${d ? h`<small>${d}</small>` : ''}</span></label>`) : h`<span class="mut sm">${c.vide || tr('Aucun choix possible.')}</span>`}</div></fieldset>`;
  } else if (c.type === 'case') {
    return h`<label class="ck"><input type="checkbox" name="${c.nom}" ${v ? h`checked` : ''}><span>${c.libelle}</span></label>`;
  } else if (c.type === 'texte_long') {
    corps = h`<textarea rows="3" ${attr} placeholder="${c.exemple || ''}">${v}</textarea>`;
  } else {
    corps = h`<input type="${c.type || 'text'}" ${attr} value="${v}" placeholder="${c.exemple || ''}" ${c.min !== undefined ? h`min="${c.min}"` : ''} ${c.max !== undefined ? h`max="${c.max}"` : ''} ${c.type === 'number' ? h`step="${c.pas || 1}" inputmode="decimal"` : ''} autocomplete="off">`;
  }
  return h`<label class="${c.large ? 'large' : ''}">${c.libelle}${corps}${c.aide ? h`<small class="mut" style="font-weight:400">${c.aide}</small>` : ''}</label>`;
}

/**
 * Ouvre un formulaire. `envoyer(valeurs)` enregistre ; une erreur s'affiche dans
 * la boîte et la laisse ouverte. Un champ vide vaut null.
 * `surChangement(form, nom)` permet d'adapter le formulaire à la saisie.
 */
export function formulaire({ titre, info, champs, valider = tr('Enregistrer'), envoyer, supprimer, surChangement }) {
  boite.innerHTML = h`<form novalidate><h2>${titre}</h2>${info ? h`<p class="info">${info}</p>` : ''}
    <div class="g2">${champs.map(champ)}</div><p class="err" role="alert"></p>
    <div class="mf">${supprimer ? h`<button type="button" class="btn dgr" data-supprimer>${supprimer.libelle || tr('Supprimer')}</button>` : ''}<span></span>
    <button type="button" class="btn" data-fermer>Annuler</button><button class="btn pri" type="submit">${valider}</button></div></form>`;
  const form = boite.querySelector('form');
  const err = form.querySelector('.err');
  const executer = async (action) => {
    const boutons = form.querySelectorAll('button');
    boutons.forEach((b) => { b.disabled = true; });
    err.textContent = '';
    try { await action(); boite.close(); } catch (e) { err.textContent = messageErreur(e); } finally { boutons.forEach((b) => { b.disabled = false; }); }
  };
  form.addEventListener('submit', (e) => {
    e.preventDefault();
    const invalide = [...form.elements].find((x) => x.willValidate && !x.checkValidity());
    if (invalide) {
      const nom = champs.find((c) => c.nom === invalide.name)?.libelle || tr('Champ');
      err.textContent = invalide.validity.valueMissing ? tr`${nom} : à renseigner.` : tr`${nom} : valeur incorrecte.`;
      invalide.focus();
      return;
    }
    executer(() => envoyer(lireFormulaire(form, champs)));
  });
  let confirme = false;
  form.querySelector('[data-supprimer]')?.addEventListener('click', (e) => {
    if (!confirme) { confirme = true; e.target.textContent = tr('Confirmer la suppression'); return; }
    executer(supprimer.action);
  });
  if (surChangement) form.addEventListener('change', (e) => surChangement(form, e.target.name));
  boite.showModal();
  return form;
}

export function lireFormulaire(form, champs) {
  const f = new FormData(form);
  return Object.fromEntries(champs.map((c) => {
    if (c.type === 'cases') return [c.nom, f.getAll(c.nom)];
    if (c.type === 'case') return [c.nom, f.has(c.nom)];
    const v = String(f.get(c.nom) ?? '').trim();
    if (v === '') return [c.nom, null];
    return [c.nom, c.type === 'number' || c.nombre ? Number(v) : v];
  }));
}

/** Liste des langues, chacune écrite dans sa propre langue. */
export const choixLangue = () => h`<select class="langue" data-chg="langue" aria-label="Langue">${Object.entries(LANGUES).map(([k, l]) => h`<option value="${k}" lang="${k}" ${k === langue ? h`selected` : ''}>${l}</option>`)}</select>`;

export const confirmer = (titre, info, valider, action) => formulaire({ titre, info, champs: [], valider, envoyer: action });
