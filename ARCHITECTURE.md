# Architecture

## Vue d'ensemble

```
┌─────────────── Flutter (mobile/) ───────────────┐        ┌──────────── API (backend/) ────────────┐
│ features/  écrans par module                     │  HTTPS │ modules/auth       JWT + refresh rotatif│
│ core/api   Dio + intercepteur refresh, modèles   │ ─────► │ modules/profile    profil chiffré, RGPD │
│ core/auth  Riverpod Notifier, stockage sécurisé  │  JSON  │ modules/places     lieux, avis, signal. │
│ design/    tokens, thème, composants accessibles │        │ modules/calendar   planning + conflits  │
│ router     go_router, 5 onglets                  │        │ modules/planner    Freedom Planner      │
└──────────────────────────────────────────────────┘        │ modules/assistant  orchestrateur IA     │
                                                            │ modules/home       tableau de bord      │
                                                            └──────────────┬─────────────────────────┘
                                                                           │ Prisma
                                                                     PostgreSQL 16
```

## Backend

- **Express 4 + TypeScript strict**, validation de toutes les entrées avec **Zod**, erreurs normalisées `{ error: { code, message, fields? } }` en français.
- **Prisma 6 / PostgreSQL** : schéma dans `backend/prisma/schema.prisma`, migrations versionnées dans `prisma/migrations/`.
- Modules indépendants (`src/modules/*`), chacun avec ses routes et sa logique ; logique métier pure testable séparément (`accessibility.ts`, `conflicts.ts`, `intent.ts`, `safety.ts`).
- API versionnée sous `/api/v1`. `GET /health` vérifie la base.
- Redis : non utilisé au MVP (aucun besoin mesuré) ; candidat pour le rate limiting distribué et le cache des recherches.

### Modèle d'accessibilité

Chaque information (`AccessibilityAttribute`) a une **valeur**, un **statut** (`VERIFIED`, `DECLARED`, `UNKNOWN`), une **source** et une **date de vérification**. Le niveau global d'un lieu est calculé (`accessLevel`) :

| Niveau | Règle |
|---|---|
| `unknown` | Aucune information sur l'entrée |
| `not_accessible` | Entrée avec marches (déclaré ou vérifié) |
| `partial` | Entrée OK mais toilettes inconnues ou non adaptées |
| `declared_accessible` | Entrée + toilettes OK, au moins une info seulement déclarée ou vérifiée il y a plus de 18 mois |
| `verified_accessible` | Entrée + toilettes vérifiées depuis moins de 18 mois |

Règle d'or : **jamais « accessible » sans données**. « Partiel » n'est jamais compté comme un besoin satisfait. Une contribution communautaire est toujours « déclarée » et n'écrase jamais une information vérifiée (elle crée un signalement).

### Freedom Planner (`modules/planner`)

1. `intent.ts` analyse l'envie en français (activité, date relative, heure, compagnie, ville). Déterministe et hors ligne.
2. `engine.ts` cherche les lieux et événements candidats, les classe selon les besoins du profil (`matchScore`), écarte ceux qui contredisent un besoin, puis produit 8 étapes, une frise horaire, des alternatives et des avertissements.
3. Les routines du profil et les événements de soins / aide humaine sont **non déplaçables** : l'app signale le conflit et propose de contacter les personnes concernées.
4. `POST /plans/:id/confirm` ajoute la sortie et les trajets au planning. Aucune action externe (réservation, appel) n'est déclenchée.

Hypothèses affichées comme telles : trajet de 45 min et marge d'installation de 30 min (pas de calcul d'itinéraire connecté).

### Assistant (`modules/assistant`)

