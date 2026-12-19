# Corrections de l'audit V2 (P0)

_Branche `claude/unlimited-v2`, dérivée du commit audité `bfaafa8`. Dernière mise à jour : 19 décembre 2026._

Toutes les corrections ci-dessous ont un test de non-régression. Les résultats sont ceux d'exécutions réelles dans l'environnement de développement (Node 22, PostgreSQL 16, Flutter 3.38.5).

**Point de départ (avant corrections) :** backend 72/72, Flutter 35/35.
**Après corrections :** backend **97/97** (10 fichiers, 24 s), `tsc --noEmit` OK, Flutter **37/37**, `flutter analyze` 0 problème. Les tests de concurrence (`p0.sessions`, `p0.planner-calendar`) ont été lancés 5 fois de suite : 16/16 à chaque fois.

## Sessions et authentification

| # | Problème | Correction | Fichiers | Tests |
|---|---|---|---|---|
| 1 | Rotation du refresh token non atomique : deux requêtes simultanées pouvaient toutes deux réussir, ou déclencher à tort la révocation de toutes les sessions | Transaction sérialisable + mise à jour conditionnelle (`revokedAt IS NULL`). Une seule requête gagne ; les autres reçoivent `409 refresh_in_progress` pendant 10 s, sans révoquer la session. Une vraie réutilisation (après le délai) révoque la famille de jetons | `auth/sessions.ts`, `auth/routes.ts`, migration `20261219080000` | `p0.sessions` : 6 rafraîchissements simultanés → exactement 1 succès, session toujours valide ; `api.auth-profile` : réutilisation détectée |
| 2 | La déconnexion ne coupait pas le jeton d'accès en cours (valide 15 min) | Le jeton d'accès porte l'identifiant de session (`sid`) ; chaque requête vérifie que la session n'est pas révoquée (`401 session_revoked`) | `lib/auth.ts` | `p0.sessions` : après déconnexion, l'ancien jeton d'accès est refusé |
| 3 | Aucun moyen de voir ou couper ses sessions | `GET /me/sessions`, `DELETE /me/sessions/:id`, `POST /me/sessions/revoke-others`, `POST /me/password` (révoque les autres sessions) | `auth/sessionRoutes.ts`, `app.ts` | `p0.sessions` : liste, révocation, isolation entre comptes (404), changement de mot de passe |

## Freedom Planner

| # | Problème | Correction | Fichiers | Tests |
|---|---|---|---|---|
| 4 | Validation non idempotente : un double appui pouvait créer des doublons dans le planning | Passage `DRAFT → CONFIRMED` conditionnel dans une transaction ; une validation répétée renvoie le plan déjà confirmé | `planner/routes.ts` | 6 validations simultanées → 6 × 200, exactement 3 événements |
| 5 | Le plan était validé tel qu'affiché, même si le planning ou les données du lieu avaient changé | Recalcul complet (besoins, signalements, conflits) à la validation ; si quelque chose a changé, rien n'est ajouté et la nouvelle version est renvoyée (`409 plan_changed`) | `planner/routes.ts`, `planner/engine.ts` | Soin ajouté après l'affichage → 409, 0 événement ; après relecture, validation OK et soin inchangé |
| 6 | Un plan pouvait être présenté comme réalisable alors qu'un besoin indispensable était incompatible | Notion de **besoin indispensable** (`essentialNeeds`, par défaut tous les besoins déclarés). Un besoin indispensable non satisfait n'est jamais compensé : plan `blocked`, sans créneau, non validable | `places/accessibility.ts`, `planner/engine.ts`, `profile/service.ts` | Lieu inaccessible choisi → `blocked`, 422 à la validation ; test unitaire indispensable / secondaire |
| 7 | Plan « à confirmer » validable sans lecture des points ouverts | L'API exige `acknowledgeWarnings: true` ; l'app affiche les points avant de valider | `planner/routes.ts`, `mobile/.../plan_screens.dart` | 409 `confirmation_required` sans accusé de lecture ; test Flutter du dialogue |
| 8 | Les alternatives pouvaient contredire un besoin indispensable | Filtre `compatible` et exclusion des lieux non accessibles | `planner/engine.ts` | Toutes les alternatives sont `compatible` |
| 9 | Changement silencieux de ville : sans résultat local, le planner cherchait partout | Plus de repli : plan bloqué « Aucun lieu … à Nancy », avec la liste des villes où il existe des lieux. L'assistant utilise les villes réellement en base et annonce la ville cherchée | `planner/engine.ts`, `assistant/orchestrator.ts` | Profil à Nancy → bloqué, raison explicite |

## Planning

