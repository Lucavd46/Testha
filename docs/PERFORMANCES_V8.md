# Performances, bêta privée et F8 à F30

Comparaison de `40e4fb7` (avant) et de la branche au 27 décembre 2026 (après). **Aucun gain n'est annoncé : les deux versions sont à égalité, à quelques exceptions près.** Le but était de vérifier que les nouvelles fonctions ne ralentissent pas l'application.

## Conditions

Machine de développement partagée, 4 cœurs, API et PostgreSQL 16 sur la même machine, `NODE_ENV=production`. Une base neuve par version, 6 928 lieux importés. `tools/load/mesure.mjs`, 20 requêtes par geste, une à la fois, les deux versions tour à tour, ordre inversé une fois. Un premier passage, fait pendant une compilation, n'est pas retenu.

## Médianes en ms, deux passages

| Geste | Avant | Après |
|---|---|---|
| Accueil, sans sortie | 46,4 / 48,9 | 48,0 / 48,6 |
| Accueil, 3 sorties | 45,6 / 47,4 | 47,2 / 47,8 |
| Création d'un plan | 194,8 / 190,3 | 188,6 / 190,3 |
| Lieux de Lyon | 73,3 / 71,9 | 71,4 / 70,9 |
| Lieux sans ville | 139,5 / 137,4 | 135,7 / 134,6 |
| Lieux à moins de 2 km | 58,5 / 57,8 | 58,0 / 57,4 |
| Zone de carte | 105,5 / 105,8 | 109,6 / 104,7 |
| Recherche | 12,8 / 13,0 | 13,0 / 13,2 |
| Événements | 4,4 / 4,0 | 4,3 / 4,0 |
| Planning, 7 jours | 5,5 / 5,4 | 5,5 / 5,3 |
| Planning, 31 jours | 8,2 / 8,2 | 8,5 / 8,2 |
| Résumé du Copilot | 5,9 / 5,9 | 6,3 / 6,1 |
| Accueil Together | 5,4 / 5,3 | 6,7 / 5,8 |
| Activité Together | 9,1 / 9,4 | 11,5 / 11,1 |
| Groupes Together | 8,2 / 8,8 | 9,3 / 9,2 |

- **Un peu plus lent** : l'activité Together, d'environ 2 ms, les deux fois. Invisible à l'usage.
- **Le plus lent** reste la création d'un plan, autour de 190 ms.
- APK ARM64 : 36,4 Mo, contre 35,2 Mo pour la vague 7.

## Deuxième mesure, F8 à F30

Même outil, même machine, même jour : `40e4fb7` (avant) et la branche avec F30 (après). Ordre inversé au second passage. Médianes en ms.

| Geste | Avant | Après |
|---|---|---|
| Accueil, sans sortie | 52,4 / 45,2 | 53,9 / 49,4 |
| Accueil, 3 sorties | 53,7 / 45,2 | 53,4 / 50,3 |
| Création de plan | 214,5 / 187,4 | 209,7 / 193,2 |
| Lieux, Lyon | 77,9 / 70,0 | 77,9 / 74,0 |
| Lieux, sans ville | 151,7 / 133,2 | 149,5 / 139,1 |
| Lieux, autour (2 km) | 64,8 / 58,5 | 68,6 / 59,9 |
| Lieux, zone de carte | 117,5 / 108,4 | 116,5 / 107,2 |
| Lieux, recherche | 15,3 / 14,9 | 16,3 / 12,9 |
| Événements | 4,7 / 5,1 | 5,4 / 4,1 |
| Filtres événements | 2,9 / 3,0 | 2,8 / 2,6 |
| Planning, 7 jours | 6,1 / 5,9 | 7,1 / 6,5 |
| Planning, 31 jours | 9,7 / 9,1 | 11,3 / 10,3 |
| Résumé Copilot | 7,1 / 7,0 | 7,4 / 7,4 |
| Together, accueil | 6,3 / 7,2 | 6,6 / 7,0 |
| Together, activité | 12,8 / 12,0 | 16,8 / 14,3 |
| Together, groupes | 10,7 / 11,4 | 11,0 / 9,9 |

- **Aucun gain.** L'écart entre deux passages d'une même version atteint 8 ms sur l'accueil et 20 ms ou plus sur la création d'un plan : il dépasse l'écart entre les versions.
- **Un peu plus lent, les deux fois ou presque** : l'activité Together (2 à 4 ms) et le planning (environ 1 ms). L'accueil fait une lecture de plus, celle des aides restées après une annulation ; il est 0 à 5 ms plus lent.
- Rien de cela ne se voit à l'usage. Les chiffres absolus sont un peu plus hauts que dans la première mesure : la machine est partagée.

## Non mesuré

Démarrage, mémoire, batterie, fluidité et consommation de données sur un vrai téléphone. Un émulateur sur un serveur partagé ne donne pas de chiffres utiles pour cela. Réseau mobile réel et serveur distant : non mesurés.
