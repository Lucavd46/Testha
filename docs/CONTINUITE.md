# Reprise du travail : feuille de route F8 à F30

Source : [`UNLIMITED-Claude-Code-V8-V30.md`](../UNLIMITED-Claude-Code-V8-V30.md). Les vagues de ce fichier sont notées **F8 à F30**, pour ne pas les confondre avec la « vague 8 » du dépôt (bêta privée, `VAGUE8_BETA_PRIVEE.md`).

- Commit de départ : `40e4fb7`. Branche : `claude/project-thread-vxtn9h`, PR #16. Ni fusion, ni mise en ligne, ni dépense sans l'accord de luca.
- Statuts : **développé**, **testé automatiquement**, **testé sur émulateur** (GitHub, Android 14), **testé sur appareil physique**, **bloqué**.

## Prochaine action exacte

Les 23 vagues sont développées et réussies sur émulateur Android 14 : les huit lots passent sur `eb0b0a0`, avec 823 tests serveur et 1 689 tests d'application. Il reste ce que le code ne peut pas faire : décisions de luca et avis extérieurs de `CHECKLIST_LANCEMENT.md`, essai sur un vrai téléphone, TalkBack, contacteur. Ne pas fusionner la PR #16 sans son accord. Petit défaut connu : « copie du Dimanche » porte une majuscule de trop (Mes logements).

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
| F19 | Voyage de plusieurs jours, dossier hors ligne | oui | `f19.trips.test.ts` (14), `f19_trips_test.dart` (66), audit d'écran | **réussi** sur Android 14 avec une vraie coupure par le mode avion (commit 54fa418, suite `vagues2`, captures f1901 à f1910) | téléphone réel ; vrais billets ; horaires de train non connectés |
| F20 | Vérifier une chambre avant de la réserver | oui | `f20.lodgings.test.ts` (10), `f20_lodgings_test.dart` (54), audit d'écran | réussi sur émulateur Android 14 (`lodgings_test.dart`, CI du commit 8bcbea3) | téléphone réel ; vraies réponses d'un hôtel |
| F21 | Suivre une demande de place PMR ou d'assistance | oui | `f21.requests.test.ts` (33), `f21_requests_test.dart` (64), audit d'écran | réussi sur émulateur Android 14 (`requests_test.dart`, CI du commit 8bcbea3) | téléphone réel ; vrais messages de services |
| F22 | Relier l'arrêt à la bonne porte, aller et retour | oui | `f22.accesses.test.ts` (7), `f22_accesses_test.dart` (42), audit d'écran | réussi sur émulateur Android 14 (`accesses_test.dart`, CI du commit 8bcbea3) | téléphone réel ; aucune source réelle d'accès branchée |
| F23 | Mes équipements, distance, recharge, panne | oui | `f23.equipment.test.ts` (7), `f23_equipment_test.dart` (48), audit d'écran | réussi sur émulateur Android 14 (`equipment_test.dart`, CI du commit 8bcbea3) | téléphone réel ; mesures et distances réelles à saisir par la personne |
| F24 | Demander de l'aide en un ou deux appuis, sans réseau | oui | `f24.phrases.test.ts` (2), `f24_say_test.dart` (38), audit d'écran | réussi sur émulateur Android 14 (`say_test.dart`, CI du commit 8bcbea3) | téléphone réel, TalkBack réel, voix française réelle |
| F25 | Dossier administratif réutilisable | oui | `f25.pieces.test.ts` (6), `f25_pieces_test.dart` (39), `papers_test.dart` (2, vrai moteur PDF), `piece_reading_test.dart` (3), audit d'écran | **réussi** sur Android 14 (commit 54fa418, `pieces_test.dart`, suite `vagues3`, captures f25xx) | déverrouillage réel, choix de fichier et partage réels, TalkBack réel |
| F26 | Comparer des logements pendant une visite | oui | `f26.homes.test.ts` (11), `f26_homes_test.dart` (17), audit d'écran | **réussi** sur Android 14 (commit 54fa418, `homes_test.dart`, suite `vagues3`, captures f26xx) | partage réel depuis une autre app, choix de photo réel, app tuée par le système, TalkBack réel |
| F27 | Partager les frais d'une sortie | oui | `f27.costs.test.ts` (8), `f27_costs_test.dart` (11), matrice des droits, audit d'écran | **réussi** sur Android 14 (commit 54fa418, `costs_test.dart`, suite `vagues3`, captures f27xx) | téléphone réel, TalkBack réel |
| F28 | Planning utilisable depuis Android | oui | `f28.widget-export.test.ts` (4), `f28_widget_test.dart` (9), `launch_widget_test.dart`, audit d'écran | **réussi** sur Android 14 (commit 54fa418, `widget_test.dart`, suite `vagues3`, captures f28xx) | redémarrage du téléphone, démarrage à froid par le widget, lanceurs autres que celui de l'émulateur, téléphone réel, TalkBack réel |
| F29 | Plusieurs actions liées avec le Copilot | oui | `f29.linked-changes.test.ts` (23), `f29_linked_changes_test.dart` (28), `f13` rejoué des deux côtés | **réussi** sur Android 14 (commit 54fa418, `linked_changes_test.dart`, suite `vagues3`, captures f29xx) | téléphone réel ; vrai groupe ; vrais horaires TCL |
| F30 | Trois récits complets, propriétés, contrats, migrations | oui | `f30.stories` (4), `f30.properties` (8), `f30.contracts` (2), `f30.migrations` (1), `f30_stories_test.dart` (6) | **réussi** sur Android 14 (commit eb0b0a0, lot `recits`, captures f3001 à f3015, mode avion et arrêt forcé réels) | téléphone réel ; voir `MATRICE_F30.md` |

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

