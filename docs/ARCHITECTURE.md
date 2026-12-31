# Architecture de Clic&Clap

Ce document permet de reprendre le développement sans l'outil d'IA ni le prestataire d'origine.

## Vue d'ensemble

```
iPhone / iPad (appli native Swift)          Navigateur (PC, Mac, iPhone)
  WKWebView ──── charge ────┐                       │
  Pont natif (Photos, Face ID,                      │
  rangement en arrière-plan)│                       │
                            ▼                       ▼
                 Cloudflare Worker « triphotos » (worker/worker.js)
                   ├─ sert la page unique public/index.html (lue sur GitHub, branche main)
                   ├─ API /api/* : comptes (clés d'accès), familles, partages chiffrés, assistance, administration
                   ├─ D1 (SQL) : comptes, appareils, partages (métadonnées), demandes d'assistance
                   └─ KV : morceaux chiffrés des photos partagées, liens grands-parents, FAQ publiée, administrateurs
```

## Les trois parties

1. **public/index.html** : toute l'appli tient dans une seule page HTML, qui fonctionne aussi hors ligne.
   - Le tri, la reconnaissance (modèles exécutés dans le navigateur), les retouches, les albums et le livre photo sont calculés sur l'appareil.
   - Les données locales sont dans IndexedDB : une base par compte (`tri-photos-<compte>`), plus une base « bib » pour les photos gardées dans l'appli iPhone.
   - Sur ordinateur, une sauvegarde JSON du travail est écrite dans le dossier de photos.
2. **worker/worker.js** : le serveur (Cloudflare Worker) et son schéma `worker/schema.sql`.
   - Les tables d'assistance sont créées automatiquement au premier usage.
   - Liaisons : `DB` (D1), `PARTAGES` (KV), `SOURCE` (adresse brute de `public/` sur GitHub).
3. **ios/** : l'appli iPhone et iPad.
   - XcodeGen (`project.yml`).
   - `WebViewController` affiche le site.
   - `PontPhotos` reçoit les commandes de la page : lister et lire les photos, supprimer, créer un album, partager, Face ID (`deverrouiller`), avis (`noter`).
   - `Preparateur` et `MoteurPreparation` préparent les photos en arrière-plan, appli quittée.

## Fabrication de la page

La page est produite à partir d'un modèle et d'étapes successives.

- Les sources de travail sont dans un dossier de travail : `web/modele_v34_sauvegarde.html`, plus les scripts `scripts/etapeX.py`.
- Chaque étape remplace des passages précis (avec vérification du nombre d'occurrences) ou ajoute un module JS/CSS.
- Les modules récents ont chacun leur fichier : `fiabilite.js` (gros imports), `retouches2.js` (retouches automatiques), `referentiel.js` et `referentiel.css` (menu, aide, assistance, légal, données, découverte, hors ligne, verrou, avis).
- Le résultat est copié dans `public/index.html`.

## Publication

- **Site et serveur web** : il suffit de pousser `public/index.html` sur la branche `main`. Le Worker le lit sur GitHub (cache de 5 minutes).
- **Code du Worker** : il se publie par l'API Cloudflare (script `triphotos` et ses 3 liaisons).
- **Appli iPhone** : chaque push sur `ios/**` ou `public/index.html` lance `.github/workflows/ios.yml`, qui enchaîne :
  1. choix de Xcode 26 ;
  2. tests Swift du moteur ;
  3. signature par l'API App Store Connect (`ios/signature.py`) ;
  4. export ;
  5. envoi sur TestFlight.

  Les leçons et pièges sont notés dans `docs/LECONS_APPLE.md`.

## Sécurité

- **Connexion** : clés d'accès WebAuthn (Face ID). Le serveur ne garde que des clés publiques. Le cookie de session est HttpOnly, Secure et SameSite=Strict, et l'origine des requêtes est vérifiée.
- **Partage** : chaque appareil a une paire de clés ECDH. La clé du partage (AES-GCM) est chiffrée pour chaque appareil destinataire. Le serveur ne voit ni les photos, ni leurs noms, ni les titres.
- **Liens grands-parents** : contenu chiffré, dont la clé est dans l'adresse (#…) et n'est jamais envoyée au serveur.
- **Assistance** :
  - envoi possible sans compte, limité à 10 demandes par heure et par adresse IP (hachée) ;
  - suivi par un jeton secret, dont le serveur ne garde que l'empreinte ;
  - administrateurs listés dans KV (`admin:comptes`) ; on le devient avec un code à usage unique (`admin:code`).
- **Suppression de compte** : effacement des clés d'accès, sessions, appareils, contacts, partages et liens, et des sous-comptes créés par le compte. La propriété de la famille passe à un autre membre.

## Tests

Les tests Playwright sont dans le dossier de travail (`web/test_*.js`).
- Il faut un serveur statique sur le port 8765 pour la page seule, et `wrangler dev` sur le port 8787 pour la page avec le serveur.
- Le pont natif est simulé.
- Les tests Swift du moteur tournent sur le Mac de GitHub Actions.

Voir `docs/REFERENTIEL_CLICCLAP.md` pour la liste des tests et la conformité au référentiel.
