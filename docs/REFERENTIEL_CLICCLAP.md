# Clic&Clap face au référentiel SB CONSULTING

Mise à jour : 02/01/2027 (version 1.8)

Légende :
- ✅ fait
- 🟡 partiel
- ⏳ à faire
- ➖ ne s'applique pas (avec la raison)
- 👤 décision à prendre par SB CONSULTING

## 1. Conception

### 1.1 Multiplateforme
| Règle | Statut | Détail |
| --- | --- | --- |
| Supports cibles | ✅ | Retenus : iPhone, iPad, web PC/Mac, puis Android (en pause, à la demande). Admin Shopify : ➖, ce n'est pas un outil marchand. |
| Affichage adapté, portrait/paysage | ✅ | Mise en page fluide. Sur tablette et ordinateur, le menu s'ouvre en panneau latéral. Les zones sûres de l'iPhone (encoche) sont respectées. |
| Spécificités de chaque support | 🟡 | iPhone : photothèque native, rangement appli fermée, Face ID, menu de partage. PC : rangement de dossier (Chrome/Edge), glisser-déposer. Il manque encore les raccourcis clavier généralisés sur ordinateur. |
| Synchronisation entre supports | 🟡 | Compte, famille et partages : synchronisés. **Photos et albums : volontairement non synchronisés**, car la promesse est « vos photos ne quittent pas votre appareil ». Une synchronisation chiffrée de bout en bout est possible plus tard (coût de stockage à prévoir). 👤 À décider. |
| Test dans l'environnement final | 🟡 | TestFlight et navigateur : oui. App Store : au palier 3. |
| PC sans Mac | ✅ | Compilation iOS sur les Mac de GitHub Actions. Aucun Mac n'est nécessaire. |

### 1.2 Hors ligne
| Règle | Statut | Détail |
| --- | --- | --- |
| Niveau d'exigence | ✅ | Hors ligne complet pour l'essentiel (tri, albums, retouches, livres). |
| Fonctions qui exigent Internet | ✅ | Compte, partage, demandes d'assistance, fonds de carte, premier téléchargement des modèles de reconnaissance. La liste est dans Menu › À propos. |
| Stockage local chiffré | 🟡 | Les données restent dans la mémoire de l'appli (IndexedDB), protégée par le chiffrement de l'iPhone (Protection des données d'iOS) et par le verrouillage Face ID, obligatoire depuis la 1.7. Il n'y a pas de chiffrement applicatif supplémentaire sur ordinateur. |
| Resynchronisation, file d'attente | ✅ | Une demande d'assistance écrite hors ligne est gardée puis envoyée au retour du réseau (testé). Partages : les envois se relancent ; il n'y a ni doublon ni écrasement, car chaque partage a un identifiant unique. |
| Informer l'utilisateur | ✅ | Bandeau « Hors ligne » avec le nombre de demandes en attente, et message au retour du réseau. |
| Tests de coupure en pleine opération | ✅ | Coupure pendant l'envoi d'une demande (test_referentiel.js) et interruption d'un gros import avec reprise (test_gros.js). |

### 1.3 Ergonomie, accessibilité, langues
| Règle | Statut | Détail |
| --- | --- | --- |
| Interface homogène, peu de clics | ✅ | Boutons, cartes et couleurs uniques dans toute l'appli. |
| Textes relus | ✅ | Relus à chaque livraison. Les textes trompeurs sont corrigés, par exemple « fichiers non modifiés » dans l'appli iPhone. |
| Explications, recherche, filtres, tri | ✅ | Recherche de photos, filtres d'albums, recherche dans la FAQ. |
| Parcours de prise en main | ✅ | 6 écrans à la première ouverture. On peut le passer, il reprend là où on s'était arrêté, et on peut le revoir depuis l'Aide. |
| WCAG 2.1 AA | 🟡 | Audit automatique axe-core : 0 erreur sur l'accueil, le menu, la découverte et les résultats (contraste corrigé). Touches de 44 px minimum, libellés pour les lecteurs d'écran, animations réduites si l'appareil le demande. Il reste à faire un test manuel avec VoiceOver. |
| Directive européenne sur l'accessibilité | 👤 | Exemption possible si SB CONSULTING est une microentreprise (moins de 10 personnes et moins de 2 M€ de chiffre d'affaires). À confirmer. |
| Langues | 👤 | Français seulement pour l'instant. Proposition : ajouter l'anglais avant le lancement public. Tous les textes sont déjà regroupés par écran, ce qui facilite la traduction. |
| Automatiser les tâches répétitives | ✅ | C'est le cœur de l'appli : tri, sélection des meilleures photos, retouches proposées, rangement des nouvelles photos. |