## F20 : ce qui existait, ce qui a été ajouté

- **Existait** : la fiche d'un hôtel décrit l'immeuble (ascenseur, largeur d'une porte) ; rien sur une chambre précise.
- **Ajouté** : `backend/src/modules/lodgings/` (catalogue et comparaison dans `calc.ts`), table `Lodging` (migration additive, nom et contenu chiffrés, exportée, effacée au retrait de l'accord), écrans `/rooms…` ouverts depuis la fiche d'un hôtel ou une nuit de voyage. La chambre retenue apparaît dans le dossier hors ligne.
- **Règles** : l'immeuble et la chambre sont séparés ; une information de l'immeuble n'est jamais appliquée à une chambre, ni l'inverse. Changer de chambre remet la relecture à faire sans perdre l'ascenseur. Toute mesure a une unité, une source et un jour ; elle est comparée en millimètres, et une valeur invraisemblable propose l'autre unité sans la corriger. Deux mesures éloignées de plus de 2 cm, ou de part et d'autre du repère, restent contradictoires jusqu'à ce que la personne en écarte une. Une photo ne donne jamais de mesure et un « oui » vu en photo reste à confirmer. Après 180 jours, l'information est à redemander. Une fiche Explorer sans date ne compte pas, et une entrée sans marche ne prouve pas que tout le chemin l'est.
- **Repères** : repris du profil à la création, modifiables ou ignorables pour cette fiche seulement ; le profil ne change pas.
- **Questions** : texte neutre, sans besoin ni repère, modifiable, à copier. L'app n'envoie rien.
- **Mode essai** : création refusée avec une explication.
- **Retour arrière** : retirer les routes et écrans ; la table peut rester.

## F21 : ce qui existait, ce qui a été ajouté

- **Existait** : dans « Que demander au lieu », trois cases par sortie (billet, demande envoyée, place confirmée). Elles restent, et servent au constat du plan ; le suivi détaillé ne les remplit pas à la place de la personne.
- **Ajouté** : `backend/src/modules/requests/` (`read.ts` lit une réponse collée, `calc.ts` calcule les états et dépendances), table `RequestFile` (migration additive, chiffrée, exportée, effacée au retrait de l'accord), écrans `/requests…` ouverts depuis « Préparer une sortie », un plan, un trajet ou une nuit de voyage.
- **Règles** : billet, place, accompagnateur, aller, retour et rendez-vous ont chacun leur état. L'envoi n'est jamais déduit de l'ouverture de la messagerie. Une date déplacée ou un message retiré met les points concernés « à revérifier » sans les effacer. Un billet annulé rouvre la place et l'accompagnateur ; l'aller et le retour restent indépendants. Une confirmation expire à sa date.
- **Texte collé** : donnée non fiable, comparée à des tournures connues, sans IA. Une consigne glissée dans le message est ignorée, une partie citée aussi. Un accusé de réception, un futur ou une condition ne confirme rien. Autre date, contradiction ou objet flou : rien n'est coché d'avance. Le serveur refuse un passage absent du message. Le même message n'est gardé qu'une fois.
- **Limites** : une tournure inconnue n'est pas reconnue, la personne note alors l'état elle-même. L'app ne vérifie rien auprès du service.
- **Relance** : rappel local à 10 h, sans nom ni nature de la demande sur l'écran verrouillé.
- **Retour arrière** : retirer les routes et écrans ; la table peut rester.

## F22 : ce qui existait, ce qui a été ajouté

- **Existait** : attributs d'accès du lieu entier, note « autre entrée » (F9), trajet jusqu'au lieu sans dire par quelle porte.
- **Ajouté** : `backend/src/modules/accesses/` (`calc.ts` juge chaque porte à son heure, `feed.ts` lit une source au format GTFS-Pathways), table `AccessMap` (migration additive, chiffrée, privée, exportée, effacée au retrait de l'accord), écrans `/accesses/…` ouverts depuis la fiche d'un lieu ou un plan (heures du plan reprises).
- **Règles** : l'aller et le retour sont calculés séparément. Un retour n'est confirmé que si la porte est ouverte, praticable, et reliée à la salle et à l'arrêt par des chemins connus. Un tronçon inconnu reste affiché comme inconnu. Une porte fermée, en travaux, à sens unique ou avec trop de marches est écartée avec sa raison. Une information vaut 180 jours au plus, comptés au jour de la sortie. Un chemin décrit à l'aller est relu en sens inverse, et c'est écrit.
- **Lecture** : consignes numérotées avec repères, sans carte.
- **Source externe** : aucune source réelle branchée. L'adaptateur est testé sur un jeu fictif, donné seulement au lieu de démonstration « Le Transbordeur Imaginaire ».
- **Défaut trouvé par la répétition et corrigé** : une porte ouverte tous les jours était dite fermée le dimanche.
- **Limites** : ces notes ne changent pas le constat du plan ; l'heure du dernier passage se vérifie dans « Vérifier ma sortie ». Une plage d'ouverture par porte à l'écran.
- **Retour arrière** : retirer les routes et écrans ; la table peut rester.

## F23 : ce qui existait, ce qui a été ajouté

- **Existait** : largeur de porte, marche franchissable et façon de se déplacer dans le profil ; aides avec téléphone ; services de transport adapté ; retours calculés d'un plan.
- **Ajouté** : `backend/src/modules/equipment/` (`calc.ts` pour les distances, les prises et les listes), table `EquipmentSet` (migration additive, chiffrée, privée, exportée, effacée au retrait de l'accord), écrans `/equipment/…` ouverts depuis le profil, un plan et « En sortie ».
- **Changer d'équipement** : un aperçu compare les critères et relit les plans à venir, y compris les portes notées en F22. Le choix n'est appliqué que si l'aperçu lu est encore exact. Les brouillons à venir sont recalculés. Un plan validé n'est pas réécrit, il affiche ce qui ne convient plus. Un plan passé ne change pas.
- **Modifier la fiche** de l'équipement utilisé ne change pas les critères : l'écran le dit et propose l'aperçu. Une mesure vide garde le critère actuel.
- **Distance** : parties calculées, parties dites par la personne, parties manquantes, marge choisie. Aucun pourcentage de batterie n'est demandé ni converti, et rien n'est présenté comme garanti.
- **Recharge** : compte seulement si elle est documentée, acceptée, compatible et encore valable le jour de la sortie. Une prise supposée ne compte pas.
- **Panne** : contacts enregistrés, fiche courte à copier (lieu et prénom non cochés), retours connus. La fiche est gardée chiffrée sur le téléphone pour être lue sans réseau. Rien n'est envoyé, aucune consigne de réparation.
- **Limites** : les dates de suivi ne déclenchent aucune notification. Les documents sont notés, pas importés.
- **Retour arrière** : retirer les routes et les écrans ; la table peut rester, les critères du profil restent ceux choisis.

## F24 : ce qui existait, ce qui a été ajouté

- **Existait** : accueil réorganisable par boutons, raccourcis du mode autonomie, aides avec téléphone, cache chiffré du téléphone.
- **Ajouté** : `mobile/lib/features/say/` (panneau d'accueil, phrases en grand, gestion, message à un proche), `core/device/local_voice.dart` et `locator.dart`, table `PhraseBoard` (sauvegarde chiffrée, exportée, effacée au retrait de l'accord).
- **Sans réseau** : la copie du téléphone fait foi. Le panneau reste affiché quand l'accueil ne charge pas. Deux appareils modifiés chacun de leur côté : les phrases sont réunies, aucune n'est perdue. Sans accord sur les besoins, rien n'est envoyé et l'écran dit que la copie est seulement locale.
- **Voix** : celle du téléphone. Une voix française qui demande le réseau n'est jamais choisie. Modes silencieux, sur demande, dès l'affichage. Avec un lecteur d'écran, l'app ne lit jamais toute seule. Quitter l'écran coupe la voix.
- **Prévenir un proche** : destinataire, texte et position montrés avant d'ouvrir Messages. La position est lue une seule fois, à la demande, avec sa précision. L'app n'envoie rien et ne sait pas si le message est reçu. Aucune promesse de secours.
- **Dépendances ajoutées** : `flutter_tts` (MIT) et `geolocator` (MIT). Le service de position en arrière-plan est retiré du manifeste Android.
- **Limites** : une phrase libre n'est pas gardée. Voix et position jamais essayées sur un vrai téléphone.
- **Retour arrière** : retirer la section `say` de l'accueil et les routes ; la table peut rester.

## F25 : ce qui existait, ce qui a été ajouté

- **Existait** : démarches avec statut, liste officielle à cocher, échéances calculées, rappels au texte neutre, courriers. Le dépôt de fichiers sur le serveur est interdit (données de santé) et le reste.
- **Ajouté côté serveur** : `admin/pieces.ts` et les tables `AdminPiece`, `AdminPieceVersion`, `AdminCasePiece`, `AdminCaseItem`, `AdminDeposit`. Le serveur garde la fiche (nom chiffré, dates, versions), **jamais le contenu**. Un dépôt fige la liste des versions remises.
- **Ajouté dans l'app** : `features/admin/{piece_screens,deposit_screens,paper_view,piece_reading,pieces_store}.dart`, `core/device/{papers,phone_lock}.dart`. Les copies sont chiffrées sur le téléphone et effacées à la déconnexion (dit dans « Mes pièces » et dans la confirmation).
- **Lecture** : seulement le texte déjà présent dans un PDF, par des règles locales. Pas de reconnaissance de caractères : une photo ou un scan se classe à la main. Une date à deux lectures n'est jamais choisie d'avance.
- **Photos** : redressées, réduites, position GPS et autres données cachées retirées.
- **Envoi** : un seul PDF assemblé sur le téléphone ; l'aperçu montre ce même fichier. L'app ne sait pas si la personne l'a vraiment envoyé.
- **Protection** : facultative, par le déverrouillage du téléphone. Si le téléphone n'a plus de code, les copies restent fermées ou s'effacent, au choix.
- **Rappel de validité** : pour un dossier à préparer seulement, sans nommer la pièce. Le certificat médical compte un an (source officielle).
- **Dépendances** : `pdfrx_engine` et `pdfium_flutter` (MIT, moteur PDFium), `local_auth` (BSD), `image` (MIT). Tests sur ordinateur : `export PDFIUM_PATH=$(bash mobile/tool/pdfium_host.sh)`.
- **Limites** : pas de prise de photo dans l'app, pas de recadrage, pas de copie de secours des fichiers (changer de téléphone les perd).
- **Retour arrière** : retirer les routes `/admin/pieces` et les tables ; l'ancienne liste à cocher continue de marcher.

## F26 : ce qui existait, ce qui a été ajouté

- **Existait** : fiches de chambres d'hôtel (F20) avec critères, sources, contradictions et questions ; accès d'un lieu (F22).
- **Ajouté côté serveur** : `modules/homes/{calc,read,service,routes}.ts`, tables `HomeSearch` et `HomeListing` (contenu chiffré). Le verdict d'une mesure vient de `lodgings/calc.cell` : un seul calcul.
- **Ajouté dans l'app** : `features/homes/` (liste, fiche, critères, formulaire, visite, photos), `core/api/homes.dart`. Entrées : Profil, « Mes logements », et les raccourcis.
- **Règles** : un indispensable non respecté bloque quel que soit le prix ; des travaux envisagés ne le lèvent pas ; un avantage dit par l'annonce reste à vérifier ; des charges inconnues ne valent pas zéro ; au rez-de-chaussée, l'ascenseur est sans objet.
- **Annonce** : texte collé, ou partagé depuis une autre application (« Ajouter un logement » dans la feuille de partage d'Android). Lecture par des règles, propositions à confirmer une par une. Aucun lien n'est ouvert.
- **Visite** : la fiche déjà ouverte une fois est gardée chiffrée sur le téléphone. Chaque réponse est écrite au fur et à mesure ; la visite terminée sans réseau part à la prochaine ouverture de la fiche, une seule fois (`visitId`).
- **Photos** : sur le téléphone seulement, sans position GPS, effacées à la déconnexion et avec la fiche.
- **Trajets** : durée notée par la personne. L'app ne calcule pas de trajet depuis un logement : elle n'a pas son adresse exacte ni toutes les villes.
- **Limites** : la photo se choisit dans la galerie, pas d'appareil photo dans l'app ; une fiche jamais ouverte n'est pas disponible sans réseau.
- **Corrigé au passage** : sans réseau, l'enregistrement d'un équipement, d'une porte, d'une chambre ou d'une demande échouait sans message, parfois avec un bouton bloqué (`askNeedsConsent`). Le texte de retrait de l'accord cite maintenant tout ce qui est effacé.
- **Retour arrière** : retirer les routes `/homes` et les deux tables.

## F27 : ce qui existait, ce qui a été ajouté

- **Existait** : sorties de groupe, réponses, tâches et trajets sans paiement (Together). Aucun montant n'était partagé.
- **Ajouté côté serveur** : `modules/together/costCalc.ts` (parts, soldes, règlements : le seul calcul) et `costs.ts`, tables `TogetherLedger` et `TogetherCostPrivate` (contenus chiffrés).
- **Ajouté dans l'app** : `features/costs/`, `core/api/costs.dart`. Entrée : page de la sortie de groupe, « Partager les frais ».
- **Centimes** : nombres entiers ; les centimes restants vont aux premières personnes dans l'ordre des comptes. 10 € à trois : 3,34 €, 3,33 €, 3,33 €. La somme des soldes vaut toujours zéro, par devise.
- **Qui voit quoi** : seules les personnes des comptes et l'organisateur lisent les montants, et l'app le dit avant l'enregistrement. Les autres membres savent seulement que des comptes existent. Le plafond et les frais personnels sont dans une autre table, lus par leur auteur seul.
- **Accompagnateur** : une personne sans compte est rattachée à quelqu'un ; ses parts vont à cette personne, sauf exonération dépense par dépense.
- **Remboursements** : déclarés, comptés quand la personne qui reçoit confirme. Aucune transaction.
- **Corrections** : chaque version reste lisible, avec sa raison. Un accord garde les montants approuvés et reste à redonner si un solde change. Une prévision ne change aucun solde.
- **Départ** : une personne qui se retire n'entre plus dans les prochaines dépenses ; celles d'avant ne bougent pas. Si elle quitte le groupe ou supprime son compte, ses montants restent sous « Personne partie 1 », sans pseudo.
- **Devises** : soldes séparés. La conversion est faite par la personne, qui note le montant d'origine à côté.
- **Limites** : rien n'est lisible ni modifiable sans réseau ; pas de justificatif joint ; le plafond ne compte que les euros.
- **Retour arrière** : retirer `costsRouter`, l'entrée de la sortie et les deux tables.

## F28 : ce qui existait, ce qui a été ajouté

- **Existait** : widget « Raccourcis », raccourcis de l'icône, export `.ics` de tout le planning, règle « Ensuite » de l'accueil.
- **Ajouté côté serveur** : `home/next.ts`, la règle « Ensuite » mise en commun avec l'accueil ; `GET /life/next-steps` (huit étapes, sept jours) ; `POST /life/export/item` (un seul élément, texte exact montré avant).
- **Ajouté sur Android** : `NextStepWidgetProvider.kt`. Le widget ne fait aucune requête : il garde les étapes transmises, calcule les heures dans le fuseau du téléphone et se redessine au début, à la fin de l'étape et à minuit (alarme inexacte).
- **Ajouté dans l'app** : Profil, Affichage, « Prochaine étape » (`/profile/widget`), pose du widget sans appui long ; raccourci « Sortie en cours », à côté de « Demander de l'aide » ; « Copier dans un autre agenda » sur un élément du planning.
- **Discret par défaut** : l'heure seulement. Le titre et le lieu ne sont transmis au téléphone que sur choix. Un soin ou une aide y reste « Rendez-vous », sans lieu.
- **Comptes** : le widget transmet le compte avec l'écran demandé. Un autre compte connecté n'ouvre rien et l'app le dit ; le serveur revérifie les droits. Déconnexion, session expirée ou compte supprimé : contenu effacé, y compris après un redémarrage.
- **Copie, pas synchronisation** : l'app le dit. L'identifiant reste le même après un déplacement ; une annulation n'est pas transmise à l'autre agenda. Aucun accès à l'agenda du téléphone n'est demandé.
- **Limites** : mise à jour à l'ouverture et en quittant l'app ; un changement fait ailleurs attend ce moment, d'où l'heure de mise à jour affichée. Au-delà de sept jours, le widget demande d'ouvrir l'app.
- **Retour arrière** : retirer le receveur du manifeste et les deux routes. Aucune table.

## F29 : ce qui existait, ce qui a été ajouté

- **Existait (F13)** : opérations typées partagées par le Copilot et les boutons, aperçu avant/après lié à une version du plan, étapes, champs gardés, recalcul après un changement ailleurs, application en transaction et rejouable, retour en arrière.
- **Manquait** : garder le retour, plusieurs actions dans une phrase avec un message, décocher une action, dire ce qui a changé ailleurs, une issue quand le dernier trajet est manqué, un message de groupe.
- **Serveur** : aucune table. Deux opérations de plus (`message`, champ gardé `home`). `POST /planner/plans/:id/edit/actions` coche ou décoche des actions et recalcule tout ; `DELETE /planner/plans/:id/edit/message` écarte le texte préparé. L'aperçu porte `actions`, `effects` (conséquences indirectes), `repairs`, `groupMessage` ; un aperçu dépassé porte `differences`.
- **Garder le retour** : le début change, la fin sur place non. S'il reste moins de 30 min sur place, le plus grand décalage possible est proposé, ou le retour est libéré, au choix de la personne.
- **Dernier trajet** : refus d'un changement qui supprime le dernier retour publié ou dépasse l'heure limite, avec deux issues : quitter le lieu à l'heure la plus tardive qui permet de rentrer (pas de 5 min, recalculé par le moteur), ou renoncer au changement d'heure. Avec une durée seulement estimée, c'est un point à confirmer, pas un refus.
- **Autre membre** : la sortie de groupe née du plan fait partie de la version de l'aperçu. Si elle change, l'application est refusée, l'avant et l'après sont montrés, et il faut recalculer puis confirmer. La sortie du groupe n'est jamais modifiée d'ici.
- **Message** : jour, heure et lieu seulement, jamais le trajet, l'heure du retour, un besoin ni une limite. Il est placé dans la zone de saisie de la discussion ; la personne l'envoie. Son identifiant est fixé à l'application : un second envoi ne crée pas de doublon.
- **Phrase de la vague** : « décale » sans « plus tôt » ni « plus tard » pose toujours la question quand la demande est seule. Avec d'autres actions, elle est comprise comme « plus tard », c'est dit dans la réponse, et l'action se décoche.
- **Sans modèle externe** : tout fonctionne avec le Copilot local et avec les boutons de « Modifier ce plan » (« Le retour », « Un message pour le groupe »).
- **Défaut ancien corrigé** : quitter une discussion dont les messages n'avaient jamais chargé (hors ligne) provoquait une erreur interne.
- **Limites** : la modification reste personnelle ; changer la sortie du groupe se fait dans le groupe, par qui en a le droit.

## Défauts trouvés sur l'émulateur (commit 8bcbea3)

- **Défaut de l'app, F19** : le dossier gardé, rouvert en mode avion depuis la page du voyage, s'affichait bien, mais sans dire « Hors ligne ». La page restée dessous gardait l'ancienne lecture en vie. Reproduit par un test, puis corrigé : le dossier est relu à chaque ouverture.
- F20 à F24 : réussis.

## Défauts trouvés sur l'émulateur (commit 4050fae)

- F19, mode avion : le dossier gardé ne s'affichait pas en moins de 60 secondes, car l'app épuisait d'abord toutes ses tentatives réseau. Avec une copie sur le téléphone, elle attend maintenant 5 secondes au plus. Au commit 8bcbea3, le dossier s'affiche ; un second défaut, ci-dessus, restait à corriger.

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
- Émulateurs : CI, suites `app`, `together`, `duo`, `vagues` (F8 à F14), `vagues2` (F16 à F24), `vagues3` (à partir de F25), `recette` (soirée complète). Captures dans les journaux (`E2E_IMG nom base64`).
- Mode essai : `TZ=Europe/Paris node tools/demo/capture.mjs` après tout changement d'API.

## F30 : ce qui existait, ce qui a été ajouté

- **Existait** : un parcours par vague et la recette de F15. Aucun test ne suivait une personne à travers plusieurs vagues avec une horloge fixe.
- **Ajouté** : trois récits (`RECITS_F30.md`), propriétés sur les durées et les centimes, contrats tirés de la spécification servie, mise à niveau d'une base remplie dans chaque table, parcours Android avec arrêt forcé, `MATRICE_F30.md`, `GUIDE_5_MINUTES.md`.
- **Changé dans l'application** : annuler une sortie validée demande une confirmation et dit quelles aides restent prévues ; une sortie validée a un rappel avant le départ ; une solution de repli validée le même jour garde l'aide liée ; retirer un partage dit ce qui ne peut pas être repris.
- **Règle** : l'application n'annule jamais une aide humaine d'elle-même.
- **Migration** : aucune.
- **Mode essai** : `helpLeft` y est vide, aucune aide n'y est liée à une sortie.
- **Retour arrière** : rien à défaire dans la base.