`safety.ts` (garde-fous : crise, urgence, modification de traitement) → `sensitivity.ts` (catégories sensibles, conversation marquée locale) → `dialog.ts` (dialogue local à contexte chiffré : références, clarifications, modifications) → `tools.ts` (outils typés Zod : lieux, événements, score, brouillons, scénarios, trajet) → fournisseur IA optionnel derrière l'interface `LlmProvider` (`local` par défaut, `anthropic` avec appel d'outils, `openai-compatible`). La réponse d'un modèle externe repasse par les garde-fous.

### Freedom Move (`modules/move`)

`transit.ts` charge l'instantané GTFS compacté (`data/pilot/stan-transit.json.gz`) et calcule par Connection Scan (au plus tôt, ou au plus tard avant une heure). `service.ts` estime l'aller et le retour d'un plan selon le profil : vitesse, marche maximale, marge de correspondance, heure limite. La réponse distingue toujours trajet calculé et accessibilité confirmée.

### Freedom Night (`modules/events`, `importers/events.ts`)

Événements `CultureEvent` importés de DATAtourisme, favoris `EventFavorite`. Le planificateur accepte un `cultureEventId` (lieu virtuel si l'événement n'est relié à aucun lieu connu).

### Freedom Life (`modules/life`) et Freedom Pass (`modules/pass`, `modules/share`)
- Les routines ne sont pas matérialisées : `recurrence.ts` calcule leurs occurrences sur la période demandée et applique les exceptions. `agenda.ts` assemble événements, occurrences, routines du profil et temps de préparation, puis détecte conflits et alertes. Un élément de soin, d'aide, prescrit ou fixe n'est jamais proposé au déplacement.
- `summary.ts` produit le résumé du jour et les rappels ; `ics.ts` exporte et importe l'iCalendar ; `organize.ts` propose des créneaux autour d'une envie (outil Copilot local).
- `share/` gère tous les liens publics (planning, abonnement ICS, carte) : jeton haché, contenu figé chiffré, expiration, révocation, compteur d'accès. Les pages HTML publiques sont montées hors de `/api/v1`.
- Mobile : `features/life` (planning, routines, aides, réglages, partage), `features/pass`, `core/notifications` (rappels locaux), `core/offline` (cache chiffré).

### OpenAPI (`src/openapi.ts`)

Table des opérations reliée aux schémas Zod exportés par les routes, convertie en OpenAPI 3.1 (`z.toJSONSchema`). Un test compare la spécification aux routes Express.

## Mobile

- **Riverpod 3** : `FutureProvider` par ressource, `Notifier` pour l'authentification et les réglages. Pas de nouvelle tentative silencieuse : chaque erreur affiche un message et un bouton « Réessayer ».
- **go_router** : `StatefulShellRoute` à 5 onglets (Accueil, Explorer, Copilot, Planning, Profil), redirections selon l'état de connexion.
- **Dio** : intercepteur qui ajoute le jeton et renouvelle la session une seule fois sur 401.
- **Stockage** : jetons dans `flutter_secure_storage` (Keystore / Keychain), préférences d'affichage dans `shared_preferences`.
- **Carte** : `maplibre_gl` avec les styles OpenFreeMap « liberty » (clair) et « dark » (thème sombre), données OpenStreetMap, sans clé. Marqueurs regroupés par `features/explore/map_cluster.dart` (fonction pure, testée). La liste reste l'accès principal ; la carte est un complément.
- **Design system** : `design/tokens.dart` (palettes clair, sombre, contraste élevé), `design/theme.dart`, `design/widgets/common.dart` (GlassCard, AccessBadge, AsyncView…).

## Choix et limites connues

- Fuseau horaire : le serveur calcule en `Europe/Paris` (variable `TZ`). Un utilisateur dans un autre fuseau verra des textes générés côté serveur (suggestions) dans l'heure de Paris. À traiter avant l'international (Phase 3).
- Notifications push FCM : prêtes, inactives sans projet Firebase ([docs/NOTIFICATIONS_PUSH.md](docs/NOTIFICATIONS_PUSH.md)). Stockage S3 (photos), Redis : prévus, non implémentés.
