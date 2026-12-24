import { db } from '../supabase.js';
import { h } from '../outils.js';
import { toast, choixLangue } from '../ui.js';
import { tr } from '../langue.js';

const logo = () => h`<div class="logo"><svg viewBox="0 0 32 32" width="40" height="40" aria-hidden="true"><rect width="32" height="32" rx="9" fill="#ffc20e"/><path d="M7 21a9 9 0 0 1 18 0z" fill="#16181c"/><rect x="5" y="20.5" width="22" height="3.5" rx="1.75" fill="#16181c"/></svg>Suivi chantiers</div>`;
const cadre = (contenu) => h`<section class="wrap"><div class="login">${logo()}${contenu}<div>${choixLangue()}</div></div></section>`;

export function afficher(mode, { rafraichir, erreur }) {
  const envois = {
    connexion: async (form) => {
      const f = new FormData(form);
      const { error } = await db.auth.signInWithPassword({ email: f.get('email').trim(), password: f.get('mdp') });
      if (error) {
        form.querySelector('.err').textContent = error.code === 'invalid_credentials' ? tr('Adresse e-mail ou mot de passe incorrect.')
          : error.code === 'email_not_confirmed' ? tr("Votre adresse n'est pas confirmée. Ouvrez le lien reçu par e-mail.")
          : tr('Connexion impossible. Réessayez dans un instant.');
      }
    },
    motDePasse: async (form) => {
      const mdp = new FormData(form).get('mdp');
      const err = form.querySelector('.err');
      if (mdp.length < 12) { err.textContent = tr('Choisissez au moins 12 caractères.'); return; }
      const { error } = await db.auth.updateUser({ password: mdp });
      if (error) { err.textContent = error.code === 'weak_password' ? tr('Mot de passe trop simple.') : error.code === 'same_password' ? tr("Choisissez un mot de passe différent de l'ancien.") : tr("Le mot de passe n'a pas pu être enregistré."); return; }
      toast(tr('Mot de passe enregistré'));
      history.replaceState(null, '', '#/');
      rafraichir();
    },
  };
  const actions = {
    oubli: async () => {
      const email = document.querySelector('[name=email]').value.trim();
      const err = document.querySelector('.err');
      if (!email) { err.textContent = tr('Saisissez votre adresse e-mail, puis recommencez.'); return; }
      await db.auth.resetPasswordForEmail(email, { redirectTo: location.origin + location.pathname });
      // Même réponse que le compte existe ou non.
      toast(tr('Si un compte existe à cette adresse, un e-mail vient de partir.'));
    },
  };
  let html;
  if (mode === 'mot_de_passe') {
    html = cadre(h`<h1>Choisir un mot de passe</h1><form class="pan" data-env="motDePasse"><label>Nouveau mot de passe (12 caractères au moins)<input type="password" name="mdp" required autocomplete="new-password"></label><p class="err" role="alert"></p><button class="btn pri">Enregistrer</button></form>`);
  } else if (mode === 'sans_fiche') {
    html = cadre(h`<div class="pan"><h2>Compte non rattaché</h2><p class="mut" style="margin:8px 0 14px">Votre compte existe, mais aucune fiche salarié active n'utilise votre adresse e-mail. Demandez à l'administrateur de la renseigner dans votre fiche.</p><button class="btn" data-act="rafraichir">Réessayer</button> <button class="btn" data-act="deconnexion">Se déconnecter</button></div>`);
  } else {
    html = cadre(h`<h1>Connexion</h1>${erreur ? h`<p class="erreur">Ce lien n'est plus valable. Demandez-en un nouveau avec « Mot de passe oublié ».</p>` : ''}
      <form class="pan" data-env="connexion"><label>Adresse e-mail<input type="email" name="email" required autocomplete="username"></label><label>Mot de passe<input type="password" name="mdp" required autocomplete="current-password"></label><p class="err" role="alert"></p><button class="btn pri">Se connecter</button><button class="lnk" type="button" data-act="oubli" style="justify-self:start">Mot de passe oublié</button></form>`);
  }
  return { html, actions, envois };
}
