# Vague 8 : scénarios du quotidien, constats et plan de repli

Tests : `backend/tests/w8.scenarios.test.ts` (lieux, événements et réseau fictifs), `mobile/test/wave8_home_plan_test.dart`. Les 46 cas de `w7.wheelchair.test.ts` restent en place.
« Avant » : observé en lançant le code d’origine, avec les lieux pilotes et l’horloge fixée au 8 janvier 2027.

## Scénarios

| Scénario | Attendu | Observé avant | Après | Test |
|---|---|---|---|---|
| Concert, aucun événement connu | Le dire | 20:00 à 23:00 affiché sans réserve | « Aucun événement connu dans ce lieu ce jour-là », à confirmer | S01 |
| Restaurant | Table à réserver, heures d’ouverture inconnues | Heures d’ouverture non évoquées | Constat « manquant », le plan peut rester prêt | F04, S02 |
| Soirée étudiante | Bar ou club, le soir, retour de nuit | Type non reconnu | 21:00 à 01:00, absence de retour en bus signalée | S03 |
| Cinéma, musée | Séance ou billet | « Réserver une table » | Séance ou billet, heure inconnue dite | S02 |
| Shopping | Rien à réserver | « Réserver une table » | Horaires du magasin à vérifier | S02 |
| Voyage avec nuit | Retour le lendemain, durée réaliste | Retour le jour même à 19:00, trajet de 45 min pour Lyon | Fin à 11:00 le dernier jour, durée selon la distance ; ni chambre, ni train, ni route promis | S05 |
| Voyage à la journée | Aller-retour le jour même | Non reconnu | 10:00 à 17:00 | S06 |
| Sortie entre amis | Bar ou restaurant, groupe | Non reconnue ; « ce week-end » donnait un hôtel | 19:00, réservation pour le groupe | S04 |
| « samedi après-midi » | 15:00 | 12:30 | 15:00 | S02 |
| « pendant 3 h » | Durée | Début à 03:00 | Durée de 3 h | relevé manuel |
| « samedi soir à minuit » | Nuit de samedi à dimanche | Heure ignorée | Bon jour, préparation la veille | S07 |
| Accompagnement | Présence et place à prévoir | Place demandée seulement | Présence à confirmer, version sans aide encadrée | S08, R04 |
| Titre « demain » | Une vraie date | « · demain » restait affiché les jours suivants | Date complète | S09 |

## Constats d’un plan

| État | Ce qu’il contient |
|---|---|
| Vérifié | Besoin contrôlé sur place et daté ; planning enregistré sans conflit |
| Incertain | Déclaré, ancien, contesté, partiel ; horaires théoriques ; durée estimée |
| Manquant | Aucune information, ou disponibilité que l’application ne connaît pas |
| Obstacle | Besoin non satisfait, signalement bloquant, pas de retour, engagement non déplaçable |

Une information indispensable manquante est dite en tête du plan. Les plans enregistrés avant la vague 8 s’affichent comme avant.

## « Un imprévu ? »

| Cas | Comportement vérifié | Test |
|---|---|---|
| Transport, lieu ou aide | Solutions recalculées sur les données en base, plan et planning intacts | R01, R04, R10 |
| Après validation | Un brouillon ; l’ancien plan n’est annulé qu’à la validation du nouveau, d’un seul coup | R02, R11 |
| Deux imprévus | Solutions combinées seulement | R03 |
| Soin qui chevauche | Solution écartée, et c’est dit ; soin jamais déplacé | R05, R06 |
| Lieu supprimé | Traité comme indisponible | R07 |
| Aucune solution | Dit, avec reporter ou annuler | R08 |
| Plan passé, annulé, autre compte | 409, 409, 404 | R09 |
| Accord retiré | Constats, phrase de tête, choix de repli et soins cités effacés | F05 |

L’aide est considérée comme indispensable quand la personne ne l’a pas précisé.

## Horaires de transport

- Période couverte, « expire bientôt » (14 jours ou moins) et « périmé » : dits sur l’accueil et dans le trajet. Périmé : aucun trajet calculé (T01 à T03).
- TCL absent : dit sur l’accueil pour Lyon, dans le trajet et dans la source des horaires (T04, H03).
- STAN : 40 trajets calculés avec le code d’origine, comparés un à un ; identiques (T05). À refaire quand le fichier STAN change : le test échoue exprès.

## Performances

Machine locale partagée (charge d’environ 1,1), `NODE_ENV=production`, 6 945 lieux, 206 événements, compte à Lyon, `tools/load/mesure.mjs`, 30 requêtes une à une. Avant et après mesurés tour à tour, trois fois. Médianes en ms.

| Geste | Avant | Après |
|---|---|---|
| Accueil, sans sortie | 47,9 / 45,5 / 45,2 | 46,1 / 44,1 / 45,6 |
| Accueil, 3 sorties | 45,5 / 44,7 / 43,1 | 45,5 / 45,3 / 46,9 |
| Création d’un plan | 192,9 / 179,0 / 173,5 | 184,2 / 181,4 / 185,4 |

L’accueil n’est pas mesurablement plus lent, mais il ne passe pas sous les 42 ms de la vague 7 : ici, le code d’origine donne déjà 43 à 48 ms. L’essentiel du temps est le classement de tous les lieux de la ville.

## Non vérifiable ici

- Parcours sur émulateur : mis à jour, non lancés dans cet environnement.
- TalkBack, contacteur et lecture à voix haute sur un vrai téléphone.
- Horaires TCL réels (fichier absent), retards, pannes et ascenseurs en temps réel.
- Heures d’ouverture, disponibilité des tables, chambres, billets, taxis et transports adaptés.
- Accessibilité réelle des lieux et des trajets.