| # | Problème | Correction | Fichiers | Tests |
|---|---|---|---|---|
| 10 | Un client pouvait marquer un soin ou une aide humaine comme déplaçable | `isFixed` forcé à `true` pour `CARE` et `HUMAN_AID`, à la création et à la modification | `calendar/routes.ts` | `isFixed: false` envoyé → reste `true` |
| 11 | Routine passant minuit : invisible le lendemain matin si commencée la veille ; fin décalée d'une heure lors d'un changement d'heure (+24 h fixes) | Dépliage à partir de la veille ; fin calculée sur la date calendaire du lendemain | `calendar/conflicts.ts`, `planner/engine.ts` | Veille 23:00 → 07:00 visible le dimanche ; nuit du 27 au 28 mars 2027 : fin à 06:00 heure d'été |
| 12 | `apply-slot` acceptait un intervalle inversé, très long, ou déjà occupé | Fin après début, 24 h maximum, nouvelle vérification des conflits (événements et routines) → `409 slot_conflict` | `calendar/routes.ts` | 400 / 400 / 409 / 200 ; refus sur une routine |

## Données d'accessibilité

| # | Problème | Correction | Fichiers | Tests |
|---|---|---|---|---|
| 13 | Une information ancienne, non datée ou contredite était affichée comme fiable | Statut **effectif** : « vérifié » sans date ou de plus de 18 mois → « déclaré » ; « déclaré » de plus de 3 ans → « inconnu (trop ancien) » ; contribution contradictoire → « inconnu (contredit, à revérifier) » sans écraser la donnée ; ascenseur signalé en panne → « inconnu ». Raison affichée sur la fiche lieu | `places/accessibility.ts`, `places/routes.ts`, `places/service.ts`, `mobile/.../place_detail_screen.dart` | `api.places` : contribution contradictoire → contestée, valeur stockée intacte ; tests unitaires existants |
| 14 | Réel et démo mal distingués | Champ `origin` (DEMO, IMPORTED, COMMUNITY, PARTNER), source, identifiant externe, licence, date de collecte ; données de démo masquées par défaut en production (`SHOW_DEMO_DATA`) | `schema.prisma`, migration, `places/service.ts` | Migration appliquée ; recherche paginée testée |

## Configuration

| # | Problème | Correction | Fichiers | Tests |
|---|---|---|---|---|
| 15 | Serveur : rien n'empêchait un déploiement de production avec des réglages de dev | Démarrage refusé en production si : secrets par défaut ou de test, secrets JWT identiques, clé de chiffrement triviale, CORS `*` ou en HTTP | `config.ts` | Vérifié au démarrage (le serveur refuse de démarrer) |
| 16 | App : HTTP et serveur arbitraire possibles dans un build de production | `--dart-define=APP_ENV=prod` : HTTPS obligatoire, hôte dans `APPROVED_HOSTS`, réglage « Serveur » masqué, URL enregistrée ignorée, requêtes vers un autre hôte refusées. Android release : trafic en clair interdit (sauf APK de test explicite) | `mobile/lib/core/settings/env_config.dart`, `api_client.dart`, `app_settings.dart`, `auth_screens.dart` | `env_policy_test.dart` (2 tests) |

## Vie privée et IA

| # | Problème | Correction | Fichiers | Tests |
|---|---|---|---|---|
| 17 | Titres d'événements (ex. « Kiné »), notes, lieux, conversations et plans stockés en clair | Chiffrement AES-256-GCM au repos par une extension Prisma (impossible à oublier dans une route). Les anciennes valeurs en clair restent lisibles | `lib/prisma.ts` | Lecture SQL brute : valeurs `v1.…` ; API : texte clair ; valeur héritée lisible |
| 18 | Risque d'envoi de données sensibles ou d'historique non filtré à une IA externe | Appel externe seulement si : consentement explicite (`aiExternalConsent`, faux par défaut), aucun terme de santé dans le message, budget quotidien non dépassé. Identifiants masqués (e-mail, téléphone, n° de sécurité sociale, IBAN, adresse), historique limité à 6 messages / 4 000 caractères et sans message de santé, contexte réduit à la ville et aux centres d'intérêt (ni nom, ni besoins) | `assistant/privacy.ts`, `assistant/orchestrator.ts`, `providers/index.ts`, table `AiUsage` | Faux fournisseur qui capture la charge utile : 6 tests (sans consentement, masquage, santé, historique, budget, filtres) |
| 19 | Conversations conservées indéfiniment | Purge des conversations inactives depuis `CONVERSATION_RETENTION_DAYS` (90 j par défaut), au démarrage puis toutes les 24 h | `assistant/retention.ts`, `server.ts` | Conversation vieillie de 200 j supprimée, récente conservée |

L'inventaire des données personnelles est dans [SECURITY.md](SECURITY.md#inventaire-des-données-personnelles).

## Limites connues (non corrigées dans ce lot)
- L'app ne propose pas encore d'écran pour activer le consentement IA externe ni pour choisir ses besoins indispensables (l'API les accepte ; par défaut : IA locale et tous les besoins indispensables). Prévu avec le Design V2.
- La détection de termes de santé est une liste de mots : elle bloque par excès plutôt que par défaut, mais ne couvre pas toutes les formulations.
- Les textes de suggestion de conflit sont générés à l'heure de Paris.
- L'APK release est encore signé avec la clé de debug (une clé de production est un secret à créer par vous).
