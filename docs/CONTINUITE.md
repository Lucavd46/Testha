# Reprise du travail : feuille de route F8 à F30

Source : [`UNLIMITED-Claude-Code-V8-V30.md`](../UNLIMITED-Claude-Code-V8-V30.md). Les vagues de ce fichier sont notées **F8 à F30**, pour ne pas les confondre avec la « vague 8 » du dépôt (bêta privée, `VAGUE8_BETA_PRIVEE.md`).

- Commit de départ : `40e4fb7`. Branche : `claude/project-thread-vxtn9h`, PR #16. Ni fusion, ni mise en ligne, ni dépense sans l'accord de luca.
- Statuts : **développé**, **testé automatiquement**, **testé sur émulateur** (GitHub, Android 14), **testé sur appareil physique**, **bloqué**.

## Prochaine action exacte

F20 : relire le prompt 20 du fichier. Lire d'abord dans la CI du commit qui ajoute F19 la suite `vagues2` (parcours `trips_test.dart`, captures f1901 à f1910) et la vidéo de `duo`.

## Avancement

| Vague | Objet | Développé | Automatique | Émulateur | Reste |
|---|---|---|---|---|---|
| F8 | Vérifier ma sortie, porte à porte | oui | `f8.outing-check.test.ts` (18), `f8_outing_check_test.dart` (9), audit d'écran | **réussi** sur Android 14 (commit 74e096d, suite `vagues`, captures f801 à f807) | téléphone réel ; données TCL absentes |
| F9 | Que demander au lieu, notes privées | oui | `f9.venue-answers.test.ts` (11), `f9_venue_questions_test.dart` (5), audit d'écran | **réussi** sur Android 14 (commit 590a63c, suite `vagues`, captures f901 à f907) | téléphone réel |
| F10 | En sortie : étapes, imprévu, retour à l'ancien déroulé | oui | `f10.outing-session.test.ts` (11), `f10_outing_session_test.dart`, audit d'écran | **réussi** sur Android 14 (commit 590a63c, suite `vagues`, captures f1001 à f1008) | téléphone réel ; vrais horaires en direct absents |
| F11 | Sortie à plusieurs : créneaux, codes, rendez-vous | oui | `f11.group-meets.test.ts` (10), matrice de sécurité Together, `f11_group_meets_test.dart` (26), audit d'écran | **réussi** sur Android 14 (commit e672734, suite `vagues`, captures f1101 à f1108) | téléphone réel ; vrai groupe |
| F12 | Idées de sortie, budget, filtres qui bloquent | oui | `f12.ideas.test.ts` (17), `f12_ideas_test.dart` (26), audit d'écran | **réussi** sur Android 14 (commit e672734, suite `vagues`, captures f1201 à f1207) | horaires d'ouverture à réimporter ; téléphone réel |
| F13 | Copilot qui modifie le plan avec précision | oui | `f13.plan-edit.test.ts` (53), `f13_plan_edit_test.dart` (36), audit d'écran | **réussi** sur Android 14 (commit bf17c9a, suite `vagues`, captures f1301 à f1307) | téléphone réel |
| F14 | Retours de terrain et sorties réutilisables | oui | `f14.field-reports.test.ts` (32), `f14_field_reports_test.dart` (42), audit d'écran | **réussi** sur Android 14 (commit 65ac453, suite `vagues`, captures f1401 à f1407) | téléphone réel |
| F15 | Point de contrôle, bêta privée | oui | suites complètes serveur et app, `tools/upgrade` (mise à niveau et retour arrière) | suites `app`, `together`, `duo` **réussies** (commit bf17c9a) ; soirée complète `recette` **réussie** en deux parties, arrêt forcé compris (commit d957b8e, captures r101 à r108 et r201 à r207) | téléphone réel, décisions de luca |
| F16 | Aide humaine : besoin, série, exceptions, réponses | oui | `f16.help.test.ts` (17), matrice de sécurité, `f16_help_test.dart` (30), audit d'écran | **réussi** sur Android 14 (commit 65ac453, suite `vagues2`, captures f1601 à f1609). Un seul émulateur, deux comptes l'un après l'autre | téléphone réel ; vraies personnes aidantes |
| F17 | Créneau commun à partir des heures libres | oui | `f17.common-slot.test.ts` (14), matrice de sécurité, `f17_common_slot_test.dart` (39), audit d'écran | **réussi** sur Android 14 (commit d957b8e, suite `vagues2`, captures f1701 à f1707). Un écran, deux autres comptes par l'API | téléphone réel ; vrai groupe |
| F18 | « J'ai 2 heures » : temps limité, hypothèses, déblocages | oui | `f18.spontaneous.test.ts` (14), `f18_spontaneous_test.dart` (28), audit d'écran | **réussi** sur Android 14 (commit d957b8e, suite `vagues2`, captures f1801 à f1807) | téléphone réel ; vrais horaires d'ouverture et vrais trajets à Lyon |
| F19 | Voyage de plusieurs jours, dossier hors ligne | oui | `f19.trips.test.ts` (14), `f19_trips_test.dart` (66), audit d'écran | parcours `trips_test.dart` (suite `vagues2`), répété sans émulateur et sans la partie mode avion, à lire dans la CI | téléphone réel ; vrais billets ; horaires de train non connectés |

