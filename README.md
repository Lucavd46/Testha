# SEUIL. Sortir, et rentrer, en confiance.

Application mobile pour préparer une sortie à Nancy en fauteuil ou à mobilité réduite, de la porte de chez soi jusqu'au retour. Pour chaque maillon, SEUIL dit ce qui est vérifié, ce qui est seulement déclaré et ce qu'on ne sait pas. **Une accessibilité inconnue n'est jamais présentée comme garantie.**

> **État au 30/12/2026 : rien n'est en ligne, aucun testeur invité.** Bêta prévue pour des adultes, sur invitation. SEUIL est la suite d'UNLIMITED : les identifiants techniques gardent l'ancien nom. Together, Life et Admin existent dans le code et sont fermés.
>
> Avant toute mise en ligne : [liste de lancement](docs/CHECKLIST_LANCEMENT.md). Essai sur téléphone : [protocole](docs/TALKBACK_PROTOCOL.md). Vraies sorties : [carnet](docs/CARNET_3_SORTIES.md). Relevés sur place : `tools/terrain/releve.html` puis `npm run import:terrain`.

![Captures](docs/screenshots/02-home.png)

## Contenu du dépôt

| Dossier | Rôle |
|---|---|
| `backend/` | API Node.js 22 + TypeScript + Express + Prisma + PostgreSQL |
| `mobile/` | Application Flutter (Riverpod, go_router, MapLibre) |
| `docs/screenshots/` | Captures prises par le test de bout en bout (app web ↔ API réelle) |
| `docker-compose.yml` | PostgreSQL + API |
| `.github/workflows/ci.yml` | Tests backend, analyse et tests Flutter, APK, image Docker |

## Démarrage rapide

### 1. API

Prérequis : Node.js 22, PostgreSQL 16 (ou Docker).

```bash
cd backend
cp .env.example .env           # puis remplacer les secrets (openssl rand -hex 32)
npm install
npx prisma migrate deploy      # crée les tables
npm run db:seed                # données de démonstration fictives + compte démo
npm run dev                    # http://localhost:3000/health
```

Avec Docker :

```bash
cp .env.example .env           # renseigner les 3 secrets
docker compose up --build
docker compose exec api npx tsx prisma/seed.ts
```

Compte de démonstration : `demo@unlimited.app` / `DemoUnlimited2026` (créé par le seed, à ne jamais utiliser en production).

### 2. Application mobile

Prérequis : Flutter 3.38 (stable).

```bash
cd mobile
flutter pub get
flutter run --dart-define=API_URL=http://10.0.2.2:3000   # émulateur Android → API locale
```

Sur un téléphone réel, l'adresse du serveur se règle aussi depuis l'écran de connexion (« Serveur : … »), par exemple `http://192.168.1.20:3000`.

### Données réelles (Nancy / Vandœuvre-lès-Nancy)

```bash
cd backend
npm run import:pilot        # importe backend/data/pilot/nancy.json (Acceslibre + OpenStreetMap)
npm run import:events       # importe backend/data/pilot/nancy-events.json (sorties DATAtourisme)
# Les horaires STAN (backend/data/pilot/stan-transit.json.gz) sont lus directement par l'API.
npm run set-role -- email@exemple.fr MODERATOR   # donne le rôle modérateur
npm run reset-age -- email@exemple.fr            # Together : âge déclaré par erreur, à redemander
```

Sources, licences et limites : [DATA_SOURCES.md](DATA_SOURCES.md). Dans l'app, Explorer sépare **Réels** et **Démo**.

### 3. APK de test

```bash
cd mobile
ORG_GRADLE_PROJECT_allowCleartext=true flutter build apk --release --split-per-abi
# → build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

`allowCleartext` autorise HTTP pour joindre une API locale : **à réserver aux tests**, la production doit être en HTTPS. L'APK est signé avec la clé de debug (non publiable sur un store).

### 4. Tests

```bash
cd backend && npm test          # nécessite une base PostgreSQL « unlimited_test »
# Spécification OpenAPI 3.1 : GET http://localhost:3000/api/v1/openapi.json
cd mobile && flutter analyze && flutter test
```

## Phase 3 : Freedom Life et Freedom Pass

- **Planning de vie** : routines récurrentes avec exceptions, aides humaines et leurs disponibilités déclarées, conflits détectés avec une proposition (jamais sur un soin prescrit), rappels locaux, consultation hors ligne, import/export iCalendar, partage sélectif révocable.
- **Freedom Pass** : carte de besoins partagée par QR code temporaire, avec aperçu, expiration et révocation immédiate. Aucune information médicale n'est partagée automatiquement.
- Variable facultative `PUBLIC_BASE_URL` : adresse publique utilisée dans les liens partagés (sinon l'adresse de la requête).

Détail : [P3_CHANGES.md](P3_CHANGES.md).

## Vague 5 : essayer sans serveur

« Essayer sans compte », sur l'écran de connexion, ouvre l'application avec des données fictives embarquées (absent des versions de production). Accord explicite pour les besoins, brouillons du Copilot, veille des sources, essais de charge et de restauration : [docs/VAGUE5.md](docs/VAGUE5.md).

Notifications push par Google et transports TCL de Lyon : code prêt, inactifs tant que luca n'a pas créé les comptes. Étapes : [docs/NOTIFICATIONS_PUSH.md](docs/NOTIFICATIONS_PUSH.md) et [docs/TRANSPORTS_LYON.md](docs/TRANSPORTS_LYON.md).

## Assistant IA

Par défaut, le Freedom Copilot fonctionne **en local, sans service externe** (`AI_PROVIDER=local`). Il s'appuie sur des outils typés : lieux, sorties réelles, Freedom Score, brouillons de plans, scénarios, trajets STAN. Il garde le contexte entre les messages, pose des questions quand il manque une information, et applique les garde-fous médicaux. Des adaptateurs `anthropic` et `openai-compatible` existent pour les questions ouvertes ; ils n'ont **pas** été testés contre un service réel (aucune clé fournie). Les données sensibles du profil ne leur sont jamais envoyées.

## Documentation

[P3_CHANGES](P3_CHANGES.md) · [DEPLOYMENT](docs/DEPLOYMENT.md) · [PRIVACY_BETA](docs/PRIVACY_BETA.md) · [P2_CHANGES](P2_CHANGES.md) · [DATA_SOURCES](DATA_SOURCES.md) · [ARCHITECTURE](ARCHITECTURE.md) · [ROADMAP](ROADMAP.md) · [AGENTS](AGENTS.md) · [ACCESSIBILITY](ACCESSIBILITY.md) · [SECURITY](SECURITY.md) · [TEST_REPORT](TEST_REPORT.md) · [PROGRESS](PROGRESS.md)
