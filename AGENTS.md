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

## Décisions notables
- Moteur Freedom Planner **déterministe** plutôt que dépendant d'un LLM : fonctionne hors ligne, testable, aucune donnée sensible envoyée à un tiers.
- Liste avant carte dans Explorer : la carte n'est pas exploitable au lecteur d'écran.
- Données de démo fictives et signalées partout, plutôt que des lieux réels non vérifiés.
