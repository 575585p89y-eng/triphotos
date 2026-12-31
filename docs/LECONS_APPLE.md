# Leçons pour publier une appli iPhone (TestFlight / App Store)

Aide-mémoire tiré de la mise en ligne de Clic&Clap (décembre 2026).
À relire avant chaque nouvelle appli.

## Côté Apple (à faire par la personne, une fois par appli)

1. **Identifiant de lot (Bundle ID)** : le noter **exactement** tel qu'il apparaît dans
   App Store Connect → appli → Distribution → « Informations générales » → « Identifiant de lot ».
   Le code de l'appli doit utiliser **le même** (ici `ClicandClap`, et non `fr.clicetclap.app`
   comme prévu au départ). S'ils diffèrent, Apple répond « No suitable application records were found ».
2. Cocher les capacités nécessaires sur l'identifiant (ex. **Associated Domains** pour Face ID / passkeys),
   dans developer.apple.com → Certificates, IDs & Profiles → Identifiers.
3. Clé API App Store Connect (rôle Admin) : Key ID + Issuer ID + fichier .p8.
   Le .p8 ne se télécharge **qu'une fois** : le garder précieusement. Il va uniquement
   dans les secrets GitHub, jamais dans la conversation.
4. Secrets GitHub : `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`, `TEAM_ID`.
5. Ne **pas** cliquer « Soumettre pour vérification » pour un simple test TestFlight.

## Côté fabrication (GitHub Actions, sans Mac personnel)

- **Xcode 26 minimum** exigé par Apple (iOS 26 SDK). À partir d'avril 2027 : Xcode 27 / iOS 27 SDK.
  Les Mac GitHub n'utilisent pas forcément le plus récent par défaut : choisir explicitement
  la version (`sudo xcode-select -s /Applications/Xcode_26.x.app/...`).
- Sans appareil enregistré, la signature automatique échoue (« team has no devices »).
  Solution : créer **par l'API** un certificat de distribution et un profil App Store temporaires
  (`ios/signature.py`), signer en **manuel**, puis tout supprimer à la fin.
- `exportArchive` avec `destination=upload` échoue souvent (« Error Downloading App Information ») :
  exporter un `.ipa` puis l'envoyer avec `xcrun altool --upload-app` (messages d'erreur plus clairs).
- Numéro de build : utiliser `github.run_number` pour qu'il augmente à chaque envoi.
- Déclarer `ITSAppUsesNonExemptEncryption = false` dans Info.plist (évite la question d'export).
- **Mac GitHub souvent saturés** (jobs annulés « not acquired by Runner ») : relancer en alternant
  `macos-15`, `macos-26`, `macos-latest`, `macos-15-intel`. `macos-14` n'est plus accepté.
  Plan B gratuit : **Xcode Cloud** (inclus dans l'abonnement Apple Developer, 25 h/mois).
- Les versions TestFlight expirent après 90 jours : prévoir une relance automatique régulière.

## Travail long en arrière-plan (appli quittée)

- Une page web dans l'appli (WKWebView) s'arrête dès qu'on quitte l'appli : un long travail doit être fait **en Swift**.
- iOS 26+ : `BGContinuedProcessingTaskRequest` (jauge système, continue pendant qu'on utilise d'autres applis).
  Avant iOS 26 : `beginBackgroundTask` (sursis de quelques minutes) + `BGProcessingTaskRequest` (reprise plus tard, souvent la nuit).
- Déclarer dans Info.plist : `UIBackgroundModes` = `processing` et `BGTaskSchedulerPermittedIdentifiers`
  (identifiants qui commencent par l'identifiant de lot). Enregistrer les tâches au lancement de l'appli.
- Fermer l'appli en la balayant vers le haut arrête tout : le dire à l'utilisateur.
- Exemple : `ios/ClicClap/Preparateur.swift`.

## Exigences Apple à prévoir dès le départ (vu sur Clic&Clap)
- **Suppression du compte dans l'appli** : obligatoire dès qu'on peut créer un compte (règle 5.1.1(v)). Prévoir le bouton, la confirmation et l'effacement côté serveur.
- **Demande d'avis** : `AppStore.requestReview(in: scene)` (StoreKit, iOS 16+). iOS l'affiche au plus 3 fois par an et jamais dans TestFlight. La déclencher après une réussite, jamais contre une récompense.
- **Face ID pour verrouiller l'appli** : `LAContext().evaluatePolicy(.deviceOwnerAuthentication…)` (le code de l'iPhone sert de solution de secours). Le texte `NSFaceIDUsageDescription` doit citer tous les usages.
- **Ancienne version de l'appli** : la page web doit toujours prévoir le cas où une commande native n'existe pas encore (« commande inconnue »), pour ne jamais bloquer l'utilisateur.

## Plantage au démarrage dû à la demande d'avis (v1.5–1.6)
- Ne jamais appeler `AppStore.requestReview` dans les premières secondes après l'ouverture, ni sous TestFlight, où elle ne s'affiche de toute façon pas. Il faut l'appeler sur le fil principal, avec la scène `foregroundActive` et aucune fenêtre présentée.
- Une valeur écrite dans le localStorage de WKWebView juste avant un plantage peut être perdue. Un « une seule fois » stocké là peut donc se rejouer à chaque lancement et provoquer un plantage en boucle.
- Toujours garder une commande coupable désactivable côté page (le site est servi en ligne). Ça corrige les appli déjà installées sans attendre une nouvelle version TestFlight.
- Rapports de plantage TestFlight : le workflow `plantages.yml` les récupère via l'API App Store Connect (betaFeedbackCrashSubmissions), chiffrés car le dépôt est public. Ils n'existent que si le testeur a touché « Partager » après le plantage.
