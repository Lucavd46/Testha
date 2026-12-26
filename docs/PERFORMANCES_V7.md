# Performances et corrections — vague 7

Chiffres mesurés avant et après les changements, dans les mêmes conditions. Ils servent à comparer deux versions du code, pas à prédire les temps en production.

## Conditions

- Machine de développement partagée avec d'autres travaux : 4 cœurs, 16 Go, PostgreSQL 16, API et base sur la même machine, sans réseau entre les deux.
- Base de mesure : 6 945 lieux importés, dont 3 131 à Lyon, 20 326 attributs d'accessibilité et 206 événements.
- Charge de la machine (moyenne sur 1 min) : 2,87 avant et 2,44 après pour les gestes ; 1,95 et 2,47 pour les 50 personnes.
- Mobile : tests Flutter en mode debug sur ordinateur. **Aucune mesure sur téléphone ni émulateur.**

Pour refaire la mesure des gestes : `tools/load/mesure.mjs` (usage en tête de fichier). Pour la charge : `tools/load/load.mjs`.

## API

### Geste par geste

Une requête à la fois, 30 par geste. Temps en ms : médiane / 95e centile.

| Geste | Avant | Après |
|---|---|---|
| Accueil | 165,7 / 189,6 | 42,0 / 48,8 |
| Lieux de Lyon | 151,8 / 166,0 | 66,0 / 75,3 |
| Lieux sans ville choisie ¹ | 148,1 / 170,0 | 125,6 / 132,8 |
| Lieux à moins de 2 km | 152,4 / 168,9 | 56,8 / 66,4 |
| Lieux d'une zone de carte | 154,2 / 166,7 | 98,4 / 111,5 |
| Recherche par texte | 12,1 / 13,9 | 12,2 / 16,4 |
| Événements | 4,2 / 7,3 | 3,9 / 6,3 |
| Filtres | 3,0 / 6,7 | 2,9 / 4,2 |
| Planning, 7 jours | 8,5 / 10,0 | 4,8 / 6,2 |
| Planning, 31 jours | 19,0 / 19,4 | 7,2 / 8,1 |
| Résumé du Copilot | 9,0 / 14,7 | 5,6 / 6,8 |
| Accueil Together | 6,0 / 16,7 | 5,3 / 6,9 |
| Activité Together | 9,8 / 15,9 | 9,2 / 11,0 |
| Liste de 12 groupes | 35,7 / 47,7 | 7,9 / 9,1 |

¹ L'ancienne version s'arrêtait à 2 000 lieux ; la nouvelle les classe tous (6 945).

La recherche par texte, les événements, les filtres et l'activité Together n'ont pas changé de façon significative.

### 50 personnes en même temps, 30 secondes

| | Avant | Après |
|---|---|---|
| Médiane | 396 ms | 159 ms |
| 95e centile | 1 099 ms | 632 ms |
| 99e centile | 1 452 ms | 863 ms |
| Requêtes par seconde | 75 | 117 |
| Erreurs | 0 | 0 |

### Taille des réponses (compression gzip ajoutée)

| Réponse | Avant (octets) | Après (octets) |
|---|---|---|
| 30 lieux de Lyon | 31 699 | 2 880 |
| 200 lieux de Lyon | 213 433 | 14 487 |
| Accueil | 8 247 | 1 957 |
| Guide | 12 667 | 2 802 |
| Événements | 7 756 | 1 601 |

### Agenda chargé

12 routines quotidiennes et 93 événements ; médiane de 9 essais, en ms.

| Calcul | Avant | Après |
|---|---|---|
| Jour | 13,2 | 4,3 |
| 7 jours | 30,4 | 7,5 |
| 31 jours | 219 | 18,8 |
| Rappels | 72,0 | 10,6 |
| Créneaux libres, 31 jours | 28,0 | 7,9 |

Le calcul des fuseaux horaires, désormais gardé en mémoire, a été comparé à l'ancien sur 92 400 instants et 8 fuseaux : aucun écart.

### Ce qui a changé

- **Lieux** : une requête légère lit de quoi classer tous les lieux, puis seule la page demandée est chargée en entier.
- **Agenda** : décalages horaires gardés en mémoire ; la recherche de créneau ne regarde que la journée concernée.
- **Groupes Together** : informations lues en une fois et non groupe par groupe.
- **Réponses JSON** de 1 400 octets et plus : compressées si le téléphone l'accepte.

## Application mobile

Ouverture du clavier : 20 images, moyennes par image.

| Écran | Widgets reconstruits, avant | Après | Temps avant | Après |
|---|---|---|---|---|
| Accueil | 760 | 50 | ~38 ms | 5,3 ms |
| Explorer | 1 447 | 50 | ~54 ms | ~5,8 ms |
| Planner | 359 | 43 | ~12,5 ms | ~3 ms |
| Profil | 1 222 | 50 | ~27 ms | 3,8 ms |