### 1.4 Paramètres
| Règle | Statut | Détail |
| --- | --- | --- |
| Rubrique unique « Paramètres et options » | ✅ | Menu ☰ › Paramètres et options. Les réglages du tri, auparavant sur l'accueil, y ont été déplacés. |
| Options activables sans perte de données | ✅ | Animations de fête, avis de nouveautés, bandeau hors ligne, verrouillage Face ID. |
| Fonctions de sécurité non désactivables | ✅ | Le chiffrement des partages et Face ID pour le compte ne sont pas désactivables. |
| Paramètres par utilisateur | ✅ | Chaque compte et sous-compte a sa propre mémoire sur l'appareil. |
| Informations d'inscription modifiables | ✅ | Prénom modifiable (Mon compte). |
| Export Excel/PDF | ✅ | Liste des photos (Excel), livre photo (PDF), export JSON des données. |
| Personnalisation avancée et identité visuelle | ➖ | Offre Entreprise : sans objet pour une appli grand public. |

### 1.5 Sécurité
| Règle | Statut | Détail |
| --- | --- | --- |
| Authentification | ✅ | Clés d'accès (Face ID, Touch ID, empreinte ; à défaut, le code de l'appareil). Pas de mot de passe, donc rien à réinitialiser. MFA : ➖, car il n'y a pas de données de santé ni de secret professionnel ; la clé d'accès combine déjà l'appareil et la biométrie. |
| Verrouillage après inactivité | ✅ | Facultatif, dans l'appli iPhone : 1, 5, 15 ou 60 minutes. Il est facultatif car les photos restent sur l'appareil, déjà protégé par son propre verrouillage. |
| Rôles et cloisonnement | ✅ | Compte principal, sous-comptes enfants, famille, contacts. Chaque compte a sa propre photothèque, sans aucun mélange. Les comptes administrateurs sont séparés. |
| Chiffrement en transit et au repos | ✅ | HTTPS partout. Partages chiffrés de bout en bout (ECDH P-256 + AES-GCM) : le serveur ne peut pas les lire. |
| Traçabilité des opérations sensibles | 🟡 | Suppressions de compte et demandes horodatées. Il manque un journal d'audit dédié côté serveur. |
| Sauvegardes et restauration testée | 🟡 | Sauvegarde automatique du travail de l'utilisateur dans son dossier de photos (sur ordinateur). Base serveur : Cloudflare D1, avec restauration à un instant donné (Time Travel, 30 jours). Un essai de restauration est à faire au palier 2. |
| Réversibilité | ✅ | Export JSON du compte et des données locales, et suppression immédiate du compte (exigée aussi par Apple). |
| Données réelles en développement | ✅ | Tests sur photos et comptes fictifs uniquement. Les clés Apple et Cloudflare sont dans les secrets GitHub, jamais dans le code. |
| Procédure d'incident ou de violation | ⏳ | À rédiger avant le palier 2 : notification à la CNIL sous 72 h et information des utilisateurs. |

### 1.6 Conformité juridique
| Règle | Statut | Détail |
| --- | --- | --- |
| Mentions légales, confidentialité, CGU | 🟡 | Rédigées et visibles dans l'appli (Menu › Informations légales). 👤 Il manque la forme juridique, l'adresse, le SIRET et le directeur de la publication. À relire par un juriste avant le lancement payant. |
| Registre des traitements, DPA, sous-traitants | 🟡 | Les sous-traitants sont listés dans la politique de confidentialité (Cloudflare, jsDelivr, CARTO/OpenStreetMap, Apple). Le registre est à tenir côté SB CONSULTING. DPA : ➖ tant qu'il n'y a pas de clients professionnels. |
| Hébergement dans l'UE | 🟡 | Cloudflare (réseau mondial, base D1 sans localisation garantie). Les données hébergées restent minimes : prénom, clés publiques et partages chiffrés illisibles. 👤 La juridiction UE de Cloudflare est possible si nécessaire. |
| AIPD | ➖ | Pas de traitement à grande échelle de données sensibles côté serveur : la reconnaissance des visages se fait sur l'appareil. À réévaluer si une synchronisation des photos est ajoutée. |
| Avertissement « outil d'aide » | ✅ | Dans les CGU : le tri et les retouches automatiques peuvent se tromper, et rien n'est supprimé sans validation. |
| Offres grand public (rétractation, résiliation en 3 clics, prix TTC, médiateur) | ⏳ | À faire quand le payant arrivera. Les abonnements passeront par l'App Store, qui gère déjà rétractation et résiliation. |
| Traceurs et consentement | ✅ | Aucun traceur ni mesure d'audience : un seul cookie de session, strictement nécessaire. Pas de bannière nécessaire. |
| Marque et nom de domaine | 👤 | Vérifier la disponibilité de « Clic&Clap » à l'INPI, déposer le nom et le logo, réserver le nom de domaine (par exemple clicetclap.fr). Rien n'est acheté sans accord. |

