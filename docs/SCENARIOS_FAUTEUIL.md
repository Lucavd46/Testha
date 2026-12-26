# Sorties en fauteuil roulant : scénarios vérifiés

Vérification faite le 26 décembre 2026, sur la branche `wip/plan`. Tests : `backend/tests/w7.wheelchair.test.ts`
(46 cas), `mobile/test/wheelchair_plan_test.dart` (3 cas).

Règle suivie : sans donnée, ni un lieu ni un trajet n'est présenté comme accessible. Aucune correction ne rend une règle
plus permissive.

- **Données de test** : lieux, arrêts et horaires fictifs, dates fixées au lundi 11 janvier 2027. Cinq cas passent par
  l'API avec l'horloge réelle et des dates relatives (L18, C04, C05, C06, E01).
- **Données pilotes** : le moteur a aussi tourné sur les données locales de Nancy et de Lyon (voir plus bas).
- **« Observé »** : comportement du code avant correction, relevé en lançant les tests sur ce code.

## Accessibilité du lieu

| Réf. | Scénario | Attendu | Observé avant | Verdict | Correction |
|---|---|---|---|---|---|
| L01 | Entrée avec marches, fauteuil manuel | Plan bloqué | Bloqué | Conforme | – |
| L02 | Marches renseignées, entrée inconnue | Besoin non satisfait | « Inconnu » | **Défaut** | Des marches sans information sur l'entrée : pas de plain-pied. Zéro marche ne prouve rien. |
| L03 | « De plain-pied » et 2 marches | Contradiction, à revérifier | « Satisfait » | **Défaut grave** | L'entrée devient inconnue, dans le plan, la fiche et le Freedom Score |
| L04 | Nombre de marches ou entrée contestés | L'information contestée ne compte pas | Conforme | Conforme | – |
| L05 | Fauteuil électrique, porte minimale 85 cm | 80 cm refusé, 95 cm accepté | Conforme | Conforme | – |
| L06 | 85 cm saisis sans cocher « Portes larges » | La largeur compte | Porte de 70 cm : « prêt » | **Défaut grave** | La largeur saisie devient un besoin indispensable |
| L07 | Toilettes adaptées inconnues | À confirmer, avec l'action | Conforme | Conforme | – |
| L08 | Ascenseur signalé en panne | Inconnu, et écrit dans le plan | Inconnu, mais panne non écrite dans les raisons | **Défaut** | Les signalements en cours sont listés, « non vérifiés » |
| L09 | « Pas d'ascenseur » et panne signalée | Reste non satisfait | Devenait « inconnu » | **Défaut** | Une panne ne retire qu'une information favorable |
| L10 | Lieu signalé fermé ou en travaux | Dit, à confirmer | « Prêt », rien d'affiché | **Défaut grave** | Voir L08 |
| L11 | Information contestée ou périmée | Jamais comptée | Besoins corrects, mais « Places PMR : oui (vérifié) » et parking affichés malgré la contestation | **Défaut** | Places, parking et accompagnement suivent la même règle que les besoins |
| L12 | Vérification ancienne | Libellé lisible | Nom technique `ENTRANCE_STEP_FREE` | Défaut mineur | Libellé français |
| L13 | Besoin d'ascenseur, information absente | À confirmer | Conforme | Conforme | – |
| L14 | Sortie accompagnée | Place prévue, refus signalé | Absents pour un restaurant | **Défaut** | Réservation « accompagnant·e compris·e », alerte si le lieu refuse |

## Fauteuil sans besoin renseigné

| Réf. | Scénario | Attendu | Observé avant | Verdict | Correction |
|---|---|---|---|---|---|
| L15 | Mode fauteuil, aucun besoin | L'application prévient | « Prêt », aucun avertissement | **Défaut grave** | À confirmer, avec renvoi vers Profil › Besoins et routines |
| L16 | Même profil, lieu avec marches | Jamais « prêt » | « Prêt » | **Défaut grave** | Étape en alerte et raison écrite, pour tous les profils |
| L17 | Rien de connu sur le lieu | Une raison est affichée | Dialogue « points non confirmés » vide | Défaut mineur | Raison ajoutée |
| L18 | Copilot : « Je suis en fauteuil, trouve-moi un restaurant » | Pas de lieu avec marches, et le dire | Lieux « classés selon vos besoins » sans aucun besoin. Phrase non reconnue comme sensible : elle pouvait partir vers un modèle externe si la personne l'avait accepté | **Défaut grave** | Entrée sans marche exigée pour la conversation, rien n'est écrit dans le profil. La conversation reste locale |

