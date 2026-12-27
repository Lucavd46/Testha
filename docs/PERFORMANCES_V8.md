# Performances, bêta privée et F8 à F15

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

## Non mesuré

Démarrage, mémoire, batterie, fluidité et consommation de données sur un vrai téléphone. Un émulateur sur un serveur partagé ne donne pas de chiffres utiles pour cela. Réseau mobile réel et serveur distant : non mesurés.
