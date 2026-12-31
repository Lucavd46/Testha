# Déploiement de la bêta privée

Objectif : rendre l'API joignable en HTTPS depuis un vrai téléphone (Galaxy A56) pour une poignée de testeurs invités, au moindre coût, sans exposer les données sensibles.

## Architecture retenue (recommandée)

| Élément | Choix | Pourquoi |
|---|---|---|
| API | Scaleway **Serverless Containers**, région Paris (`fr-par`) | Société française, données en France, HTTPS automatique, mise en veille quand inutilisée (quota gratuit de 400 000 Go-s et 200 000 vCPU-s par mois) |
| Base | Scaleway **Serverless SQL Database** (PostgreSQL), Paris | Paiement à l'usage, calcul non facturé au repos, sauvegardes 7 jours incluses, TLS |
| Images | Scaleway Container Registry, espace **privé** | L'image contient les données pilote, rien de personnel |
| Déploiement | Workflow GitHub `Déployer la bêta` (manuel) | Rien n'est mis en ligne sans clic |

> **Rien n'est en ligne. Ne rien créer avant la réponse du juriste sur l'hébergement de données de santé** ([question 2](juridique/README.md)). Les produits « serverless » ci-dessus ne figurent pas dans la liste HDS lue chez Scaleway.

### Coût (tarifs hors taxes lus le 30/12/2026)

| Réglage | Calcul | Par mois |
|---|---|---|
| Serveur en veille quand il ne sert pas (`min_scale=0`) | 400 000 Go-s et 200 000 vCPU-s gratuits, soit environ 99 h d'activité à 0,56 vCPU. Base : 0,13572 €/vCPU-h utilisée et environ 0,20 €/Go | 0 à quelques euros |
| Serveur toujours prêt (`min_scale=1`) | 1 Go et 0,56 vCPU : 0,000002 €/Go-s et 0,00001 €/vCPU-s après le quota | **environ 17 €, au-dessus du plafond de 15 €** |
| Base active sans arrêt (1 vCPU) | 0,13572 € × 730 h | **environ 99 €** |

Conséquences : garder `min_scale=0`, et ne brancher **aucune surveillance qui appelle la base régulièrement**, car elle l'empêcherait de se mettre en veille. Créer une alerte de budget à 10 € avant tout le reste. Sources : [serverless](https://www.scaleway.com/en/pricing/serverless/), [bases](https://scaleway.com/en/pricing/managed-databases), [hausse de juin 2026](https://www.scaleway.com/en/blog/a-transparent-update-on-scaleway-pricing/). À confirmer dans l'estimateur avant création.

## Ce que fait le serveur au démarrage

`backend/docker-entrypoint.sh` :
1. `prisma migrate deploy` (verrou consultatif désactivable par `PRISMA_SCHEMA_DISABLE_ADVISORY_LOCK=1` pour les bases avec pooler) ;
2. import des données pilote (lieux, événements) **seulement si elles ont changé** (empreinte stockée dans la table `AppMeta`) : un réveil ne refait pas l'import ;
3. démarrage de l'API.

En production, le serveur refuse de démarrer si : secrets par défaut ou identiques, clé de chiffrement triviale, CORS `*` ou en HTTP, **connexion à la base sans TLS** (`sslmode=require` exigé, sauf `DATABASE_TLS_OPTIONAL=true` pour un réseau privé).

## Bêta privée : code d'invitation

`BETA_INVITE_CODE` (12 caractères minimum) : l'inscription exige ce code ; la connexion non. L'app interroge `GET /api/v1/auth/config` et affiche le champ « Code d'invitation ». Comparaison en temps constant ; tentatives limitées par le rate limiting de l'authentification (30 / 15 min).

Depuis la vague 8, deux variables facultatives : `BETA_INVITE_ONLY=true` exige un code même sans code commun (invitations personnelles, `npm run invite`), et `BETA_MIN_AGE` fixe l'âge minimal déclaré. En production, le serveur impose 18 ans, quel que soit ce réglage. Le workflow `deploy-beta.yml` transmet les deux.