## F8 : ce qui existait, ce qui a été ajouté

- **Existait** : trajet aller et retour entre l'arrêt habituel et le lieu (GTFS), heure limite du profil, constats, solutions de repli.
- **Manquait** : temps entre l'arrêt et chez soi, marge souhaitée, heure de sortie, heure limite d'arrivée, dernière heure pour quitter le lieu, retour trop tardif simplement supprimé sans dire de combien.
- **Ajouté** : `planner/doorToDoor.ts` (chronologie), `planner/outingCheck.ts` (propositions et refus), réglages gardés dans `adjustments.door` du plan. Aucune migration : le contenu d'un plan est déjà un JSON chiffré.
- **Un seul calcul** : chaque proposition est un plan complet du Planner. L'app n'additionne rien, elle affiche.
- **Règles** : `null` est inconnu, 0 est une réponse. Un trajet non calculé n'est jamais présenté comme un bus. Une proposition refusée ne peut pas être gardée. Un plan validé ne change qu'à la validation du nouveau brouillon.
- **Retour arrière** : un plan sans `door` s'affiche comme avant ; une version plus ancienne ignore ce champ.
- **Fixtures communes** serveur et app : `FIXTURES=1 npx vitest run tests/f8.outing-check.test.ts`.

## F9 : ce qui existait, ce qui a été ajouté

- **Existait** : constats « vérifié / incertain / manquant / obstacle » avec leur source, bouton pour appeler, contributions publiques.
- **Ajouté** : table `VenueAnswer` (chiffrée, privée, effacée au retrait de l'accord, présente dans l'export), `planner/answers.ts` (validité et contradictions), `planner/questions.ts` (trois questions, texte neutre, contact officiel), besoin « marche maximale » (`maxStepCm`).
- **Règles** : une note lève un doute mais n'est jamais « vérifiée ». Elle ne vaut que pour son jour, ou jusqu'à sa date de fin (548 jours au plus). Deux réponses opposées laissent le point ouvert. Une autre entrée ne compte que si elle répond seule à tous les besoins d'accès. Une demande de place PMR n'est jamais une confirmation. Un brouillon est recalculé tout de suite ; un plan validé n'est pas réécrit, ses constats sont relus.
- **Retour arrière** : supprimer la table suffit, aucun plan n'en dépend.

## F10 : ce qui existait, ce qui a été ajouté

