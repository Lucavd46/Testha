# Matrice par exigence, F8 à F30

Chaque ligne relie une exigence de la feuille de route au code, à un test qui la vérifie, à une preuve et à un statut honnête.

- **Auto** : test automatique exécuté et réussi (serveur ou application).
- **Émulateur** : parcours joué sur Android 14 dans GitHub, avec l'API et une base PostgreSQL réelles. Les captures citées en viennent.
- **Aucune ligne n'a été essayée sur un téléphone physique.** Rien ici ne vaut donc « validé sur matériel ».
- L'état exact de chaque parcours, avec son commit, est dans [`CONTINUITE.md`](CONTINUITE.md).

Les tests serveur sont dans `backend/tests/`, les tests d'écran dans `mobile/test/`, les parcours dans `mobile/integration_test/`.

| Vague | Exigence | Code | Test | Preuve | Statut |
|---|---|---|---|---|---|
| F8 | Dire si je peux y aller et rentrer, avec ma marge et mon heure limite | `planner/doorToDoor.ts`, `planner/outingCheck.ts` | `f8.outing-check.test.ts` : bus de 23 h 58, 00 h 24, 6 min de marge | f801 à f807 | Auto, émulateur |
| F8 | Ne jamais inventer un horaire | `planner/doorToDoor.ts` | « Lyon sans données TCL : aucun bus inventé » | f801 à f807 | Auto. Horaires TCL absents : **bloqué par un fichier externe** |
| F9 | Trois questions utiles, texte neutre, réponse privée datée | `planner/questions.ts`, `planner/answers.ts` | `f9.venue-answers.test.ts` : porte de 72 cm pour 75 | f901 à f907 | Auto, émulateur |
| F10 | Un imprévu donne une proposition, jamais un changement | `outing/` | `f10.outing-session.test.ts` : 15 min de retard, bus disparu | f1001 à f1008 | Auto, émulateur |
| F11 | Le silence n'est pas un accord ; aucun motif demandé | `together/meets.ts`, `together/links.ts` | `f11.group-meets.test.ts` : trois comptes, deux votes simultanés | f1101 à f1108 | Auto, émulateur |
| F12 | Budget au centime, inconnu jamais compté à zéro | `ideas/budget.ts`, `ideas/search.ts` | `f12.ideas.test.ts` : 45 € moins 42 € laissent 3 € | f1201 à f1207 | Auto, émulateur |
| F13 | Aperçu avant tout changement par le Copilot | `planner/edit/` | `f13.plan-edit.test.ts` : cinq aperçus, une application | f1301 à f1307 | Auto, émulateur |
| F14 | Un signalement résolu ne bloque pas toujours ; auteur jamais montré | `outing/reviews.ts`, `places/reports.ts` | `f14.field-reports.test.ts` | f1401 à f1407 | Auto, émulateur |
| F15 | Une soirée complète, coupure et arrêt forcé compris | tout le parcours | `recette_test.dart` | r101 à r108, r201 à r207 | Émulateur |
| F16 | Changer une date sans changer la série ; une seule acceptation | `help/` | `f16.help.test.ts` : deux acceptations au même instant | f1601 à f1609 | Auto, émulateur |
| F17 | Créneau commun sans montrer les agendas | `together/consultCalc.ts` | `f17.common-slot.test.ts` ; `f30.properties.test.ts` contre une recherche exhaustive | f1701 à f1707 | Auto, émulateur |
| F18 | Deux heures devant moi, retour compris | `ideas/spontaneous.ts` | `f18.spontaneous.test.ts` : 40 minutes sur place | f1801 à f1807 | Auto, émulateur |
| F19 | Week-end ailleurs, billets lisibles sans réseau | `trips/` | `f19.trips.test.ts` : arrivée décalée, billet d'origine gardé | f1901 à f1910 | Auto ; émulateur : voir `CONTINUITE.md` |
| F20 | L'immeuble ne dit rien de la chambre | `lodgings/calc.ts` | `f20.lodgings.test.ts` | captures f20xx | Auto, émulateur |
| F21 | Aller confirmé, retour en attente : deux états | `requests/read.ts`, `requests/calc.ts` | `f21.requests.test.ts` ; récit 2 de `f30.stories.test.ts` | captures f21xx | Auto, émulateur |
| F22 | La bonne porte à la bonne heure, aller et retour | `accesses/calc.ts` | `f22.accesses.test.ts` ; récits 1 et 2 | f2201 à f2207 | Auto, émulateur. Aucune source réelle branchée |
| F23 | Changer d'équipement après aperçu ; aucune autonomie garantie | `equipment/calc.ts` | `f23.equipment.test.ts` | captures f23xx | Auto, émulateur |
| F24 | Demander de l'aide en deux appuis, sans réseau | `mobile/lib/features/say/`, `phrases/` | `f24.phrases.test.ts`, `f24_say_test.dart` | captures f24xx | Auto, émulateur. Vraie voix : jamais essayée |
| F25 | Remplacer une pièce sans toucher au dépôt déjà fait | `admin/pieces.ts` | `f25.pieces.test.ts` ; récit 3 | f2501 à f2508, f3012 | Auto ; émulateur : voir `CONTINUITE.md` |
| F26 | Visiter sans réseau, reprendre, comparer, questionner | `homes/`, `mobile/lib/features/homes/` | `f26.homes.test.ts` ; récit 3 | f2601 à f2609, f3007 à f3011 | Auto ; émulateur : voir `CONTINUITE.md` |
| F27 | Répartir au centime, plafond privé | `together/costs*.ts` | `f27.costs.test.ts` ; propriétés ; récit 2 | f2701 à f2708, f3002 | Auto ; émulateur : voir `CONTINUITE.md` |
| F28 | Widget sans détail sensible, copie d'un seul élément | `life/summary.ts`, widget Android | `f28.widget-export.test.ts`, `f28_widget_test.dart` | f2801 à f2809 | Auto ; émulateur : voir `CONTINUITE.md` |
| F29 | Plusieurs actions liées, un aperçu, une validation | `planner/edit/group.ts` | `f29.linked-changes.test.ts` : deux validations, un seul résultat | f2901 à f2908 | Auto ; émulateur : voir `CONTINUITE.md` |
| F30 | Récit 1 : tout ce qui dépend d'une sortie annulée disparaît | `planner/routes.ts`, `help/service.ts`, `home/routes.ts` | `f30.stories.test.ts`, `f30_stories_test.dart` | f3003 à f3006 | Auto ; émulateur : voir `CONTINUITE.md` |
| F30 | Récit 2 : aucun détail privé ne traverse les comptes | tous les modules privés | `f30.stories.test.ts` : douze écrans relus par deux autres comptes | f3001, f3002 | Auto ; émulateur : voir `CONTINUITE.md` |
| F30 | Récit 3 : accès retiré au serveur, limite des copies dite | `mobile/lib/features/life/share_schedule_screen.dart`, `share/` | `f30.stories.test.ts`, `stories_test.dart` | f3013 à f3015 | Auto ; émulateur : voir `CONTINUITE.md` |
| F30 | Temps et centimes justes pour toute valeur | `lib/tz.ts`, `calendar/conflicts.ts`, `together/` | `f30.properties.test.ts` : 8 propriétés, valeurs tirées au sort avec une graine fixe | journal de la CI | Auto |
| F30 | Aucune route privée ouverte, aucune panne sur un corps faux | toutes les routes | `f30.contracts.test.ts`, tiré de la spécification servie | journal de la CI | Auto |
| F30 | Aucune donnée perdue à la mise à niveau | `prisma/migrations/` | `f30.migrations.test.ts` : trois lignes fictives dans chaque table de la vague 7 | journal de la CI | Auto |

## Ce qui demande un accès supplémentaire

| Service | Ce qu'il manque | Effet aujourd'hui |
|---|---|---|
| Notifications Google | `google-services.json` et la clé de service, à créer par luca | Rappels locaux seulement ; envoi testé avec un service simulé |
| Transports de Lyon | le fichier GTFS TCL | Aucun bus de Lyon affiché, et c'est dit |
| Horaires d'ouverture | une nouvelle extraction OpenStreetMap | « Horaires inconnus » |
| Hébergement | un choix d'hébergeur et un budget | L'application marche avec un serveur local ou en mode essai |
| iPhone | un Mac et un compte Apple | Jamais compilé ni essayé |
| Relecture juridique | un·e professionnel·le | Les textes restent des brouillons |
