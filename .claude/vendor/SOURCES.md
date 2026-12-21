# Fichiers vendorisés dans .claude/

| Composant | Source | Version / commit | Licence |
|---|---|---|---|
| Skills Superpowers (14 dossiers de `.claude/skills/` : brainstorming, diagnosing-superpowers, dispatching-parallel-agents, executing-plans, finishing-a-development-branch, receiving-code-review, requesting-code-review, subagent-driven-development, systematic-debugging, test-driven-development, using-git-worktrees, using-superpowers, verification-before-completion, writing-plans, writing-skills) | https://github.com/obra/superpowers | 7.1.0, commit 522986dabe61efd8bee711a6ffe30df679cf6195 | MIT (`licenses/superpowers-MIT.txt`) |
| Skill graphify (`.claude/skills/graphify/`) et hooks associés | `graphify install --project` du paquet PyPI `graphifyy`, https://github.com/Graphify-Labs/graphify | 0.9.131 | Apache-2.0 (`licenses/graphify-LICENSE.txt`) |
| Skill frontend-design | https://github.com/anthropics/skills (`skills/frontend-design`) | commit c82f95bc9d46711013adb11f692bcd915f559ce0 | Apache-2.0 (`licenses/frontend-design-Apache-2.0.txt`) |
| `@playwright/mcp` (non vendorisé, `npx`) | https://github.com/microsoft/playwright-mcp | 0.0.88 | Apache-2.0 |
| `@openai/codex` (non vendorisé, npm global) | https://github.com/openai/codex | 0.179.0 | Apache-2.0 |
| Context7 (service distant) | https://mcp.context7.com/mcp | serveur 4.9.15 au moment du test | — |

Mise à jour : recopier les dossiers depuis la source, puis lancer `bash scripts/claude/verify-tools.sh`. Pour graphify : changer la version figée dans `.claude/hooks/session-start.sh` (GRAPHIFY_VERSION) et `scripts/claude/graphify-mcp.sh` (VERSION), puis `graphify install --project` (et rétablir l'enveloppe `graphify-guard.sh` dans `.claude/settings.json`).