### 1.7 Intelligence artificielle
| Règle | Statut | Détail |
| --- | --- | --- |
| Signaler ce qui est généré par une IA | ✅ | Mention sur l'écran des albums (« proposés automatiquement par l'IA de votre appareil »), dans la politique de confidentialité et sur les retouches (avant/après). |
| Pas d'entraînement sur les données des clients | ✅ | Les modèles sont exécutés sur l'appareil, sans aucun envoi. |
| Validation humaine | ✅ | Suppressions, retouches et partages sont toujours validés par l'utilisateur. |
| Coût par appel | ➖ | Aucune IA distante, donc coût nul. Les réponses automatiques de l'assistance sont tirées de la FAQ, sans IA payante (consigne « n'achète rien »). |
| AI Act (transparence) | ✅ | Usage à risque minimal (classement de photos personnelles). Les mentions de transparence sont en place. À revérifier au lancement. |

### 1.8 Règles métier datées
➖ Ne s'applique pas : Clic&Clap n'utilise aucune valeur réglementaire (contrairement à la paie ou aux délais de procédure). Les seuils (distance de voyage, sensibilité du flou) sont des réglages utilisateur.

### 1.9 Assistance
| Règle | Statut | Détail |
| --- | --- | --- |
| Rubrique « Aide et assistance » | ✅ | Signaler un bug, poser une question, demander une assistance technique, suggérer une amélioration. Capture jointe possible, informations techniques en option. |
| Accusé et suivi | ✅ | Numéro de suivi immédiat (CC-AAMMJJ-XXXX). Statuts : reçue, en cours, réponse disponible, terminée. Pastille quand une réponse arrive, et possibilité d'ajouter une précision. Fonctionne sans compte. |
| FAQ, guides, tutoriels | ✅ | FAQ intégrée avec recherche, guide de démarrage rapide, présentation rejouable. |
| Outil central d'administration | ✅ | Menu › Administration (réservé aux comptes administrateurs). Demandes triées par priorité puis ancienneté, priorité automatique (bug bloquant = haute), alerte de délai dépassé (24 h, 72 h ou 7 jours), changement de catégorie, priorité et statut, réponse, ajout à la FAQ après validation. |
| Réponses automatiques | 🟡 | Pendant la saisie, l'appli propose les réponses de la FAQ (sans IA distante). Toute réponse personnelle passe par une personne. 👤 À valider : faut-il une IA payante pour répondre seule aux questions d'usage ? |
| Outil commun à toutes les applis | 🟡 | Le code est prêt à être réutilisé, mais il est propre à Clic&Clap pour l'instant. À mutualiser au moment de la 2e appli. |

### 1.10 Documentation utilisateur
| Règle | Statut | Détail |
| --- | --- | --- |
| Parcours interactif | ✅ | Une étape par écran, illustration, progression visible ; on peut le quitter et le reprendre. |
| Guide de démarrage rapide et FAQ | ✅ | Dans l'Aide. |
| Guide PDF, vidéos | ⏳ | Facultatifs jusqu'au lancement public. |

### 1.11 Avis et amélioration continue
| Règle | Statut | Détail |
| --- | --- | --- |
| Demande d'avis par le store | ✅ | Appli iPhone : demande native Apple après la 2e réussite (rangement terminé avec albums), au plus une fois tous les 4 mois, sans contrepartie. |
| Proposer des fonctions | ✅ | « Suggérer une amélioration » dans l'Aide et depuis les Nouveautés. |
| Mesure de l'usage | ➖ | Volontairement absente pour respecter la vie privée (aucun traceur). Alternative : compteurs anonymes et agrégés côté serveur. 👤 À décider. |

### 1.12 Mises à jour
| Règle | Statut | Détail |
| --- | --- | --- |
| Notes de version dans l'appli | ✅ | Menu › Nouveautés, plus un message après chaque mise à jour (désactivable). |
| Migration sans perte | ✅ | Base locale versionnée. Les réglages et le travail sont conservés d'une version à l'autre (testé à chaque livraison). |
| Versions minimales annoncées | ✅ | iOS 16, Chrome ou Edge récents, Safari 16 (Menu › À propos). |

