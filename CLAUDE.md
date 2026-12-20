# CLAUDE.md — UNLIMITED

App mobile d'autonomie pour personnes en situation de handicap. Backend `backend/` (Node 22, TypeScript, Express, Prisma, Postgres), app `mobile/` (Flutter). Voir `README.md`, `ARCHITECTURE.md`, `ACCESSIBILITY.md`, `SECURITY.md`, `AGENTS.md`.

## Règles du projet
- Répondre en français.
- Ne jamais inventer de résultats de tests ni de données d'accessibilité. Les données de démonstration restent fictives et marquées `isDemo`.
- Demander l'accord de luca avant toute dépense, mise en production, fusion de branche ou envoi de données sensibles à un service externe.
- Commandes : `cd backend && npm test` / `npm run typecheck` ; `cd mobile && flutter test`.

## Outils de développement intégrés (sans /plugin)

État testé et détails : `docs/CLAUDE_TOOLS.md`. Vérification à tout moment : `bash scripts/claude/verify-tools.sh`.

| Outil | Où | Usage |
|---|---|---|
| Superpowers | `.claude/skills/` (14 skills) + injection au démarrage | Brainstorming → `writing-plans` → `executing-plans` / `subagent-driven-development`, `test-driven-development`, `systematic-debugging`, `verification-before-completion`. « superpowers:X » = skill X de ce dépôt. |
| Graphify | `.claude/skills/graphify`, MCP `graphify`, hooks PreToolUse | Graphe de code local (AST, hors ligne) dans `graphify-out/` (ignoré par git, reconstruit au démarrage). |
| Context7 | MCP `context7` (HTTP distant) | Documentation à jour des bibliothèques (`resolve-library-id` puis `query-docs`). Hôte `mcp.context7.com` autorisé ; définir `CONTEXT7_API_KEY` pour éviter le quota anonyme. |
| Frontend Design | `.claude/skills/frontend-design`, agent `design-reviewer` | Qualité visuelle ; transposer les principes web au Flutter, avec les tokens de `mobile/lib/design/`. |
| Codex | agent `codex-reviewer` (CLI `codex`) | Revue indépendante. Nécessite `CODEX_API_KEY` et l'accès à `api.openai.com`. |
| Playwright | MCP `playwright`, skill `web-e2e-playwright`, agent `e2e-web-tester` | Tests navigateur (Chromium préinstallé du conteneur cloud). |

### graphify
- Quand `graphify-out/graph.json` existe, interroger le graphe avant de chercher dans le code : `graphify def NOM`, `graphify callers NOM`, `graphify callees NOM`, `graphify importers FICHIER`, `graphify outline FICHIER`, `graphify query "<question>"`, `graphify path "<A>" "<B>"`, `graphify explain "<concept>"`. Ne lire les fichiers bruts qu'aux lignes indiquées. Mettre cette règle dans le prompt de tout sous-agent qui explore le code.
- Après une modification de code : `graphify update .` (AST seulement, aucun coût API). Garder `GRAPHIFY_BACKEND=none` : aucune extraction sémantique par un LLM externe (données de santé possibles dans les docs).
- Le graphe ne couvre que le code (TS, Dart, Kotlin, Swift…) et le Markdown ; les `.sql` Prisma ne sont pas indexés.
- `/graphify` lance la skill complète.
