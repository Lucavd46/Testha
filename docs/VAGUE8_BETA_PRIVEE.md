# Vague 8 : bêta privée

Point de départ : `40e4fb7` (PR #15 fusionnée). Serveur relancé avant tout changement : 388/388.

## Audit de départ

**P0** : empêche d'inviter le premier testeur. **P1** : gêne sérieuse pendant la bêta. **P2** : amélioration.

| N° | Priorité | Constat | Origine |
|---|---|---|---|
| A1 | P0 | L'inscription fait accepter une politique que l'application ne montre pas | E4, M15 |
| A2 | P0 | Aucun âge demandé à l'inscription | E5 |
| A3 | P0 | Le retrait d'un accord efface la preuve qu'il avait été donné | E6 |
| A4 | P0 | Marche maximale, préparation, arrêt habituel et heure de retour ne sont ni couverts ni effacés | E7 |
| A5 | P0 | Un seul code d'invitation pour tout le monde : impossible d'en couper un sans couper tous les autres | code |
| A6 | P0 | Mot de passe oublié : le compte est perdu, sans export ni suppression possible | E13 |
| A7 | P0 | Aucun moyen de signaler un bug ou un obstacle depuis l'application | code |
| A8 | P0 | Avis juridique, hébergeur, responsable et contact, deux modérateurs, essais sur téléphone et TalkBack | hors code |
| A9 | P1 | L'export passe par le presse-papiers et montre l'identifiant interne du modérateur | E14, M16 |
| A10 | P1 | Avis et descriptions de signalement visibles avant relecture | E19 |
| A11 | P1 | L'auteur d'un signalement ne sait jamais qu'il a été traité ; motif facultatif dans l'API | E10 |
| A12 | P1 | Un plan mélange vérifié, incertain, manquant et obstacle dans le même texte | code |
| A13 | P1 | Transport, aide ou lieu indisponible : rien ne propose de solution de repli | code |
| A14 | P1 | Accueil : longue liste, « Aujourd'hui » et « Résumé » se répètent, rien sur ce qu'il reste à confirmer | audit v7 |
| A15 | P1 | Together : décisions du groupe dispersées, invitations envoyées peu visibles | code |
| A16 | P1 | Sessions et liens expirés jamais effacés de la base | E12 |
| A17 | P1 | Aucun parcours joué sur deux téléphones en même temps | tests |
| A18 | P1 | Coupure réseau et session expirée : jamais jouées sur émulateur | tests |
| A19 | P2 | Libellés abrégés à 200 %, « (s) » restants, titre du plan répété | audit v7 |
| A20 | P2 | Réexamens et files de lieux sans prise en charge | vague 7 |
| A21 | P2 | Mentions et licences absentes de l'application | E20 |

## Où en est chaque constat (27 décembre 2026)

« Automatique » : test joué sur ordinateur. « Émulateur » : Android 14 dans GitHub, avec la vraie API et PostgreSQL. « Téléphone » : jamais fait à ce jour.

| N° | État | Preuve |
|---|---|---|
| A1 | Développé, automatique, émulateur. **Texte provisoire, à relire par un juriste** | « Vos données » avant l'inscription ; `w8.accounts.test.ts`, captures `a01`, `b01` |
| A2 | Développé, automatique, émulateur. Âge déclaré, pas vérifié. 15 par défaut, à trancher | `BETA_MIN_AGE` |
| A3 | Développé, automatique | Historique des accords, gardé après retrait |
| A4 | Développé, automatique | Liste `COVERED` de `profile/consentText.ts` |
| A5 | Développé, automatique | Une invitation par personne, révocable : `npm run invite` |
| A6 | Développé, automatique, émulateur (`beta_test.dart`, capture `b111`). Le code est remis à la main par l'équipe : aucun e-mail n'est envoyé | `npm run reset-code` |
| A7 | Développé, automatique, émulateur (`beta_test.dart`, capture `b109`) | « Donner mon avis », `w8.feedback.test.ts` |
| A8 | **Bloqué, hors code** | Voir `CHECKLIST_LANCEMENT.md`, parties 1, 2 et 5 |
| A9 | Développé, automatique | Export en fichier, sans l'identifiant du modérateur |
| A10 | Développé, automatique | Textes visibles après relecture seulement |
| A11 | Développé, automatique | « Mes signalements » ; un refus se conteste (F14) |
| A12, A13 | Développé, automatique, émulateur | Constats, solutions de repli, « J'ai un imprévu » (F8 à F10) |
| A14 | Développé, automatique, émulateur | Accueil |
| A15 | Développé, automatique, émulateur | Sorties à plusieurs (F11) |
| A16 | Développé, automatique | `auth/retention.ts` ; durées à valider |
| A17 | **Émulateur** : deux téléphones virtuels en même temps, deux comptes | Suite `duo`, captures `a01` à `b13` |
| A18 | **Émulateur** : coupure réseau et session fermée | Suite `duo`, captures `b04`, `b11` ; suite `recette` |
| A19 | Corrigé, automatique : aucun titre ni nom de champ abrégé à 200 % sur 320 dp | `wave8_audit_test.dart` |
| A20 | Développé, automatique, émulateur | `moderation_workspace_test.dart` |
| A21 | Développé, automatique. Éditeur et hébergeur à compléter | « Mentions et licences » |

## Défauts trouvés pendant la recette (F15)

| Gravité | Défaut | État |
|---|---|---|
| Grave | Application relancée sans réseau pendant une sortie : l'accueil n'affichait que « Pas de connexion », le déroulé gardé sur le téléphone était inaccessible | Corrigé, test écrit avant la correction |
| Grave | Une sortie qui venait de commencer pouvait disparaître si une réponse ancienne arrivait après | Corrigé, test écrit avant la correction |
| Moyenne | Deux appuis très rapides construisaient deux plans. Le même manque existait dans 25 fonctions d'enregistrement | Corrigé partout, test sur la création de plan |
| Moyenne | « dans 6 jours » était compris comme aujourd'hui, sans le dire | Corrigé, avec « dans une semaine » et « samedi en huit » |
| Moyenne | En voyage, la date du jour du téléphone pouvait être refusée comme future (notes au lieu, signalements) | Corrigé |
| Légère | Une question à choix unique avant de signaler un lieu | Supprimée |

Aucune fuite entre comptes, aucune confirmation injustifiée d'accessibilité, aucune action externe sans accord et aucun retour impossible présenté comme possible n'a été vu dans ces essais. Cela ne prouve pas qu'il n'y en a pas.

## Récit joué par la suite `recette`

Un seul émulateur, en deux temps séparés par un arrêt forcé de l'application (`mobile/tool/e2e_recette.sh`) :

1. Pixel 7 (1080 × 2400), thème sombre, clavier ouvert, double appui, bouton retour du téléphone, réponse du lieu, vote, soirée qui finit le lendemain, notifications refusées puis acceptées, retard, solution choisie, rappels sans doublon, mode avion, étape cochée sans réseau.
2. Relance sans réseau sur un écran de 360 × 640 dp, étape gardée, retour du réseau, texte à 200 %, bilan, session fermée ailleurs, second compte sans accord : trajet inconnu dit, code de groupe révoqué refusé, aucune trace du premier compte.

L'amie et le second compte agissent par l'API. L'usage de deux applications en même temps est joué par la suite `duo`.

## Mise à niveau et retour en arrière

`tools/upgrade/exercise.sh`, joué en local : l'ancienne version (`40e4fb7`) crée un compte, des besoins, deux plans, un favori et un signalement ; la version actuelle migre la base et relit tout (11 contrôles) ; l'ancien serveur, relancé sur la base migrée, fonctionne encore (6 contrôles).

## Verdict

APK de test : construit depuis `eb0b0a0`, signé avec la clé de bêta, jamais installé sur un téléphone. Il démarre en mode essai sans serveur ; pour un vrai compte, il lui faut l'adresse d'un serveur UNLIMITED (API, PostgreSQL, clés).


**Prête pour un essai accompagné par luca, sur un téléphone, avec un serveur de test. Pas encore prête à accueillir un testeur extérieur.**

Ce qui bloque n'est plus dans le code : relecture juridique et analyse d'impact, hébergement, responsable et contact, deux modérateurs si Together ouvre, essai sur un vrai téléphone, essai avec TalkBack et un contacteur. La liste complète est dans `CHECKLIST_LANCEMENT.md`.

Limites à dire aux testeurs : ni temps réel, ni ascenseurs, ni horaires d'ouverture complets, ni transports de Lyon.

## Vague 9 du dépôt, après la bêta

1. Corriger ce que diront les cinq premiers testeurs, avant toute nouveauté.
2. Essais TalkBack et contacteur, puis corrections.
3. Horaires d'ouverture et données TCL, dès que les fichiers sont disponibles.
4. Notifications Google, si luca les accepte.
5. iPhone.
