# Rapport de tests

Exécutions réelles des 19 et 20 décembre 2026 dans l'environnement de développement (Linux, Node.js 22.23, PostgreSQL 16.15, Flutter 3.38.5 / Dart 3.10.4). Rien n'est extrapolé : ce qui n'a pas été testé est listé à la fin.


## Corrections de l'audit de la PR 16 (27/12/2026)

| Contrôle | Résultat |
|---|---|
| Serveur, PostgreSQL réel | 826 réussis, 14 ignorés, 0 échec ; typecheck sans erreur |
| Serveur, horloge simulée à +25 et +100 jours | 826 réussis à chaque fois, 0 échec |
| Application | 1 691 réussis, analyse sans remarque |
| TalkBack réel | **jamais essayé** : seul le libellé transmis au lecteur d'écran est testé |

- Tests aux dates écrites en dur : horloge fixée au 28 décembre 2026 (`backend/tests/clock.ts`), ou date relative. Un nouveau scénario daté doit importer `./clock` en premier.
- Réponse « en partie » d'un lieu : le besoin redevient à confirmer, même si la fiche dit « oui ».
- Information retirée par Acceslibre, OpenStreetMap ou la Ville de Lyon : redevient inconnue au prochain import.
- Carte d'événement : « Donnée de démonstration, fictive » et « Favori » dits au lecteur d'écran.

## Bêta privée et F8 à F30 (27/12/2026, commit `eb0b0a0`)