## 2. Recette

### Tests automatisés
Tous passent au 31/12/2026, dans le dossier de travail (Playwright et Mac CI) :

| Domaine | Tests | Résultat |
| --- | --- | --- |
| Référentiel | test_referentiel | 30/30 |
| Verrouillage Face ID et demande d'avis | test_verrou | 10/10 |
| Retouches | test_rt2 | 13/13 |
| Appli iPhone | test_appli (28/28), test_appli2 (31/31), test_natif, test_volume (3 000 photos), test_gros | tous passent |
| Moteur de rangement en arrière-plan (Swift, sur Mac) | 22 contrôles | tous passent |
| Comptes, partage, famille, grands-parents | test_compte, test_partage, test_fam, test_gp | tous passent |
| Tri et bibliothèque | test_cats, test_bib, test_iphone, test_retouche | tous passent |
| Accessibilité | test_a11y (axe-core, WCAG 2.1 AA) | 0 erreur |

### Go/No Go
| Palier | État |
| --- | --- |
| Palier 1 (bêta privée TestFlight) | ✅ Atteint, sous réserve du test manuel VoiceOver. |
| Palier 2 (pilote payant) | ⏳ Il manque : modèle d'abonnement, informations de l'éditeur, procédure d'incident, essai de restauration, surveillance des erreurs côté serveur. |
| Palier 3 (lancement public) | ⏳ Il manque : analyse concurrentielle, marque et domaine, fiche App Store, supports commerciaux. |

## 3 à 6. Pilotage, stratégie produit et commerciale
| Sujet | Statut | Détail |
| --- | --- | --- |
| Code versionné, documentation | ✅ | GitHub. Voir docs/ARCHITECTURE.md, CHANGELOG.md et docs/LECONS_APPLE.md. |
| Environnements séparés (développement, recette, production) | 🟡 | Développement et recette : serveur local identique (wrangler) et TestFlight. Production : Cloudflare. Il manque un environnement de recette en ligne séparé. |
| Retour arrière | ✅ | Chaque version est un commit : revenir en arrière consiste à republier le commit précédent. Pour l'appli iPhone, les builds TestFlight précédents restent disponibles. |
| Surveillance des erreurs | 🟡 | Journaux Cloudflare. Pas d'alerte automatique pour l'instant. |
| Maîtrise des comptes | ✅ | Comptes Apple, GitHub et Cloudflare au nom de SB CONSULTING. |
| Concurrence, différenciation, prix, Clients Fondateurs, parrainage, promotions, supports commerciaux, tableau de bord | 👤 | Pas encore démarré. Pistes de différenciation déjà présentes : tri 100 % sur l'appareil (vie privée), albums de voyage automatiques, livre photo, mode grands-parents sans compte, partage chiffré. À formaliser avant le palier 3. |

## Vérification du nom (02/01/2027, sans rien acheter)

**Noms de domaine** (vérifiés avec l'outil de disponibilité Cloudflare, en lecture seule) :
- Déjà pris : clicclap.com, clicandclap.com, clic-clap.com.
- Libres : clicetclap.com (environ 11 $/an), clicclap.app et clicandclap.app (environ 8 $ la première année, puis 14 $/an), clicclap.io (32 $ puis 50 $/an).
- Extensions .fr et .eu : l'outil ne peut pas les vérifier. À contrôler sur afnic.fr, c'est gratuit.

**Marques et sociétés** (premier repérage web ; la base INPI n'était pas consultable directement) :
- ⚠️ Une société **CLICK&CLAPP** existe : SASU, Paris 8e, SIREN 947 924 908, créée en 2022. Son activité est l'**édition de logiciels applicatifs**, c'est-à-dire le même secteur que Clic&Clap, avec un nom très proche à l'oral. Risque de confusion sérieux.
- Une marque « Clic - Clac » est enregistrée (FR 4807060, figurative, CREATIONS HENRY JACQUES, 2021). Nom différent, secteur à vérifier.
- Aucune marque « Clic&Clap » ni « ClicClap » n'a été repérée, mais il faut le confirmer par une recherche de similitude à l'INPI dans les classes 9 et 42 (logiciels), voire 41 et 45.
- 👤 À décider : garder Clic&Clap (vérifier l'antériorité de CLICK&CLAPP et son éventuelle marque) ou changer de nom avant le lancement public.
