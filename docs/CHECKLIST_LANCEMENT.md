# Liste de lancement de la bêta privée

Rien de cette liste n'est lancé sans l'accord écrit de luca. « Fait » veut dire vérifié dans ce dépôt, pas « en ligne ».

## 1. Décisions de luca

| | Décision | Proposition |
|---|---|---|
| ☐ | Âge minimal : 15 ou 18 ans (`BETA_MIN_AGE`) | 18 ans pour les premiers testeurs |
| ☐ | Qui porte le projet, contact, adresse | Adresse dédiée, une personne remplaçante |
| ☐ | Hébergeur en France et données de santé | À poser au juriste avant tout contrat |
| ☐ | Together ouvert ou fermé au départ | Fermé, tant qu'il n'y a pas deux modérateurs formés |
| ☐ | Durées de conservation | Celles du registre |
| ☐ | Notifications Google | Coupées |

## 2. Avis extérieurs, bloquants

- ☐ Relecture juridique des documents de `docs/juridique/`. **Aucun n'est validé.**
- ☐ Analyse d'impact (`AIPD_BROUILLON.md`) terminée. Des tests techniques ne prouvent pas la conformité au RGPD.
- ☐ Essai avec TalkBack, puis avec un contacteur, par une personne concernée (`TALKBACK_PROTOCOL.md`).
- ☐ Essai sur au moins un vrai téléphone, de l'installation à la suppression du compte.
- ☐ Une vraie sortie de bout en bout, avec un accompagnant prévenu.

## 3. Serveur

- ☐ Hébergement créé (dépense : accord de luca).
- ☐ Secrets neufs, hors du dépôt : `JWT_ACCESS_SECRET`, `JWT_REFRESH_SECRET`, `FIELD_ENCRYPTION_KEY`. **La perte de la clé de chiffrement rend les données illisibles** : deux copies, dans deux endroits.
- ☐ `NODE_ENV=production`, HTTPS, base non exposée.
- ☐ Sauvegarde automatique, puis restauration essayée : `tools/restore/exercise.sh` (fait en local).
- ☐ Mise à niveau essayée sur une copie : `tools/upgrade/exercise.sh` (fait en local, 11 contrôles).
- ☐ Import des lieux pilotes. Aucune donnée de démonstration en production.
- ☐ Alerte si `/health` ne répond plus.

## 4. Application

- ☐ APK de production avec l'adresse du serveur : `mobile/tool/build_beta_apk.sh https://…`, signé avec la clé de bêta.
- ☐ Installée sur un téléphone par-dessus la version précédente, sans perte.
- ☐ Suites GitHub vertes sur le commit livré, dont les cinq suites Android.

## 5. Modération

- ☐ Deux personnes avec le rôle (`npm run set-role`), formées avec `GUIDE_MODERATEUR.md`, quiz fait à deux.
- ☐ Un remplaçant connu en cas d'absence.
- ☐ Conduite à tenir si un mineur est en danger, relue par un professionnel.

## 6. Les cinq premiers testeurs

- ☐ `INFORMATION_TESTEURS.md` complété et remis avant l'inscription.
- ☐ Un code d'invitation par personne (`npm run invite`), à usage limité et révocable.
- ☐ Une personne joignable pendant leur première sortie.
- ☐ Point à une semaine. On n'élargit pas tant qu'un défaut bloquant est ouvert.

## Arrêt immédiat

Fuite de données ; accessibilité annoncée comme confirmée à tort ; action envoyée sans accord ; retour impossible affiché comme possible. Dans ces cas : couper l'inscription (retirer les codes), prévenir les testeurs, suivre `docs/juridique/DROITS_ET_VIOLATIONS.md`.

## Retour en arrière

Les changements de base de ces vagues ajoutent des tables et des colonnes, sans en supprimer. Revenir à la version précédente du serveur ne demande donc pas d'effacer des données ; les nouvelles tables sont ignorées. Répété en local avec `tools/upgrade/exercise.sh` : l'ancien serveur (`40e4fb7`) relit les comptes et crée un plan sur la base migrée (6 contrôles). À refaire sur une copie de la vraie base avant le lancement.
