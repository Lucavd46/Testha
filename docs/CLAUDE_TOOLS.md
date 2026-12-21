# Outils de développement Claude Code — intégration et résultats de tests

Date des tests : 2026-12-20, dans un conteneur Claude Code Cloud (Claude Code 2.1.353, Node 22, Python 3, uv, Chromium Playwright préinstallé).
Aucune installation par `/plugin` : tout est versionné dans le dépôt (`.claude/`, `.mcp.json`, `CLAUDE.md`, `scripts/claude/`).
Aucun fichier de l'application (`backend/`, `mobile/`) n'a été modifié.

## Bilan

| Outil | Statut | Ce qui a été réellement vérifié | Ce qui manque |
|---|---|---|---|
| Superpowers 7.1.0 | **Fonctionnel** | 14 skills chargées par la session cloud (visibles dans la liste des skills après redémarrage) ; le hook SessionStart produit l'injection `using-superpowers` (3 490 caractères, JSON valide). | — |
| Graphify 0.9.131 | **Fonctionnel** | Installation `uv tool` en ~2 s ; graphe AST hors ligne de tout le code (TS + Dart) : 1 246 nœuds, 1 937 arêtes en ~3 s ; `query`, `outline`, `callers` répondent ; serveur MCP stdio : 13 outils, `query_graph` répond ; hook `hook-guard` renvoie 0. | Les `.sql` ne sont pas indexés (extension `[sql]` non installée). Extraction sémantique des docs volontairement désactivée (`GRAPHIFY_BACKEND=none`). |
| Context7 | **Partiellement compatible** | Après autorisation de l'hôte `mcp.context7.com` : `initialize`, `tools/list` (`resolve-library-id`, `query-docs`) et des requêtes réelles (Riverpod) ont répondu. | Sans clé, le quota anonyme partagé renvoie par intermittence « Monthly quota exceeded ». Définir `CONTEXT7_API_KEY` (clé gratuite) rend l'outil fiable. |
| Frontend Design | **Fonctionnel** | Skill officielle `anthropics/skills` chargée par la session cloud ; agent `design-reviewer` chargé. | Skill pensée pour le web : ses principes sont transposés au Flutter par l'agent (pas de rendu Flutter automatique). |
| Codex (CLI 0.179.0) | **Partiellement compatible** (inutilisable en l'état) | Installation npm OK ; `codex review --uncommitted` lancé : « Not logged in. Run `codex login` or set CODEX_API_KEY ». Agent `codex-reviewer` chargé. | Une clé OpenAI (`CODEX_API_KEY`) et l'accès réseau à `api.openai.com` (refusé par le proxy) sont requis. Aucune revue Codex n'a donc été produite. Le plugin officiel `codex-plugin-cc` et l'ancien `codex mcp-server` ne sont pas utilisés : le premier exige `/plugin`, le second n'existe plus dans la 0.179.0. |
| Playwright MCP 0.0.88 | **Fonctionnel** | Serveur MCP stdio : 25 outils ; navigation réelle sur une page locale avec Chromium headless et snapshot d'accessibilité (`heading "Bonjour"`, `button "Valider"`). | L'app Flutter web n'a pas été testée : Flutter n'est pas installé dans ce conteneur (voir skill `web-e2e-playwright`). |

### Limite de vérification à connaître
Les skills, agents et `CLAUDE.md` du dépôt ont été vus **chargés par la session cloud elle-même**. Les serveurs MCP de `.mcp.json` et les hooks de `.claude/settings.json` sont lus au démarrage d'une session : chaque serveur et chaque script de hook a été testé directement (protocole MCP réel, sorties réelles), mais leur démarrage automatique par Claude Code reste à constater à la prochaine session (`/mcp` doit lister `playwright`, `graphify`, `context7`). Un essai avec un Claude Code imbriqué a montré qu'un dossier « non approuvé » ignore hooks et `.mcp.json` ; si c'est le cas en session cloud, voir « Dépannage ».

## Ce qui est installé et où

```
CLAUDE.md                       règles du projet + mode d'emploi des outils
.mcp.json                       serveurs MCP : playwright, graphify, context7
.claude/settings.json           hooks SessionStart + PreToolUse (graphify), serveurs MCP approuvés
.claude/hooks/session-start.sh  injection Superpowers + réinstallation des CLI dans le cloud
.claude/hooks/graphify-guard.sh hooks graphify sans erreur si le CLI est absent
.claude/skills/                 14 skills Superpowers, graphify, frontend-design, web-e2e-playwright
.claude/agents/                 codex-reviewer, design-reviewer, e2e-web-tester
.claude/vendor/                 sources, versions et licences des fichiers vendorisés
.graphifyignore                 exclut .claude/ et scripts/claude/ du graphe
scripts/claude/verify-tools.sh  vérification réelle de chaque intégration
scripts/claude/mcp-smoke-test.mjs  client MCP stdio minimal (tests)
scripts/claude/graphify-mcp.sh  lance le MCP graphify (installe et construit si besoin)
```

## Persistance entre les sessions

Le conteneur cloud est éphémère : seuls les fichiers versionnés survivent.
- **Versionné** (toujours présent) : skills, agents, hooks, `.mcp.json`, `CLAUDE.md`.
- **Réinstallé à chaque démarrage** par `.claude/hooks/session-start.sh` quand `CLAUDE_CODE_REMOTE=true` : graphify (versions figées), graphe `graphify-out/` (ignoré par git, ~3 s), Codex CLI en arrière-plan. Journal : `/tmp/claude-tools-setup.log`.
- **Téléchargé à la demande** : `@playwright/mcp@0.0.88` via `npx -y`.
- En local, le hook n'installe rien sauf si `UNLIMITED_TOOLS_AUTOINSTALL=1`. Le serveur Playwright pointe sur `/opt/pw-browsers/chromium` (chemin du conteneur cloud) : en local, retirer `--executable-path` et lancer `npx playwright install chromium`.

## Activer ce qui manque

- **Context7** : créer une clé gratuite sur context7.com, puis l'ajouter comme variable d'environnement `CONTEXT7_API_KEY` de l'environnement cloud (Paramètres du projet → Environnement cloud). `.mcp.json` la transmet en en-tête. L'hôte `mcp.context7.com` a été ajouté à la liste autorisée de l'environnement « Default » le 2026-12-20.
- **Codex** : ajouter `CODEX_API_KEY` à l'environnement et autoriser `api.openai.com` (le CLI contacte aussi `chatgpt.com` / `ab.chatgpt.com`). Ensuite : agent `codex-reviewer` ou `codex review --base <branche>`.

## Dépannage
- Vérifier : `bash scripts/claude/verify-tools.sh` (≈ 6 s).
- Si `/mcp` ne liste pas les serveurs ou si l'injection Superpowers n'apparaît pas, le dossier n'est pas approuvé : les skills et agents restent utilisables ; lancer `bash .claude/hooks/session-start.sh < /dev/null > /dev/null` pour installer graphify et construire le graphe à la main.
- Les hooks graphify peuvent suggérer d'interroger le graphe avant un `grep`/`Read` ; c'est un rappel, pas un blocage (mode non strict).

## Sources (versions figées)
Voir `.claude/vendor/SOURCES.md`.