Le thème était recalculé à chaque image de l'animation du clavier. Il ne l'est plus que si un réglage d'affichage change. En développement, une modification du thème demande donc un redémarrage à chaud (« hot restart »).

Deux autres gains sont **calculés, non mesurés** :

- **Vignettes** : une photo de 1 280 px de large occupait environ 4,9 Mo en mémoire. Décodée à 432 px au plus, elle en occupe environ 0,56 Mo.
- **Carte** : chaque marqueur ajouté renvoyait tous les précédents, soit 20 100 points pour 200 marqueurs. Ils sont maintenant envoyés en une fois. Ce changement n'a pas de test automatisé et reste à vérifier sur un téléphone.

## Bugs corrigés

### API

- Au-delà de 2 000 lieux, la recherche en oubliait et annonçait un total faux : Lyon affichait 2 000 lieux au lieu de 3 134 (lieux de démonstration compris).
- L'ordre des lieux de même note n'était pas fixé : un lieu pouvait se répéter ou manquer d'une page à l'autre.
- `%` et `_` étaient interprétés comme des jokers dans la recherche.
- Lors de la reconnaissance d'une ville, « Lyon » masquait « Métropole de Lyon ».
- Un calendrier de plus de 100 ko était refusé, alors que la route annonçait davantage.
- Une demande trop volumineuse ou mal formée donnait une erreur 500 ; elle donne maintenant 413 ou 400.
- Un double appui sur « Créer mon compte » pouvait donner une erreur 500 ; il donne maintenant un compte et une réponse « adresse déjà utilisée ».
- Calendriers importés : durée ignorée quand la fin manquait, titre d'une alarme pris pour celui du rendez-vous, barres obliques et emojis abîmés.
- Together, plusieurs conversations actives : des messages étaient refusés à tort (409), et un essai a donné deux erreurs 500 sur l'accueil Together. Avec 24 personnes et 288 messages, il y avait 5 à 11 refus par essai sur base neuve ; il n'y en a eu aucun après, sur 5 essais.

### Mobile

- Clé de sécurité du téléphone perdue : l'application ne démarrait plus. Elle ouvre l'écran de connexion.
- Cache illisible à la déconnexion : les rappels restaient programmés.
- Session révoquée à distance : les données hors ligne restaient sur le téléphone. **Changement de comportement** : elles sont effacées, avec les rappels programmés.
- Déconnexion pendant une demande : la session, le planning, les rappels ou l'activité Together du compte quitté pouvaient réapparaître.
- Serveur trop lent ou en veille : le planning gardé hors ligne ne s'affichait pas.
- Hors des jours téléchargés, le mode hors ligne montrait un planning vide au lieu d'une erreur.
- Les périodes consultées restaient sans limite sur le téléphone ; elles sont supprimées après 31 jours.
- Sorties : un filtre choisi pendant le chargement était ignoré.
- Copilot : une réponse tardive s'ajoutait à une nouvelle conversation.
- Recherche d'arrêt : une réponse ancienne pouvait remplacer la dernière.
- Passeport : l'échec d'une révocation de QR code n'était pas annoncé, et une minuterie continuait après la fermeture de l'écran.
- Plusieurs écrans quittés pendant une demande provoquaient une erreur interne.

## Tests

- `backend/tests/w7.quality.test.ts` : 16 tests, dont 3 « contrôles » qui réussissaient déjà avant et protègent un comportement existant.
- `mobile/test/wave7_quality_test.dart` : 15 tests ; les 15 échouent sur l'ancien code.
- Sans test propre : regroupement des marqueurs de la carte, recherche d'arrêt, annonce de l'échec de révocation et certaines protections d'écrans quittés.

## Examiné et laissé tel quel

- **Index de base de données** : sur 2 000 comptes et 200 000 événements fictifs, les requêtes examinées prenaient de 1 à 13 ms. Aucun index ni migration ajouté.
- **Regroupement des points de la carte** : 0,2 à 0,8 ms pour 200 points, le maximum que l'application charge.
- **Données embarquées** : 2,1 ms de décodage et 10,8 ms de préparation.

## Limites

- Mesures faites sur une machine partagée : les écarts de quelques millisecondes ne sont pas significatifs.
- Le classement lit tous les lieux du périmètre : son coût augmente avec leur nombre, et « sans ville choisie » reste le geste le plus lent.
- Hors ligne avec un réseau qui ne répond pas, le planning gardé peut mettre jusqu'à 37 s environ à apparaître (somme des délais du code, non mesurée).
- Sous très forte charge, une attente de transaction trop longue donne encore une erreur 500.
- Non vérifié : le délai de maintien des connexions de Node (5 s par défaut) derrière le proxy d'hébergement, qui peut causer des erreurs 502.
