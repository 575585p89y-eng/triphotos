# Journal des versions de Clic&Clap

## 1.9 (02/01/2027)
- Appli iPhone : à l'import des nouveautés de la photothèque, l'appli demande quoi faire :
  - tout importer ;
  - tout sauf les captures d'écran ;
  - choisir lesquels, dans une grille par mois avec vignettes chargées à la demande, filtres Photos, Vidéos et Sans captures, et sélection d'un mois entier ;
  - plus tard.
- Les éléments non choisis sont mémorisés (réglage `natifIgnores`) et ne sont plus proposés. Un lien permet de les faire revenir.

## 1.8 (01/01/2027)
- Tâche continue iOS 26 :
  - identifiant générique `ClicandClap.rangement.*` dans Info.plist ;
  - identifiant concret enregistré juste avant la demande, comme l'indique l'en-tête Apple, avec repli sur l'identifiant fixe ;
  - redemandée à chaque retour dans l'appli s'il reste des photos ;
  - pas de double demande.
- Progression « battement » toutes les 5 s : iOS arrête les tâches dont la progression ne bouge pas, par exemple pendant le téléchargement d'une photo iCloud.
- Notification « Rangement en pause » quand iOS arrête la tâche. La tâche de nuit est alors reprogrammée.
- Journal du rangement conservé (UserDefaults) et joint automatiquement aux demandes d'assistance. Il ne contient que des nombres et des heures.

## 1.7 (31/12/2026)
- Correction d'un plantage au démarrage de l'appli iPhone, environ 2 s après l'ouverture. Cause probable : la demande d'avis (`AppStore.requestReview`), déclenchée automatiquement par le rangement restauré au lancement. Elle est désormais désactivée sous TestFlight, différée à au moins 20 s, et seulement si l'appli est au premier plan sans fenêtre ouverte. Côté page, elle est coupée pour les appli 1.5 et 1.6.
- Sécurisation obligatoire : Face ID (ou le code de l'iPhone) à la première ouverture, puis à chaque ouverture et au retour après le délai choisi. Si l'iPhone n'a pas de code, l'appli explique comment en créer un.

## 1.6 (31/12/2026)
- « Mon année en film » : film photos et vidéos par défaut, plus « Spécial photos » et « Spécial vidéos ». Les extraits sont pris au cœur de chaque vidéo et placés dans l'ordre de l'année.
- Appli iPhone : nouvelle commande native `extrait`, qui produit un extrait MP4 540p de quelques secondes, même pour une vidéo sur iCloud. Les vidéos entrent ainsi dans tous les films.
- Le bilan de l'année compte les vidéos, et une année sans photo mais avec des vidéos apparaît aussi.

## 1.5 (31/12/2026)
- Menu ☰ : Paramètres et options (rubrique unique), Aide et assistance, Nouveautés, Mes données, Informations légales, À propos.
- Assistance dans l'appli :
  - bug, question, assistance technique ou suggestion, avec capture ;
  - numéro de suivi, réponses visibles dans l'appli, envoi différé hors ligne ;
  - pistes immédiates tirées de la FAQ.
- Administration : suivi central des demandes (priorité, délais, statuts, réponses) et FAQ publiée depuis l'appli.
- Présentation à la première ouverture : 6 écrans, peut être passée, reprise ou revue.
- Export des données (JSON, Excel) et suppression du compte depuis l'appli.
- Bandeau hors ligne.
- Mentions légales, politique de confidentialité, CGU.
- Mention de l'IA sur les albums proposés.
- iPhone : verrouillage par Face ID (facultatif) et demande d'avis Apple après une réussite.
- Accessibilité : contraste des textes discrets corrigé (WCAG AA), libellés pour lecteurs d'écran.

## 1.4 (30/12/2026)
- Retouches automatiques :
  - « Générer toutes les retouches utiles », puis tout valider, tout refuser ou choisir une par une ;
  - photos très sombres, contre-jour, netteté douce sur les photos un peu floues ;
  - les photos HEIC de l'iPhone sont acceptées, et les retouches sont gardées dans l'appli iPhone.
- Une photo sombre n'est plus prise pour une photo floue.

## 1.3 (29/12/2026)
- iPhone : le rangement continue appli quittée (tâche d'arrière-plan iOS 26, relais de nuit), avec une notification quand c'est prêt.

## 1.2 (28/12/2026)
- Gros imports fiables : délais par photo, tolérance aux photos illisibles, écran maintenu allumé, reprise automatique.
- Téléchargements dans l'appli iPhone passés par le menu de partage.

## 1.1 (décembre 2026)
- Appli iPhone native (TestFlight), comptes Face ID, partage familial chiffré de bout en bout.