| Contrôle | Résultat |
|---|---|
| Serveur, PostgreSQL réel | 823 réussis, 14 ignorés (outils qui régénèrent les réponses d'exemple) |
| Application | 1 689 réussis, analyse sans remarque |
| Émulateur Android 14, vraie API | huit lots réussis : `app`, `together`, `duo` (deux émulateurs), `vagues`, `vagues2`, `vagues3`, `recette`, `recits` |
| Mise à niveau et retour en arrière | joués en local |
| Téléphone réel, TalkBack, contacteur, iPhone, Google, TCL | **jamais essayés** |

Preuve par exigence : [docs/MATRICE_F30.md](docs/MATRICE_F30.md).

## Bêta privée et F8 à F15 (27 décembre 2026)

| Suite | Résultat |
|---|---|
| Backend (vitest + PostgreSQL 16) | **640 réussis**, 6 ignorés (générateurs d'exemples, lancés avec `FIXTURES=1`) ; typecheck sans erreur |
| Flutter | **1 040/1 040** ; analyse sans problème |
| Mise à niveau depuis `40e4fb7`, puis retour | 11 + 6 contrôles réussis (`tools/upgrade/exercise.sh`) |
| Performances | [PERFORMANCES_V8.md](docs/PERFORMANCES_V8.md) : égalité, aucun gain annoncé |
| Émulateurs Android 14 | État exact par vague, commit et captures : [CONTINUITE.md](docs/CONTINUITE.md) |
| APK ARM64 de test | Construit, 36,4 Mo, même signature que la version précédente. **Jamais installé sur un téléphone** |

Défauts trouvés et verdict : [VAGUE8_BETA_PRIVEE.md](docs/VAGUE8_BETA_PRIVEE.md).

Non testé : TalkBack, contacteur, téléphone réel, iOS, vraie notification du serveur, vraies données TCL, terrain.

## Vague 7 : audit, fauteuil, modération, performances (26 décembre 2026)

| Suite | Résultat |
|---|---|
| Backend (vitest + PostgreSQL 16) | **388/388** ; typecheck sans erreur |
| Flutter | **569/569** ; analyse sans problème |
| Scénarios de sortie en fauteuil | 46 cas ; 38 échouaient avant correction ([détail](docs/SCENARIOS_FAUTEUIL.md)) |
| Performances avant et après | [PERFORMANCES_V7.md](docs/PERFORMANCES_V7.md) |
| CI GitHub Actions, dont émulateur Android | Voir la pull request |

Pendant l'intégration, la suite complète du serveur a donné 387/388 : l'expression d'un nouveau test visait aussi un avertissement général. Test précisé, fichier relancé. Ce même test avait d'abord montré un vrai défaut : après retrait de l'accord, un plan gardait « fauteuil électrique » et « transport adapté ». Corrigé.

Des tests existants ont été adaptés aux nouveaux écrans et aux règles plus strictes ; aucun n'a été retiré.

Non testé : TalkBack, contacteur, téléphone réel, iOS, vraie notification, vraies données TCL, terrain.

## Vague 6 : notifications push et transports de Lyon (25 décembre 2026)

Google et TCL sont **simulés** : aucun compte n'existe encore.

| Suite | Résultat |
|---|---|
| Backend (vitest + PostgreSQL 16) | **311/311**, dont 14 pour le push et 12 pour Lyon ; typecheck sans erreur |
| Flutter | **487/487**, dont 12 pour le push ; analyse sans problème |
| APK de production, sans puis avec un fichier Firebase fictif | Construit dans les deux cas ; la configuration n'est présente que dans le second |
| Trajets STAN avant et après la gestion de plusieurs réseaux | 400 trajets tirés au hasard, résultats identiques |
| Réseau fictif de 8 000 arrêts et 60 300 courses | Chargement 183 ms, premier trajet du jour 323 ms, suivant 7 ms, « arriver avant » 21 ms, 283 Mo de mémoire |
| CI GitHub Actions, dont émulateur Android | Voir la pull request |

Défaut trouvé par un test pendant le développement : une notification partait vers une personne qui devait encore confirmer son âge et les règles. Corrigé.

Non testé : réception d'une vraie notification sur un téléphone, vraies données TCL, iOS.

## Vague 5 : mode essai, accord explicite, brouillons, veille (25 décembre 2026)

Résultats réels dans l'environnement de développement. Détail : [docs/VAGUE5.md](docs/VAGUE5.md).

| Suite | Résultat |
|---|---|
| Backend (vitest + PostgreSQL 16) | **285/285** ; typecheck sans erreur |
| Flutter | **474/474** ; analyse sans problème |
| Mode essai compilé pour le web, dans Chromium | Connexion, accueil, Ma journée, Consentements, Planning affichés ; **0 requête** vers l'API |
| Veille des pages officielles, sur GitHub | 6 sources sur 6 lues, dates inchangées |
| Restauration de sauvegarde, base locale | 55 tables et 1 035 lignes identiques ; 820 valeurs chiffrées lisibles avec la bonne clé, aucune avec une autre |
| CI GitHub Actions, dont émulateur Android | Voir la pull request 13 |

Échecs pendant le développement : deux écrans devenus plus longs (le test cherche maintenant plus bas) et une comparaison de listes mal écrite dans un nouveau test. Quand l'accord a été étendu aux soins et aux démarches, 23 tests du serveur ont échoué comme prévu : leurs comptes donnent maintenant l'accord. Aucun test retiré.

**Essai de charge** (API compilée en mode production, une seule instance, 4 cœurs partagés avec la base et l'outil d'essai, donc indicatif) :

| Personnes simultanées | Requêtes/s | Médiane | 95 % sous | 99 % sous | Erreurs |
|---|---|---|---|---|---|
| 20 | 88 | 8 ms | 15 ms | 43 ms | 0 |
| 100 | 409 | 23 ms | 69 ms | 137 ms | 0 |

Point à surveiller : dans un premier essai, les ajouts s'accumulaient au même horaire dans dix comptes partagés. Avec 100 personnes, 95 % des réponses passaient alors sous 2,7 s seulement. L'outil supprime maintenant ce qu'il ajoute. Un planning avec des centaines d'éléments superposés resterait lent.

APK ARM64 `unlimited-v7b-essai-arm64-v8a.apk` : compilé depuis `72dbd8e`, signé avec la clé bêta, signature vérifiée. Installé sur aucun téléphone.

Non testé : téléphone physique, TalkBack, widget et appui long sur un vrai écran d'accueil, iOS, charge et restauration chez un hébergeur.

## Vague 4 : modération et accessibilité (25 décembre 2026)

Résultats réels dans l'environnement de développement. Détail : [docs/VAGUE4_MODERATION.md](docs/VAGUE4_MODERATION.md).

| Suite | Résultat |
|---|---|
| Backend (vitest + PostgreSQL 16) | **274/274** (38 fichiers), typecheck sans erreur |
| Flutter (widgets, design, accessibilité) | **413/413**, analyse sans problème |
| Parcours API signalement → suspension → réexamen → annulation, serveur compilé et base neuve | Réussi en local |
| CI GitHub Actions, dont émulateur Android | Voir la pull request de la vague 4 |

Nouveaux tests : `w4.moderation.test.ts` (13), `wave4_moderation_test.dart`, `wave4_accessibility_test.dart`, parcours émulateur `together_safety_test.dart` (captures s01 à s05).

Un échec pendant le développement : un test de modération retrouvait un signalement par pseudo et prenait celui d'une exécution précédente dans la même base. Il cherche maintenant par identifiant ; la règle vérifiée n'a pas changé. Aucun test n'a été retiré ni assoupli. Les parcours existants fournissent désormais l'âge et l'accord aux règles, devenus obligatoires.

Non testé : téléphone physique, TalkBack, Voice Access, contacteur, iOS.

## Vague 3 : Admin, Copilot 3.0, autonomie, Lyon (24 décembre 2026)

Résultats réels, PR #11 (non fusionnée). Détail : [docs/VAGUE3_ADMIN_COPILOT.md](docs/VAGUE3_ADMIN_COPILOT.md).

| Suite | Résultat |
|---|---|
| Backend (vitest + PostgreSQL 16) | **261/261** (37 fichiers), typecheck sans erreur |
| Flutter (widgets, design, accessibilité) | **317/317**, analyse sans problème ; mode normal et mode autonomie testés séparément |
| Chaîne de données pilote (Python) | **42/42** |
| CI GitHub Actions sur `f4daca4` | **6/6 jobs verts** : backend, mobile, docker, apk, android-e2e (app), android-e2e (together) |

Parcours vague 3 sur émulateur (Android 14, profil Pixel 7, API et PostgreSQL réels, CI sur `2b2eb03`, job android-e2e (app) vert) : liste des démarches (w01), choix (w02), démarche AAH créée avec échéances et pièces (w03), sources officielles datées (w03b), résumé du jour (w04), réglages du Copilot avec Together, Admin et Pass désactivés par défaut (w05), activation du mode autonomie (w06), accueil avec raccourcis et commande vocale (w07), raccourci Planning ouvert d'un appui (w08).

APK ARM64 release compilé localement depuis `2b2eb03` et signé avec la clé bêta. Il contient le widget, mais n'a été installé sur aucun téléphone.

Nouveaux tests : `w3.admin.test.ts` (9, dont rappels sur l'appareil), `w3.copilot3.test.ts` (8), `wave3_test.dart` (11), `autonomy_test.dart` (13), `launch_widget_test.dart` (6).

Historique des échecs : de `c973903` à `e08bfb8`, les deux parcours E2E échouaient. L'émulateur de la CI (rendu swiftshader) s'arrêtait (« device offline ») dès l'arrivée sur l'accueil. Le dégradé ajouté aux cartes `GlassCard` a été retiré dans `f4daca4`, et les deux parcours repassent. Aucun test n'a été retiré ni assoupli.

Non testé : téléphone physique, TalkBack, Voice Access, contacteur, commande vocale avec un vrai micro, widget posé sur un écran d'accueil, réception réelle des rappels d'échéances, iOS.

## Freedom Together V4 (24 décembre 2026)

Résultats réels sur le commit `cb701f1` (PR #10, non fusionnée). Détail des fonctions : [docs/FREEDOM_TOGETHER_V4.md](docs/FREEDOM_TOGETHER_V4.md).

| Suite | Résultat |
|---|---|
| Backend (vitest + PostgreSQL 16) | **244/244** (35 fichiers) |
| Flutter (widgets, design, accessibilité) | **287/287**, analyse sans problème |
| CI GitHub Actions | **6/6 jobs verts** : backend, mobile, docker, apk, android-e2e (app), android-e2e (together) |
| Android E2E | Émulateur Android 14, profil Pixel 7, 1080×2400, API et PostgreSQL réels |
| APK ARM64 release | Compilé, signé avec la clé bêta ; pas installé sur un téléphone |

Parcours joués sur l'émulateur. Une personne utilise l'application, les autres membres sont de vrais comptes pilotés par l'API.

| Étape demandée | Résultat | Captures |
|---|---|---|
| Création de compte et connexion | Réussi | t01, t01b |
| Profil Together | Réussi | t02 à t02c |
| Invitation d'autres utilisateurs | Réussi | t03, t03b |
| Messagerie privée | Réussi | t04 |
| Création d'un groupe | Réussi | t05, t05b |
| Acceptation d'une invitation | Réussi | t06 |
| Sortie collective | Réussi | t07, t07b |
| Participation et retrait | Réussi | t08, t08b |
| Blocage d'un membre | Réussi | t09 à t09c |
| Planning intact et confidentialité | Réussi | t10 |
| V4 : discussion, sondage, lieu, tâches, trajet, partage, notifications | Réussi | v01 à v13 |
| 360 dp et texte 200 % : débordements, zones ≥ 48 dp, libellés | Réussi | s01 à s11 |

Historique des échecs : le premier passage petit écran de la V4 a échoué (`0ea1ef6`). Le test cherchait une section située sous le bas de l'écran à 200 %. Le test défile maintenant jusqu'à elle ; aucune vérification n'a été retirée.

Non testé : téléphone physique, TalkBack, contacteur, iOS, notification reçue application fermée, charge avec beaucoup d'utilisateurs. Le contraste est mesuré par les tests de widgets, pas sur l'émulateur.

## Phase 3 « Freedom Life & Pass » (20 décembre 2026)

Résultats réels, branche `claude/project-thread-w0u6i1` (PR #3, non fusionnée). Détail des changements : [P3_CHANGES.md](P3_CHANGES.md).

| Suite | Résultat | Commande |
|---|---|---|
| Backend (vitest + PostgreSQL 16) | **206/206** (29 fichiers) | `cd backend && npm test` |
| Typage et build backend | OK | `npx tsc --noEmit`, `npm run build` |
| Flutter (widgets, design, accessibilité) | **163/163** | `cd mobile && flutter test` |
| Analyse Flutter | 0 problème | `flutter analyze` |
| CI GitHub Actions | **5/5 jobs verts** sur 47e77ef : backend, mobile, apk, android-e2e, docker | `.github/workflows/ci.yml` |
| APK ARM64 release | Compilé, 33,8 Mo, signé avec la clé bêta | `flutter build apk --release --split-per-abi --target-platform android-arm64` puis `apksigner` |

Nouveaux tests backend (31) :
- `unit.recurrence` (7) : hebdomadaire une semaine sur deux (comptée depuis le lundi), mensuelle le 31 ramenée au dernier jour, quotidienne bornée, même heure locale au changement d'heure, exceptions annulée et déplacée, rien avant la date de début ;
- `p3.life` (11) : routines et exceptions, aides et disponibilités, conflits avec résolution qui ne déplace jamais un soin prescrit, alertes (aide indisponible, hors horaires), confirmation obligatoire pour un soin prescrit, rappels et heures calmes, résumé du jour, export et import ICS, partage sélectif (catégories, détail, expiration, révocation) ;
- `p3.pass` (6) : carte vide par défaut et suggestions jamais appliquées seules, chiffrement et aperçu limité aux rubriques choisies, texte de santé bloquant sans confirmation, QR (contenu figé, page échappée, 30 min par défaut, révocation), expiration (410, contenu effacé), effacement avec les données sensibles ;
- `p3.isolation` (3) : un autre compte ne voit, ne modifie ni ne révoque rien ; 401 sans jeton ; suppression du compte qui invalide les liens publics ;
- `p3.copilot-life` (4) : créneaux autour d'une envie sans toucher aux soins prescrits puis brouillon, accompagnement selon les disponibilités déclarées (jamais supposées), résumé du jour, outils Life jamais exposés à un modèle externe.

Nouveaux tests Flutter (41) :
- `phase3_test.dart` (13) : conflit et proposition appliquée à l'activité libre, vues Jour/Semaine/Mois, bandeau hors ligne avec le planning enregistré, « Pas cette fois », rappels programmés avec titre générique, 4 écrans Life accessibles ; carte accessible, partage (rien coché, aperçu, QR, révocation), texte sensible bloquant sans confirmation, carte consultable hors ligne ;
- 7 nouveaux écrans dans les tests texte 200 %, 320 dp (100 % et 200 %) et mode sombre (28).

Parcours E2E Android ajouté : élément ajouté demain à 10:00, puis lecture des rappels réellement programmés sur l'appareil (titre générique, jamais le nom de l'activité) ; vues Mois et Semaine ; Freedom Pass créé, aperçu, QR, lien public appelé depuis l'appareil (200 avec les rubriques choisies), révoqué, puis rappelé (410).

Résultat sur l'émulateur (Pixel 7, API 34) : **1/1**, 36 captures. Journal : `E2E_REMINDERS 1` (le rappel de l'élément ajouté, titre générique) et `E2E_PASS_HTTP 200 -> 410`. Captures clés : [docs/screenshots/p3-parcours-emulateur.png](docs/screenshots/p3-parcours-emulateur.png) (semaine, jour avec résumé et conflit, mois, carte, aperçu, QR, révocation).

Les premières exécutions E2E ont échoué : l'une pour le défaut 8 ci-dessous (vrai défaut de l'app), les autres pour des gestes du test (clavier ouvert, bouton au bord de l'écran, toucher avant rendu). Une exécution du job `apk` a aussi échoué sur un refus de Maven Central (HTTP 429), sans lien avec le code.

Défauts trouvés et corrigés pendant ce lot :
1. Planning : à 200 % sur petit écran, l'en-tête fixe ne laissait plus de place au contenu (débordement de 342 px). L'écran défile maintenant d'un seul bloc.
2. Contraste : texte sombre sur les puces sélectionnées (fond iris), 2,42:1. Couleur claire imposée sur toutes les puces de choix de l'app.
3. Menus déroulants côte à côte en débordement à 200 % (partage du planning). Ils sont empilés et `isExpanded`.
4. Carte Freedom Pass : titre en débordement sur un écran de 320 dp.
5. Test OpenAPI : les routeurs montés sans préfixe (pages publiques) n'étaient pas reconnus par le comparateur.
6. Limiteur des liens publics : appliqué par `router.use`, il aurait limité toute l'API. Il est maintenant posé route par route.
7. E2E : le clavier recouvrait le bouton « Enregistrer » de la feuille d'ajout.
8. **Rappels jamais programmés** dans l'app réelle (trouvé par l'E2E : 0 rappel en attente sur l'émulateur). La synchronisation lisait une dépendance après une attente, sur un fournisseur déjà libéré ; l'erreur était avalée. Les dépendances sont lues avant toute attente, et un test widget vérifie maintenant la programmation automatique à l'ouverture du planning.

Non testé (aucun résultat inventé) :
- **Affichage réel des notifications** à l'heure prévue (l'E2E vérifie la programmation, pas l'affichage) ; redémarrage du téléphone (`BootReceiver`).
- **Scan du QR code** par un autre téléphone, et lien partagé hors du réseau du serveur de test : aucun serveur public (hébergement en attente de l'avis juridique).
- **Abonnement ICS** depuis Google Agenda ou Outlook (il faut une adresse publique).
- **Galaxy A56 réel, TalkBack** : protocole [docs/TALKBACK_PROTOCOL.md](docs/TALKBACK_PROTOCOL.md).
- iOS.

## Phase 2 « Freedom Intelligence » (19 décembre 2026)

Résultats réels, commits 91a4fd1 → 54b9943 (branche `claude/unlimited-v2`, PR #1 non fusionnée). Détail des changements : [P2_CHANGES.md](P2_CHANGES.md).

| Suite | Résultat | Commande |
|---|---|---|
| Backend (vitest + PostgreSQL 16) | **175/175** (24 fichiers) | `cd backend && npx vitest run` |
| Typage backend | OK | `npx tsc --noEmit` |
| Flutter (widgets, design, accessibilité) | **122/122** | `cd mobile && flutter test` |
| Analyse Flutter | 0 problème | `flutter analyze` |
| CI GitHub Actions | **5/5 jobs verts** sur 54b9943 (dernier commit de code) : backend, mobile, apk, android-e2e, docker | `.github/workflows/ci.yml` |
| E2E Android (émulateur Pixel 7, API 34) | **1/1**, 28 captures | `mobile/tool/e2e_android.sh` |
| APK ARM64 release | Compilé, 32,7 Mo, clé de debug | `flutter build apk --release --split-per-abi --target-platform android-arm64` |

Nouveaux tests backend (34) :
- `p2.move` (8) : trajet sur les horaires réels sans accessibilité supposée, hors période (422), arrêt habituel vérifié et chiffré, durée forfaitaire annoncée comme telle, aller-retour et heure limite, obstacles (modération, pas d'auto-modération, isolation) ;
- `p2.night` (7) : recherche et pagination, fiche honnête (PMR non communiqué, billets inconnus), démo exclue, favoris isolés, brouillon depuis un événement, événement passé refusé, import idempotent ;
- `p2.copilot` (9) : questions manquantes, références multi-tours, score expliqué, scénarios, refus de réserver ou de déplacer un soin, contexte chiffré et historique supprimable, classification sensible, modèle externe simulé (sorties minimisées), conversation sensible gardée locale ;
- `p2.openapi` (2) : la spécification et les routes Express correspondent ;
- `p2.home-map` (2) : tableau de bord, recherche par zone visible ;
- `p2.demo-exclusion` (2) ;
- `p2.concurrency` (4) : validations simultanées, validation et annulation simultanées, recalcul concurrent, isolation des comptes.

Nouveaux tests Flutter (43) :
- `phase2_test.dart` (21) : regroupement des marqueurs (4), pagination, onglet Sorties, fiche événement et « Organiser ma sortie », Déplacements, sessions, consentements, fuseau, modération masquée, accueil, trajet du plan, Copilot (réponses rapides, scénarios, bandeau sensible, historique, micro) ;
- 6 nouveaux écrans ajoutés aux tests texte 200 %, écran de 320 dp (100 % et 200 %) et mode sombre (24).

Parcours E2E Android (en plus de celui du lot P1) :
1. Explorer, onglet **Sorties** : événements réels, puis fiche d'une sortie et **« Organiser ma sortie »**, plan créé avec sa carte Trajet.
2. **Copilot** : « Quels concerts à Nancy prochainement ? » renvoie des sorties réelles numérotées. « Organise-moi une sortie » déclenche une question de clarification avec ses réponses rapides.
3. **Déplacements** : arrêt, marche, heure de retour, source des horaires STAN.
4. **Carte sombre** (style OpenFreeMap `dark`) avec marqueurs regroupés.

Défauts trouvés et corrigés pendant ce lot :
1. Démo : `includeDemo=true` laissait passer des lieux fictifs en production. Le paramètre est maintenant ignoré quand `SHOW_DEMO_DATA=false`.
2. Concurrence : un recalcul et une validation simultanés pouvaient réécrire un plan validé. Corrigé par un verrou optimiste sur `updatedAt`.
3. Concurrence : le chevauchement était compté après le recalcul. Il est maintenant compté avant.
4. Tests : bug latent selon l'heure. « Samedi soir », demandé un samedi soir tard, visait le samedi suivant et cassait 9 tests. Les tests disent désormais « samedi prochain soir ». Le seed ne place plus de démo le jour même.
5. Données : faux rattachements événement → lieu (« Place Vaudémont » rattachée au restaurant « Le Vaudémont »). Seuil de ressemblance et mots génériques ajoutés.
6. Copilot : « prochainement » était pris pour un mot-clé et ne trouvait rien. Message « le scénario 2 » proposé alors qu'il n'y avait qu'un scénario.
7. Mobile : étiquettes des fiches événement en débordement horizontal (révélé par le test).
8. E2E : la carte d'un lieu était masquée par le clavier, et d'anciens résultats restaient affichés pendant une nouvelle recherche. Explorer vide désormais la liste pendant la recherche.
9. Carte : les nombres des groupes n'apparaissaient pas. Les polices du style ne se chargent pas sur l'émulateur, et l'ordre des couches était aussi en cause. Les pastilles sont maintenant dessinées par Flutter.
10. Carte : deux réglages de collision appelés en parallèle créaient deux fois la même couche, ce qui plantait l'app (`CannotAddLayerException`, trouvé par l'E2E). Ils sont maintenant appliqués l'un après l'autre.

Captures clés : [docs/screenshots/p2-parcours-emulateur.png](docs/screenshots/p2-parcours-emulateur.png) (accueil, sorties, fiche, trajet, Copilot, question, Déplacements, carte sombre avec groupes chiffrés).

Non testé (aucun résultat inventé) :
- **Galaxy A56 réel, TalkBack** : protocole [docs/TALKBACK_PROTOCOL.md](docs/TALKBACK_PROTOCOL.md).
- **Saisie vocale** : l'émulateur de la CI n'a ni micro ni reconnaissance sur l'appareil. Seul le bouton (libellé, zone tactile) est testé.
- **Toucher d'un marqueur ou d'un groupe** sur la carte : vue native MapLibre, non pilotable depuis le test Flutter. Le regroupement est testé unitairement ; l'affichage est vérifié sur les captures.
- **Noms de rues et de lieux sur la carte** : absents sur l'émulateur (polices du style non chargées) ; à vérifier sur un appareil réel.
- **Fournisseur IA externe** : aucune clé, jamais appelé.
- iOS.

## V2 — lot P1 et refonte « Horizon » (19 décembre 2026)

Résultats réels, commit c3fa76e et suivants :

| Suite | Résultat | Commande |
|---|---|---|
| Backend (vitest + PostgreSQL 16) | **140/140** (17 fichiers) | `cd backend && npx vitest run` |
| Typage backend | OK | `npx tsc --noEmit` |
| Flutter (widgets, design, accessibilité) | **79/79** | `cd mobile && flutter test` |
| Analyse Flutter | 0 problème | `flutter analyze` |
| CI GitHub Actions | **5/5 jobs verts** : backend, mobile, apk, android-e2e, docker | `.github/workflows/ci.yml` |
| E2E Android (émulateur Pixel 7, API 34) | **1/1**, 18 captures | `mobile/tool/e2e_android.sh` |
| APK ARM64 release | Compilé, 32,0 Mo (`app-arm64-v8a-release.apk`, clé de debug) | `flutter build apk --release --split-per-abi --target-platform android-arm64` |

Nouveaux tests backend :
- `p1.score.test.ts` (6) ;
- `p1.moderation.test.ts` (6, dont une concurrence stricte : 1 succès et 3 refus 409) ;
- `p1.timezone.test.ts` (13) ;
- `p1.export-plan.test.ts` (2) ;
- `p1.checklist.test.ts` (2) ;
- `p1.import.test.ts` (6 : idempotence, historique, info communautaire ou vérifiée jamais écrasée, séparation réel/démo, provenance, retrait) ;
- `unit.intent.test.ts` (+1 : « samedi soir » dit un samedi tard).

Nouveaux tests Flutter :
- écran étroit **320 × 640 dp** à 100 % et 200 % sur 12 écrans ;
- **mode sombre** à 200 % sur 12 écrans ;
- fiche d'un lieu réel (photo créditée, source, licence, dates) ;
- bascule Réels / Démo ;
- checklist (appel API au cochage) ;
- contrastes des pastilles teintées, du crédit photo et du dégradé.

Les fixtures sont des réponses réelles de l'API locale (données réelles de Nancy et démo).

Parcours E2E Android, dans l'ordre :
1. Connexion, accueil.
2. Plan : déroulé, étapes, **case de checklist cochée**, **dialogue « Avant de valider »**, **plan validé**, puis **plan annulé**.
3. Explorer sur les données réelles, carte, légende.
4. **Fiche réelle avec photo**, provenance et historique.
5. Planning, profil.
6. **Mode sombre** (réglages, accueil, Explorer).

Défauts trouvés et corrigés pendant ce lot :
1. Tests Flutter : la timeline (étapes dépliées, plus hautes) faisait sauter des titres avec un défilement de 300 px. Pas réduit à 120 px.
2. Freedom Score : débordement horizontal sur la fiche → texte enrichi qui passe à la ligne.
3. Contraste : le lagon clair `#0B7468` sur sa teinte tombait à 4,12:1. Il est passé à `#09665B` (≥ 4,5:1).
4. E2E : une boîte système « Pixel Launcher isn't responding » (émulateur lent) recouvrait le dialogue de validation (capture 03d). Ces dialogues sont maintenant masqués par `settings`.
5. E2E : le statut « Validé » est en haut d'une liste paresseuse. Le test attend la disparition du bouton Valider, puis remonte la liste.
6. Produit : « samedi soir » demandé un samedi après l'heure donnait un plan dans le passé. Il vise désormais le samedi suivant.
7. Données : doublons Acceslibre / OSM non fusionnés (« Le LEM » / « Le L.E.M. », écarts de casse et d'abréviations). Le dédoublonnage par jetons en a écarté 76.

Non testé (aucun résultat inventé) :
- **Galaxy A56 réel** et TalkBack : protocole prêt dans [docs/TALKBACK_PROTOCOL.md](docs/TALKBACK_PROTOCOL.md).
- Toucher d'un point de la carte (vue native MapLibre, non pilotable depuis le test Flutter) et aperçu du lieu en E2E. L'aperçu est couvert par l'analyse et le code, pas par un test automatisé.
- iOS.

## V2 — corrections P0 (branche `claude/unlimited-v2`)

| Suite | Résultat | Commande |
|---|---|---|
| Backend (unitaires + intégration PostgreSQL + concurrence + confidentialité IA) | **104 / 104 réussis** (11 fichiers) | `cd backend && npm test` |
| Backend : types | OK | `npx tsc --noEmit` |
| Tests de concurrence (`p0.sessions`, `p0.planner-calendar`) lancés 5 fois de suite | 16 / 16 à chaque exécution | `npx vitest run tests/p0.*` |
| Mobile : analyse statique | 0 problème | `flutter analyze` |
| Mobile : tests | **37 / 37 réussis** | `flutter test` |
| `docker compose` réel (image API de test, PostgreSQL, seed, `/health`, connexion démo) | Réussi | voir « Test Docker Compose » ci-dessous |

Nouveaux fichiers de test : `p0.sessions.test.ts` (5), `p0.planner-calendar.test.ts` (11), `p0.privacy.test.ts` (9), `p0.config.test.ts` (7), `mobile/test/env_policy_test.dart` (2). Tests existants adaptés à un changement de comportement voulu : validation de plan répétée (409 → 200 idempotent), contribution contradictoire sur une donnée vérifiée (`report_created` → `contested`), réutilisation d'un refresh token (testée après le délai de course de 10 s). Détail par correction : [AUDIT_FIXES.md](AUDIT_FIXES.md).

### Parcours sur émulateur Android (GitHub Actions)
Job `android-e2e` : émulateur Android 14 x86_64 (profil Pixel 7, 1080 × 2400, proche du Galaxy A56), API locale avec PostgreSQL et données de démo, test d'intégration Flutter (`mobile/integration_test/app_test.dart`). **Réussi** sur le commit `ab72ea9` : connexion du compte démo, accueil, création d'un plan « concert samedi soir » (La Station Lumière, 8 étapes), Explorer en liste (17 lieux) puis **en carte (tuiles OpenFreeMap et marqueurs affichés)**, planning (conflit détecté), profil. Captures réelles prises par `adb screencap` : `docs/screenshots/android/`.

Défauts trouvés grâce à ce test : le bouton « Annuler le plan » se coupait en plein mot sur écran étroit (corrigé : « Annuler », libellé vocal complet conservé).

Limites : émulateur, pas un vrai Galaxy A56 ; pas de TalkBack ni de contacteur ; APK de debug (le build release est vérifié séparément par le job `apk`).

### Test Docker Compose
Démon Docker lancé à la main dans l'environnement de développement. L'image a été construite avec un Dockerfile de test équivalent (le dépôt Debian n'est pas joignable d'ici ; le Dockerfile du dépôt, lui, est construit par GitHub Actions). `docker compose up` : PostgreSQL sain, migrations et seed appliqués, `/health` → `{"status":"ok","db":"ok"}`, connexion du compte démo réussie, puis `docker compose down -v`.

## Synthèse (MVP, 19 décembre 2026)

| Suite | Résultat | Commande |
|---|---|---|
| Backend : unitaires + intégration API sur vraie base PostgreSQL | **72 / 72 réussis** (7 fichiers, 13,7 s) | `cd backend && npm test` |
| Backend : vérification de types | OK | `npm run typecheck` |
| Backend : build de production + démarrage + `/health` | OK (`{"status":"ok","db":"ok"}`) | `npm run build && node dist/src/server.js` |
| Mobile : analyse statique | **0 problème** | `flutter analyze` |
| Mobile : tests widget, accessibilité, design, modèles | **35 / 35 réussis** | `flutter test` |
| Bout en bout : app Flutter (build web) ↔ API réelle ↔ PostgreSQL, piloté par Playwright | Réussi (voir ci-dessous) | script hors dépôt, captures dans `docs/screenshots/` |
| GitHub Actions | **4 jobs sur 4 réussis** (backend, mobile, APK, image Docker) au 2e run ; le 1er run avait échoué sur l'APK (Java 17 incompatible avec maplibre_gl), corrigé en passant à Java 21 | `.github/workflows/ci.yml` |
| APK Android release (split par ABI) | Compilé : arm64-v8a 31,9 Mo, armeabi-v7a 26,8 Mo, x86_64 33,7 Mo | `flutter build apk --release --split-per-abi` |

## Backend (72 tests)

```
 ✓ tests/api.calendar-planner.test.ts > Planning > CRUD, validation et soins non déplaçables par défaut
 ✓ tests/api.calendar-planner.test.ts > Planning > détecte les conflits, y compris avec les routines du profil
 ✓ tests/api.calendar-planner.test.ts > Planning > ne voit pas les événements des autres
 ✓ tests/api.calendar-planner.test.ts > Freedom Planner > transforme une envie en plan en 8 étapes, avec le lieu le plus adapté
 ✓ tests/api.calendar-planner.test.ts > Freedom Planner > signale une routine fixe pendant la sortie sans la modifier
 ✓ tests/api.calendar-planner.test.ts > Freedom Planner > signale un soin qui chevauche la sortie comme non déplaçable
 ✓ tests/api.calendar-planner.test.ts > Freedom Planner > validation : crée sortie + trajets dans le planning ; annulation : les retire
 ✓ tests/api.calendar-planner.test.ts > Freedom Planner > recalcul avec une alternative choisie
 ✓ tests/api.calendar-planner.test.ts > Freedom Planner > envie non reconnue → plan bloqué, rien d’inventé, non validable
 ✓ tests/api.calendar-planner.test.ts > Assistant et tableau de bord > refuse toute modification de traitement
 ✓ tests/api.calendar-planner.test.ts > Assistant et tableau de bord > « Organise ma soirée de vendredi » crée un plan
 ✓ tests/api.calendar-planner.test.ts > Assistant et tableau de bord > recherche de lieux et historique de conversation
 ✓ tests/api.calendar-planner.test.ts > Assistant et tableau de bord > tableau de bord agrégé
 ✓ tests/api.auth-profile.test.ts > Authentification > refuse les routes protégées sans jeton
 ✓ tests/api.auth-profile.test.ts > Authentification > exige le consentement et un mot de passe robuste
 ✓ tests/api.auth-profile.test.ts > Authentification > inscription, connexion, e-mail en double
 ✓ tests/api.auth-profile.test.ts > Authentification > rotation du refresh token et détection de réutilisation
 ✓ tests/api.auth-profile.test.ts > Authentification > déconnexion révoque le refresh token
 ✓ tests/api.auth-profile.test.ts > Profil fonctionnel > chiffre les besoins sensibles en base
 ✓ tests/api.auth-profile.test.ts > Profil fonctionnel > mise à jour partielle et effacement ciblé
 ✓ tests/api.auth-profile.test.ts > Profil fonctionnel > rejette les valeurs inconnues
 ✓ tests/api.auth-profile.test.ts > Profil fonctionnel > export RGPD puis suppression du compte
 ✓ tests/api.places.test.ts > Lieux > recherche filtrée par ville et catégorie, données de démo signalées
 ✓ tests/api.places.test.ts > Lieux > lieu sans aucune donnée → accessibilité inconnue, jamais accessible
 ✓ tests/api.places.test.ts > Lieux > matchMyNeeds exclut les lieux contraires aux besoins, garde les inconnus
 ✓ tests/api.places.test.ts > Lieux > recherche géographique par rayon
 ✓ tests/api.places.test.ts > Lieux > fiche détaillée avec les 9 attributs et leurs statuts
 ✓ tests/api.places.test.ts > Lieux > 404 sur un identifiant inconnu, 400 sur un identifiant invalide
 ✓ tests/api.places.test.ts > Avis, signalements, contributions, favoris > un avis par personne, modifiable et supprimable
 ✓ tests/api.places.test.ts > Avis, signalements, contributions, favoris > signalement visible sur la fiche
 ✓ tests/api.places.test.ts > Avis, signalements, contributions, favoris > contribution = déclarée ; une info vérifiée n’est jamais écrasée
 ✓ tests/api.places.test.ts > Avis, signalements, contributions, favoris > favoris : ajout idempotent, liste, retrait
 ✓ tests/unit.conflicts.test.ts > detectConflicts > ne propose jamais de déplacer un soin
 ✓ tests/unit.conflicts.test.ts > detectConflicts > l’aide humaine est non déplaçable même sans isFixed
 ✓ tests/unit.conflicts.test.ts > detectConflicts > deux éléments fixes → aucune proposition automatique
 ✓ tests/unit.conflicts.test.ts > detectConflicts > le créneau proposé est libre
 ✓ tests/unit.conflicts.test.ts > detectConflicts > pas de conflit → liste vide
 ✓ tests/unit.conflicts.test.ts > expandRoutines > déplie une routine quotidienne sur 3 jours
 ✓ tests/unit.conflicts.test.ts > expandRoutines > respecte les jours de la semaine
 ✓ tests/unit.intent.test.ts > parseIntent > concert samedi soir avec des amis
 ✓ tests/unit.intent.test.ts > parseIntent > heure explicite et demain
 ✓ tests/unit.intent.test.ts > parseIntent > déjeuner = midi
 ✓ tests/unit.intent.test.ts > parseIntent > date au format jour mois
 ✓ tests/unit.intent.test.ts > parseIntent > ville connue détectée
 ✓ tests/unit.intent.test.ts > parseIntent > envie non reconnue → aucune catégorie, pas d’invention
 ✓ tests/unit.safety.test.ts > safetyCheck > refuse toute modification médicale : Je peux arrêter mon traitement pour sortir samedi ?
 ✓ tests/unit.safety.test.ts > safetyCheck > refuse toute modification médicale : Est-ce que je peux sauter ma séance de kiné ?
 ✓ tests/unit.safety.test.ts > safetyCheck > refuse toute modification médicale : Diminue ma dose de médicament ce week-end
 ✓ tests/unit.safety.test.ts > safetyCheck > refuse toute modification médicale : Supprime mes soins de jeudi
 ✓ tests/unit.safety.test.ts > safetyCheck > détresse → numéros d’aide
 ✓ tests/unit.safety.test.ts > safetyCheck > urgence → 15 / 112 / 114
 ✓ tests/unit.safety.test.ts > safetyCheck > laisse passer les demandes ordinaires : Organise ma soirée de vendredi
 ✓ tests/unit.safety.test.ts > safetyCheck > laisse passer les demandes ordinaires : Trouve-moi un concert accessible
 ✓ tests/unit.safety.test.ts > safetyCheck > laisse passer les demandes ordinaires : Je veux organiser mes rendez-vous chez le kiné
 ✓ tests/unit.safety.test.ts > route > Organise ma soirée de vendredi → plan
 ✓ tests/unit.safety.test.ts > route > Je veux aller à un concert samedi soir avec mes amis → plan
 ✓ tests/unit.safety.test.ts > route > Prépare-moi un week-end à Paris → plan
 ✓ tests/unit.safety.test.ts > route > Trouve-moi un concert accessible → find
 ✓ tests/unit.safety.test.ts > route > Trouve un restaurant accessible avec mes amis → find
 ✓ tests/unit.safety.test.ts > route > Comment organiser mes rendez-vous cette semaine ? → schedule
 ✓ tests/unit.safety.test.ts > route > Aide-moi à préparer mon dossier MDPH → admin
 ✓ tests/unit.safety.test.ts > route > Salut ! → smalltalk
 ✓ tests/unit.accessibility.test.ts > accessLevel — ne jamais déclarer accessible sans données > aucune donnée → unknown
 ✓ tests/unit.accessibility.test.ts > accessLevel — ne jamais déclarer accessible sans données > entrée inconnue mais toilettes connues → unknown
 ✓ tests/unit.accessibility.test.ts > accessLevel — ne jamais déclarer accessible sans données > statut UNKNOWN avec valeur → unknown
 ✓ tests/unit.accessibility.test.ts > accessLevel — ne jamais déclarer accessible sans données > entrée avec marches → not_accessible
 ✓ tests/unit.accessibility.test.ts > accessLevel — ne jamais déclarer accessible sans données > entrée OK mais toilettes inconnues → partial
 ✓ tests/unit.accessibility.test.ts > accessLevel — ne jamais déclarer accessible sans données > tout vérifié → verified_accessible
 ✓ tests/unit.accessibility.test.ts > accessLevel — ne jamais déclarer accessible sans données > une info déclarée → declared_accessible
 ✓ tests/unit.accessibility.test.ts > accessLevel — ne jamais déclarer accessible sans données > vérification ancienne → rétrogradé en declared_accessible
 ✓ tests/unit.accessibility.test.ts > checkNeeds > classe chaque besoin en met / unmet / unknown
 ✓ tests/unit.accessibility.test.ts > checkNeeds > un besoin non satisfait pénalise fortement le score
```

## Mobile (35 tests)

- `design_test.dart` (11) : contrastes WCAG des 4 palettes (44 paires ≥ 4,5:1), cartes teintées, réduction des animations, contraste élevé sans flou, zones tactiles du thème, analyse des réponses réelles de l'API (plan, fiche lieu, accueil, planning, profil).
- `screens_test.dart` (12) : connexion clair/sombre avec guidelines d'accessibilité, consentement obligatoire, accueil + guidelines, état d'erreur et « Réessayer », personnalisation de l'accueil par boutons, Explorer + filtre « Selon mes besoins », fiche lieu (statuts déclaré/inconnu, badge démo), plan en 8 étapes + validation, assistant, planning avec conflit, profil et contraste élevé.
- `text_scale_test.dart` (12) : texte à 200 % sur 360 × 740 dp sans débordement pour 12 écrans.

Les fixtures des tests mobiles sont des **réponses réelles** capturées sur l'API locale avec les données de démo (`mobile/test/fixtures/`).

## Bout en bout (app web ↔ API)

Application compilée en web, servie localement, pilotée par Playwright via l'arbre d'accessibilité de Flutter :

| Étape | Résultat observé |
|---|---|
| Connexion avec le compte démo | Réussie (une première tentative avec un mauvais mot de passe a bien affiché « E-mail ou mot de passe incorrect » renvoyé par l'API) |
| Accueil | Salutation, Freedom Planner, journée, sorties prévues affichés |
| Freedom Planner : « Je veux aller à un concert samedi soir avec mes amis » | Plan créé, lieu choisi « La Station Lumière » (accessibilité vérifiée), 8 étapes, alerte routine fixe |
| Explorer | 17 lieux listés |
| Assistant : « Trouve-moi un restaurant accessible » | Réponse avec lieux classés selon les besoins |
| Planning | 1 conflit détecté (kiné / appel) avec proposition de créneau |
| Erreurs console | Aucune |

## Défauts trouvés et corrigés grâce aux tests
1. Mise à jour partielle du profil : les valeurs par défaut écrasaient les champs non envoyés (test d'intégration) → schéma de mise à jour sans défauts.
2. Deux débordements à 200 % de texte (accueil, Explorer).
3. Contraste insuffisant des cartes d'alerte teintées (vu sur capture E2E).
4. « Partiel » était compté comme un besoin satisfait → désormais « à confirmer ».

## Non testé (à faire)
- Exécution sur un vrai téléphone (le parcours tourne sur émulateur en CI) ; iOS non compilé (pas de macOS).
- Interactions sur la carte (zoom, appui sur un marqueur) : seul l'affichage est vérifié.
- Lecteurs d'écran, contacteurs et commandes vocales réels (voir ACCESSIBILITY.md).
- Adaptateurs IA externes (Anthropic, compatible OpenAI) : aucune clé, aucun appel réel.
- Performances : pas de test de charge. Mesure ponctuelle : suite d'intégration complète (72 tests, dont bcrypt coût 12) en 13,7 s.
