# Organisation de l'équipe (agents)

Le brief demandait une équipe multi-agents. Ce MVP a été réalisé **par un seul agent Claude** qui a joué successivement chacun des rôles ci-dessous (pas de sous-agents lancés en parallèle). Chaque rôle a laissé des livrables vérifiables.

| Rôle | Livrables | Où |
|---|---|---|
| Product Manager | Périmètre MVP, roadmap, modèle économique | `ROADMAP.md`, `PROGRESS.md` |
| UX Researcher | Parcours : onboarding sans diagnostic, Freedom Planner en 8 étapes, alternatives aux gestes | `ACCESSIBILITY.md`, `mobile/lib/features/onboarding` |
| UI Designer | Design system (tokens, 4 palettes, GlassCard, badges) | `mobile/lib/design/` |
| Mobile Developer | App Flutter complète connectée à l'API | `mobile/lib/` |
| Backend Developer | API Express, auth, logique métier | `backend/src/` |
| Database Architect | Schéma Prisma, index, migrations | `backend/prisma/` |
| AI Engineer | Analyse d'intention, moteur Freedom Planner, orchestrateur, interface fournisseur | `backend/src/modules/planner`, `assistant` |
| Accessibility Expert | Tests de guidelines natives, contraste, texte 200 % | `mobile/test/`, `ACCESSIBILITY.md` |
| Security Engineer | Chiffrement, JWT, rate limiting, RGPD | `SECURITY.md`, `backend/src/lib/` |
| QA Engineer | 72 tests backend, 35 tests Flutter, test de bout en bout | `TEST_REPORT.md` |
| DevOps Engineer | Dockerfile, docker-compose, GitHub Actions | `docker-compose.yml`, `.github/workflows/ci.yml` |
| Lead Developer | Intégration, revue, correction des défauts trouvés | historique git |

## Phase 2 « Freedom Intelligence »
Même organisation : **un seul agent Claude**, qui a tenu successivement les six rôles demandés (architecture, Copilot, Night, Move, UX/UI, QA), sans sous-agents parallèles. Deux tentatives de sous-agents de recherche ont échoué (limite de débit 429) ; la recherche a été faite directement. Livrables par rôle : [P2_CHANGES.md](P2_CHANGES.md).

## Phase 3 « Freedom Life & Community » (lot 1)
Toujours **un seul agent Claude**, sans sous-agents : les rôles Freedom Life, Freedom Pass et Sécurité/QA modifiaient les mêmes fichiers (schéma Prisma, routeur, dépôt mobile), et des agents parallèles se seraient marché dessus. Les agents 3 à 6 (Together, Admin, Horizon 3.0, Lyon) attendent la validation des parcours Life et Pass, comme demandé. Détail : [P3_CHANGES.md](P3_CHANGES.md).

## Bêta privée et F8 à F30
Quatre agents en parallèle au début de la bêta privée, chacun dans sa copie du dépôt : ils épuisaient la limite d'usage. La suite, F8 à F30 comprise, a été faite par un seul agent, vague après vague. Reprise du travail : [docs/CONTINUITE.md](docs/CONTINUITE.md).

## Décisions notables
- Moteur Freedom Planner **déterministe** plutôt que dépendant d'un LLM : fonctionne hors ligne, testable, aucune donnée sensible envoyée à un tiers.
- Liste avant carte dans Explorer : la carte n'est pas exploitable au lecteur d'écran.
- Données de démo fictives et signalées partout, plutôt que des lieux réels non vérifiés.