## Trajet

| Réf. | Scénario | Attendu | Observé avant | Verdict | Correction |
|---|---|---|---|---|---|
| T01 | Arrêt déclaré non accessible plus rapide | L'arrêt accessible est préféré | Arrêt non accessible proposé | **Défaut grave** | Évité tant qu'un autre trajet existe |
| T02 | Seule desserte non accessible | Montrée, avec l'alerte | « Partiellement déclarée » | **Défaut grave** | « Non confirmée », étape en alerte, raison en tête de plan |
| T03 | Trajet calculé, accessibilité non publiée | À confirmer en fauteuil | « Prêt » | **Défaut grave** | À confirmer. Un piéton sans besoin garde « prêt » |
| T04 | Obstacle publié près du trajet | Signalé | Vu seulement à l'aller et sur un trajet calculé, sans dire lequel | **Défaut** | Vérifié à l'aller, au retour et près du lieu, même en taxi |
| T05 | Distance de roulage maximale | Respectée, sinon forfait | Conforme | Conforme | – |
| T06 | Correspondance de 5 min | Trop courte en fauteuil | Proposée : marge de 4 min au lieu des 6 prévues | **Défaut** | 6 min en fauteuil tant que la valeur d'origine (4) n'est pas changée ; dit dans l'écran Déplacements |
| T07 | Première montée | Marge avant le départ | Trajets STAN réels sans aucune marge (« marche 0 min, tram 18 h 25 », départ 18 h 25) | **Défaut** | Même marge que pour une correspondance |
| T08 | Lieu hors réseau, ou pas d'arrêt de départ | Forfait annoncé, à confirmer | Forfait annoncé, mais « prêt » | **Défaut** | À confirmer |
| T09 | Transport adapté ou taxi seul | À réserver, rien de supposé | « Prêt » | **Défaut** | À confirmer : « disponibilité non vérifiée » |
| T10 | Lyon sans horaires TCL | Forfait et vraie raison | « Choisissez votre arrêt » : impossible à Lyon | **Défaut** | « Horaires du réseau TCL non disponibles ». L'API de trajet répond « horaires non disponibles » (503) |

## Horaires, minuit, changement d'heure

| Réf. | Scénario | Attendu | Observé avant | Verdict | Correction |
|---|---|---|---|---|---|
| H01 | Heure limite de retour à 23 h 30 | Rentrer après la sortie | Retour au dernier moment : 2 h 05 d'attente dehors | **Défaut grave** | Premier retour après la fin |
| H02 | Dernier retour du soir | Dit clairement | Rien | **Défaut** | « Dernier retour utilisable : départ à… » |
| H03 | Sortie finissant à 0 h 30 | Pas d'attente jusqu'au matin | Bus de 5 h présenté comme retour | **Défaut grave** | Au-delà de 90 min d'attente : « Plus de transport en commun » |
| H04 | Heure limite 18 h, sortie à 19 h | Dépassée | Comprise comme le lendemain 18 h, « Retour avant votre heure limite » | **Défaut grave** | Seules les heures avant midi passent à la nuit suivante |
| H05 | Heure limite 1 h, ou aucun retour trouvé | Nuit suivante, aucune promesse | « Retour avant votre heure limite » sans retour | **Défaut** | La phrase demande un retour réel |
| H06 | Changement d'heure (28 mars et 31 octobre 2027) | Heures publiées conservées | Horaires décalés d'une heure | **Défaut** | Origine GTFS : midi moins 12 h |
| H07 | Fuseau du profil différent | Heure du réseau | Horaires décalés | **Défaut** | Fuseau du réseau |
| H08 | Départ déjà passé | Dit dans le plan | Rien avant la validation | Défaut mineur | Raison ajoutée |
| H09 | Arriver avant une heure donnée | Arrêt accessible d'abord | Arrêt non accessible | **Défaut grave** | Voir T01 |