## Mise en place (une seule fois)

1. **Compte Scaleway** (carte bancaire requise) ; projet dédié « unlimited-beta ».
2. **Base** : console > Serverless SQL Databases > Créer, région Paris, nom `unlimited`, vCPU min 0, max 1. Récupérer la chaîne de connexion et vérifier qu'elle se termine par `?sslmode=require`.
3. **Clé API** : IAM > Applications > créer une application « github-deploy » avec les droits `ContainersFullAccess`, `ContainerRegistryFullAccess` sur le projet ; générer une clé API.
4. **Secrets GitHub** (Settings > Secrets and variables > Actions) :

| Secret | Valeur |
|---|---|
| `SCW_ACCESS_KEY`, `SCW_SECRET_KEY` | clé API de l'étape 3 |
| `SCW_DEFAULT_PROJECT_ID`, `SCW_DEFAULT_ORGANIZATION_ID` | identifiants du projet et de l'organisation |
| `DATABASE_URL` | chaîne de l'étape 2 (avec `sslmode=require`) |
| `JWT_ACCESS_SECRET`, `JWT_REFRESH_SECRET` | deux valeurs différentes : `openssl rand -hex 32` |
| `FIELD_ENCRYPTION_KEY` | `openssl rand -hex 32` — **à sauvegarder hors ligne** : sans elle, les données chiffrées sont perdues |
| `BETA_INVITE_CODE` | code à transmettre aux testeurs (ex. `openssl rand -base64 12`) |

5. Actions > **Déployer la bêta** > Run workflow. Le résumé affiche `API_URL` et `APPROVED_HOSTS`. Le workflow lance `deploy/smoke-test.mjs` (santé, HSTS, refus sans code, inscription, doublon, connexion, mauvais mot de passe, route protégée, renouvellement, suppression du compte de test) et vérifie que HTTP en clair est refusé.

## APK relié au serveur

```bash
cp /mnt/project-files/unlimited/signing/key.properties mobile/android/   # clé de bêta stable
cd mobile && tool/build_beta_apk.sh https://<adresse-du-conteneur>
```

`APP_ENV=prod` : HTTPS obligatoire, hôte unique approuvé, réglage « Serveur » masqué, HTTP en clair interdit par le manifeste.

Gestion réseau de l'app : réveil du serveur dès l'écran de connexion (`/health`), bandeau « Serveur injoignable » avec « Réessayer », deux nouvelles tentatives automatiques (2 s puis 5 s) seulement quand la requête n'a pas atteint l'API (coupure réseau, 502/503/504 de la passerelle), messages distincts pour délai dépassé, certificat invalide, 429 et 5xx.

## Revenir en arrière en moins de 30 minutes

1. Reprendre l'image précédente (étiquetée par commit dans le registre) : `scw container container update <id> image=<registre>/api:<commit précédent>`, puis `redeploy`. La base n'est pas touchée : l'ancien serveur ignore les nouvelles colonnes.
2. Si les données sont abîmées : restaurer la sauvegarde de la veille dans une **nouvelle** base, puis changer `DATABASE_URL`. Ne pas écraser l'ancienne.
3. Vérifier avec `node deploy/smoke-test.mjs`.

Répété en local, voir [CHECKLIST_LANCEMENT.md](CHECKLIST_LANCEMENT.md#retour-en-arrière). À refaire et chronométrer chez l'hébergeur avant le premier testeur.

## Option gratuite (non retenue par défaut)

Render (Francfort, offre gratuite) + Neon (PostgreSQL gratuit, Francfort) : `render.yaml`. 0 €, mais sociétés américaines (CLOUD Act), réveil d'environ une minute après 15 minutes d'inactivité, et la base gratuite de Render est supprimée après 30 jours (d'où Neon).

## Exploitation

- Journaux : console Scaleway > conteneur > Logs (pino, sans corps de requête ni jetons).
- Redéployer : relancer le workflow. Les migrations sont idempotentes.
- Fermer la bêta : supprimer le conteneur, la base et le registre dans la console.