- **Existait** : solutions de repli avant le départ, rappels de l'app.
- **Ajouté** : `modules/outing/` (sortie en cours, étapes, recalcul depuis l'étape en cours, versions), tables `OutingSession` et `OutingRevision` (chiffrées, effacées au retrait de l'accord, présentes dans l'export), écran « En sortie » lisible hors ligne.
- **Règles** : une seule sortie en cours par personne. Un imprévu produit une proposition, jamais un changement : la personne compare puis choisit. L'ancien déroulé se reprend seulement s'il est encore possible. Aucun message n'est envoyé à un proche, aucune position n'est lue.
- **Retour arrière** : supprimer les deux tables suffit, les plans n'en dépendent pas.

## F11 : ce qui existait, ce qui a été ajouté

- **Existait** : groupes, sondages, sorties, participation, tâches, covoiturage.
- **Ajouté** : `together/meets.ts` et `meetView.ts` (créneaux, réponses, choix), `together/links.ts` (codes d'invitation), rôle « lecture seule », rendez-vous public, « venez-vous toujours ? » après un changement, tâche à réattribuer après un retrait.
- **Règles** : une majorité ne lève jamais une incompatibilité. Le silence n'est pas un accord. Aucune raison n'est demandée ni acceptée par le serveur. « Est-ce possible pour moi ? » n'est vu que par la personne et n'est jamais enregistré. Un code refusé ne dit pas pourquoi. Les tâches se prennent une fois la date choisie.
- **Limite dite à l'écran** : ce qui a déjà été lu ou copié hors ligne ne peut pas être effacé à distance.
- **Mode essai** : aucun créneau ni code inventé, les listes sont vides.
- **Retour arrière** : supprimer les tables `TogetherMeet*` et `TogetherGroupLink` ; les colonnes ajoutées ont une valeur par défaut.

## F12 : ce qui existait, ce qui a été ajouté

- **Existait** : recherche de lieux et d'événements, « Vérifier ma sortie », favoris, carte, disponibilités des aides.
- **Ajouté** : `modules/ideas/` (`search.ts` recherche et classement, `budget.ts` centimes, `hours.ts` horaires OpenStreetMap, `notes.ts` prix, idées écartées, réglages), table `IdeaNote` (chiffrée, exportée), colonne `Place.openingHours`, écrans `/ideas`, `/ideas/settings`, `/ideas/dismissed`, entrées dans l'accueil et dans Explorer.
- **Un seul calcul** : chaque idée passe par `checkOuting`. L'app n'additionne aucun montant.
- **Règles** : un prix inconnu n'est jamais zéro. Un tarif publié n'est repris que s'il donne un seul montant. Une idée bloquée est écartée et comptée par filtre ; l'assouplissement est un choix de la personne, pour cette recherche seulement. L'accessibilité, les soins et les engagements ne s'assouplissent pas ici. Les données fictives sont dans une liste à part. Horaires non compris ou jour férié : inconnu.
- **À savoir** : les fichiers de données actuels ne contiennent pas les horaires d'ouverture. L'import et `build_snapshot.py` les acceptent ; d'ici une nouvelle extraction, l'app dit « horaires inconnus ».
- **Retour arrière** : supprimer la table `IdeaNote` et la colonne `openingHours`.

## F13 : ce qui existait, ce qui a été ajouté

- **Existait** : Copilot local qui changeait directement un brouillon, et qui perdait au passage la solution de repli choisie.
- **Ajouté** : `planner/edit/` (opérations typées, phrases comprises, aperçu avant et après), table `PlanEdit` (chiffrée, exportée, effacée au retrait de l'accord et après 30 jours), colonne `Plan.locks`, écran `/plans/:id/edit`, bouton « Modifier ce plan », même aperçu dans le Copilot.
- **Règles** : rien ne change avant « Appliquer ». Une demande ambiguë donne une question, jamais une supposition. Le lieu gardé ne bouge pas. Un plan modifié ailleurs entre-temps doit être relu. Appliquer deux fois ne fait qu'un changement. Aucun service d'IA externe n'est appelé.
- **Mode essai** : modification refusée avec une explication, car rien n'y est recalculé.
- **Retour arrière** : supprimer la table `PlanEdit` et la colonne `locks`.

## F14 : ce qui existait, ce qui a été ajouté

- **Existait** : signalement d'un lieu ou d'un arrêt, modération, suivi « Mes signalements ».
- **Ajouté** : bilan privé (`outing/reviews.ts`), marge personnelle, « Refaire cette sortie » et modèles (`outing/templates.ts`), aperçu avant publication (`lib/redact.ts`, `places/reports.ts`), endroit, jour observé, fin prévue, avis contraires, contestation d'un refus. Tables `OutingReview`, `OutingSettings`, `OutingTemplate` (bilans et modèles chiffrés, tout est exporté) et `ReportDenial`. Écrans `/plans/:id/bilan`, `/bilans`, `/plans/:id/refaire`, `/modeles`, `/places/:id/signaler`.
- **Règles** : un bilan n'est jamais publié. Un signalement montre exactement ce qui sera visible, et ce qui a été retiré. Deux avis opposés donnent « à vérifier », jamais une moyenne. Aucun nom d'auteur. Un refus contesté est relu par une autre personne de la modération. La marge demande un accord, trois réponses, puis un appui. Refaire ne reprend ni date, ni réservation, ni vote.
- **Limite** : le retrait automatique (adresse, téléphone, heure, habitude) suit des règles simples et peut laisser passer une tournure ; c'est pour cela que la personne relit avant de publier.
- **Mode essai** : bilans et modèles refusés avec une explication.
- **Retour arrière** : supprimer les quatre tables ; les colonnes ajoutées à `Report` et `ObstacleReport` sont facultatives ou ont une valeur par défaut.

## F15 : point de contrôle

- Verdict et ce qui manque : `VAGUE8_BETA_PRIVEE.md`. Guides des testeurs et de la modération, liste de lancement, mesures : liens dans ce document.
- `tools/upgrade` rejoue la mise à niveau d'une base ancienne et vérifie que les données restent lisibles, puis le retour arrière.

## F16 : ce qui existait, ce qui a été ajouté

- **Existait** : aides et disponibilités du planning, tâches de groupe, liste des personnes qui aident.
- **Ajouté** : `modules/help/` (`coverage.ts` créneaux et état, `service.ts`, `routes.ts`), tables `HelpNeed` (titre et note chiffrés), `HelpDay` (exception d'une seule date) et `HelpAsk` (une demande à une personne), écrans `/life/help` et `/help/:id`, aide affichée dans le planning, « Prévoir une aide » depuis un plan.
- **Règles** : enregistrer un besoin ne contacte personne. Une demande part après un aperçu, à une personne à la fois choisie par l'utilisateur. Un créneau sans accord reste « à couvrir », jamais supposé couvert. Changer une date ne change pas la série ; l'accord donné pour l'ancienne heure ne vaut pas pour la nouvelle. Aucune raison demandée. Une seule personne peut être retenue par place : verrou et index unique, la seconde lit « quelqu'un d'autre a déjà accepté ». Accès retiré : ancien lien introuvable. La note privée n'est jamais envoyée. Une routine de soins n'est jamais modifiée.
- **Limite** : ce qui a déjà été lu par la personne ne peut pas être effacé de sa mémoire ni d'une copie d'écran.
- **Mode essai** : liste vide, demandes refusées avec une explication.
- **Retour arrière** : supprimer les trois tables ; rien d'autre n'en dépend.

## F17 : ce qui existait, ce qui a été ajouté

- **Existait** : F11, où l'organisateur propose des créneaux et chacun dit oui ou non.
- **Ajouté** : le sens inverse. `together/consultCalc.ts` (calcul pur), `together/consults.ts` (routes), tables `TogetherConsult` et `TogetherConsultAnswer` (plages chiffrées, exportées pour leur auteur, effacées dès que la consultation se termine ou que sa période est passée). Écrans « Quand sortir ? », comparaison, « Mes heures libres ».
- **Règles** : le groupe lit au plus trois créneaux communs et des totaux. Personne ne lit les plages, la limite de trajet, un événement ou une raison ; le serveur refuse tout champ en plus. L'organisateur voit qui a répondu, pas quand. Une personne indispensable qui ne peut pas bloque le créneau ; une personne facultative est comptée à part. Une réponse absente, ou hors de ses dates, reste attendue. Les réponses sont relues dans la transaction qui crée la sortie ; si elles ont changé, rien n'est créé et une nouvelle consultation est proposée. La limite de trajet est retirée avant et après chaque plage.
- **Planning** : les heures libres sont calculées sur l'appareil à partir du planning UNLIMITED, puis relues avant l'envoi. Le calendrier du téléphone n'est pas lu, aucune permission n'est demandée.
- **Heures** : chacun écrit et lit dans le fuseau de son profil. Les nuits de changement d'heure comptent leur durée réelle.
- **Limite** : un créneau commun laisse deviner une partie des disponibilités dans un petit groupe ; c'est écrit à l'écran.
- **Mode essai** : liste vide.
- **Retour arrière** : supprimer les deux tables.

## F18 : ce qui existait, ce qui a été ajouté

- **Existait** : F12 « J'ai du temps maintenant », qui cherche jusqu'au prochain engagement, et F8, qui calcule un trajet porte à porte.
- **Ajouté** : `ideas/spontaneous.ts` (`POST /ideas/spontaneous`, lecture seule), écran `/ideas/time`, raccourci d'accueil dont la durée se règle ou se masque (`quickMinutes`, dans les réglages d'idées déjà chiffrés). Aucune migration.
- **Porte à porte étendu** : `adjustments.door` accepte un retour de durée différente, une préparation propre à la sortie, un départ et un retour choisis à la main (arrêt ou nom). Absent veut dire « comme d'habitude », `null` veut dire « inconnu ». F10 (sortie en cours) en tient compte pour le retour.
- **Règles** : seul l'aller est demandé quand il manque. Un retour inconnu met la sortie dans une liste à part, sans heure de départ. Chaque durée dit d'où elle vient (vous, profil, dernière sortie, supposée, horaires publiés). Les changements proposés sont recalculés un par un ; aucun n'est annoncé s'il ne débloque rien. L'accès et les soins ne se débloquent jamais. Aucune position n'est lue ni acceptée par la route.
- **Copilot** : « dans 2 heures » part de maintenant (il était compris comme 2 h du matin) ; « j'ai deux heures » est une durée.
- **Limites** : sans arrêt choisi, la même durée d'aller vaut pour tous les lieux, puisque c'est la personne qui la donne. La durée d'un événement non publiée est une durée habituelle, et c'est dit.
- **Mode essai** : refusé avec une explication, car tout dépend de l'heure.
- **Test corrigé** : F11 cherchait « 83 » jusque dans les identifiants et les millisecondes, et échouait au hasard. Il lit maintenant tout le reste de la réponse.
- **Retour arrière** : retirer la route et l'écran ; les réglages en plus dans un plan sont ignorés par l'ancienne version.

## F19 : ce qui existait, ce qui a été ajouté

- **Existait** : un plan d'hôtel avec un nombre de nuits, sans lien entre les jours ; un cache chiffré pour le planning et le Pass.
- **Ajouté** : `backend/src/modules/trips/` (calcul pur dans `calc.ts`), tables `Trip` et `TripDocument` (migration additive, titre, contenu, noms et fichiers chiffrés), écrans `/trips…` ouverts depuis « Préparer une sortie » ou depuis un plan. Pas de nouvel onglet.
- **Règles** : tout changement passe par un aperçu ; un nouveau blocage n'est enregistré qu'après lecture (`acknowledge`). Un billet garde ses heures d'origine quand le plan s'en écarte. Seuls les trajets dont une extrémité a changé sont recalculés, et l'écran dit combien. Une durée inconnue reste inconnue. Une étape fixe ne change pas de jour. Le planning n'est rempli que si la personne le choisit, et rien d'autre n'y est déplacé.
- **Dossier** : la copie sur le téléphone est volontaire, chiffrée fichier par fichier (AES-256-GCM, clé dans le stockage sécurisé, `core/offline/private_files.dart`), effacée à la déconnexion, au retrait de l'accord et quand le voyage a été supprimé ailleurs. Références masquées jusqu'à l'appui.
- **Billets** : PDF, PNG ou JPEG vérifiés sur leurs premiers octets, 2 Mo, 8 par voyage, choisis un par un. Un PDF s'ouvre dans une autre application, et c'est dit avant.
- **Résumé** : texte à part, sans référence, note ni pièce ; adresses, contacts et aides seulement si demandés.
- **Aides** : même accord que les besoins ; le retrait les efface du voyage, de ses pièces et du planning.
- **Corrigé au passage** : sur un téléphone réglé en 12 h, la saisie d'une heure de l'après-midi était refusée partout dans l'app ; l'accord manquant pour les idées ne menait pas à l'écran prévu.
- **Limites** : aucun horaire de train n'est vérifié ; les heures viennent de la personne. Seul le trajet entre deux lieux d'un réseau connu, venus de plans, est calculé.
- **Mode essai** : création refusée avec une explication.
- **Retour arrière** : retirer les routes et écrans ; les deux tables peuvent rester.

## Défauts trouvés sur l'émulateur (commit 65ac453)

- `recette`, seconde partie : le test lisait la largeur de l'écran avant qu'Android ne donne une taille à la fenêtre (0 au lieu de 360). Le test lit maintenant cette largeur une fois l'écran affiché. Rien à corriger dans l'app.

## Défauts trouvés sur l'émulateur (commit bf17c9a)

- F14, dernière étape : même cause que F13, le clavier Android a remis l'ancien texte. Tous les parcours concernés passent par `typeIn` (`integration_test/support.dart`), qui relit le champ. Rien à corriger dans l'app.
- `recette` : activité Android recréée juste après le passage en thème sombre ; le script attend maintenant avant de lancer l'app.

## Défauts trouvés sur l'émulateur (commit cdd5799)

- Parcours `app`, `together` et `duo` réussis, F8 à F12 aussi. F13 arrêté après la première demande : le champ du Copilot est resté vide quand le test a écrit pendant l'ouverture du clavier Android. Le parcours touche maintenant le champ, attend le clavier et vérifie le texte.

## Défauts trouvés sur l'émulateur (commit e672734)

- **Défaut de l'app** : la lecture « sortie en cours » partie avant « Commencer ma sortie » pouvait répondre après et effacer la sortie à l'écran. Reproduit par un test, puis corrigé (`outing_controller.dart`). C'est la cause la plus probable de l'échec du parcours F10 ; les journaux de l'API n'étaient pas lisibles pour le prouver. En cas d'échec, le script copie maintenant le dernier écran et les dernières requêtes dans le journal.
- **Parcours à mettre à jour** : libellé « Participe » (F11) et carte Together plus bas dans l'accueil (F12).

## Outils pour reprendre

- Serveur : `cd backend && npm test`. App : `cd mobile && flutter test`.
- Répétition d'un parcours sans émulateur : `mobile/tool/e2e_local.sh outing_check_test.dart` (API locale sur le port 3000). Ce n'est pas un test Android.
- Émulateurs : CI, suites `app`, `together`, `duo`, `vagues` (F8 à F14), `vagues2` (à partir de F16), `recette` (soirée complète). Captures dans les journaux (`E2E_IMG nom base64`).
- Mode essai : `TZ=Europe/Paris node tools/demo/capture.mjs` après tout changement d'API.