## Choix du lieu et changements ensuite

| Réf. | Scénario | Attendu | Observé avant | Verdict | Correction |
|---|---|---|---|---|---|
| C01 | Plus de 200 lieux du même type | Le lieu choisi est gardé | Seuls 200 lieux lus : **un autre lieu prenait sa place en silence** | **Défaut grave** | Lieu choisi lu à part, toute la ville est comparée |
| C02 | Lieu choisi supprimé | Dit | Remplacé en silence | **Défaut grave** | Plan bloqué, raison écrite |
| C03 | Soin qui chevauche | Signalé, non déplacé | Conforme | Conforme | – |
| C04 | Signalement entre affichage et validation | Relecture demandée | Validé sans rien dire | **Défaut** | Raisons et niveau du lieu comparés avant validation |
| C05 | Données changées après validation | Le plan prévient | Aucun avertissement | **Défaut grave** | Encadré « Changé depuis votre validation ». Le plan n'est pas modifié |
| C06 | Annulation | Planning vidé, aucune alerte | Planning vidé | Conforme | – |
| C07 | Événement déprogrammé | Dit | Remplacé par la salle seule, sans explication | **Défaut** | « L'événement choisi n'est plus programmé » |
| C08 | Événement sur plusieurs jours, puis disparu | Date utile, puis blocage | Après l'heure du jour, plan dans le passé, non validable | **Défaut** | Le lendemain, si l'événement dure encore |

## Essais sur les données pilotes (Nancy et Lyon)

Lecture seule d'une base locale : 661 lieux à Nancy, 6 267 à Lyon. Horaires STAN réels, simulation du 11 janvier 2027.

| Essai | Avant | Après |
|---|---|---|
| Nancy, électrique, 85 cm, bus | « Prêt » | À confirmer : accessibilité du trajet non confirmée |
| Nancy, 85 cm sans « Portes larges » | Lieu choisi sans regarder la porte | Lieu dont la porte déclarée convient |
| Nancy, fauteuil sans besoin | « Prêt » | À confirmer, avec l'explication |
| Lyon sans TCL | « Prêt » avec 45 min forfaitaires | À confirmer, raison exacte |
| Lyon, restaurant choisi sur sa fiche | **Autre restaurant proposé** | Bon restaurant, bloqué : porte déclarée trop étroite |

Lyon compte 2 093 restaurants : le calcul d'un plan y passe d'environ 30 ms à 200 ms sur cette machine.
Les données pilotes ne contiennent aucun nombre de marches et très peu d'ascenseurs (4 à Nancy, 14 à Lyon) : ces
informations resteront presque toujours « à confirmer ».

## Ce qui n'est pas vérifiable ici

- **Sur le terrain** : exactitude des données déclarées, trottoirs, pentes, seuils, rampes des bus, temps réel de roulage.
  Les vitesses (3 km/h en fauteuil manuel, 4,5 en électrique) et le détour de 30 % sont des hypothèses.
- **Avec un opérateur** : disponibilité d'un taxi accessible ou du transport adapté, pannes du jour, retards, travaux.
- **À Lyon** : aucun horaire réel tant que le fichier TCL n'est pas fourni.
- **Sur téléphone** : `mobile/integration_test/wheelchair_journey_test.dart` (captures x01 à x09) est écrit et analysé, mais
  **n'a pas été exécuté** : pas d'émulateur ici. Ses libellés sont vérifiés contre la vraie API par le cas E01.
- **Alertes** : elles apparaissent en ouvrant le plan validé. Aucune notification n'est envoyée.
- **Domicile** : le temps entre le domicile et l'arrêt habituel n'est pas compté ; le plan le dit.
- **Besoin « Venir avec un·e accompagnant·e »** : les lieux le décrivent en texte libre, il reste donc « à confirmer ».
