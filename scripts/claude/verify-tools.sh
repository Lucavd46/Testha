#!/usr/bin/env bash
# Vérifie réellement chaque intégration Claude Code du dépôt et affiche un statut.
# OK = fonctionne ; PARTIEL = installé mais une dépendance externe manque ; KO = échec.
# Usage : bash scripts/claude/verify-tools.sh
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
export PATH="$HOME/.local/bin:$PATH" GRAPHIFY_QUERY_LOG_DISABLE=1
SMOKE="node $ROOT/scripts/claude/mcp-smoke-test.mjs"
report() { printf '%-16s %-7s %s\n' "$1" "$2" "$3"; }

# Superpowers
n=0; for s in brainstorming writing-plans executing-plans subagent-driven-development test-driven-development \
  systematic-debugging verification-before-completion requesting-code-review receiving-code-review \
  using-superpowers using-git-worktrees finishing-a-development-branch dispatching-parallel-agents writing-skills; do
  [ -f ".claude/skills/$s/SKILL.md" ] && n=$((n+1)); done
ctx=$(echo '{"source":"clear"}' | CLAUDE_PROJECT_DIR="$ROOT" bash .claude/hooks/session-start.sh | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{console.log(JSON.parse(s).hookSpecificOutput.additionalContext.length)}catch{console.log(0)}})')
[ "$n" = 14 ] && [ "$ctx" -gt 1000 ] && report Superpowers OK "$n/14 skills, injection SessionStart $ctx caractères" || report Superpowers KO "$n/14 skills, injection $ctx"

# Graphify
if command -v graphify >/dev/null; then
  [ -f graphify-out/graph.json ] || GRAPHIFY_BACKEND=none graphify update . >/dev/null 2>&1
  q=$(graphify outline backend/src/app.ts 2>/dev/null | wc -l)
  m=$($SMOKE '[{"name":"graph_stats","arguments":{}}]' -- bash scripts/claude/graphify-mcp.sh 2>/dev/null | grep -c '^tools')
  [ "$q" -gt 0 ] && [ "$m" = 1 ] && report Graphify OK "$(graphify --version), CLI + MCP stdio" || report Graphify KO "outline=$q mcp=$m"
else report Graphify KO "CLI absent (le hook SessionStart l'installe dans le cloud)"; fi

# Context7 (appel réel de resolve-library-id ; consomme une requête de quota)
c7=$(curl -s -m 20 -X POST -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
  -H "CONTEXT7_API_KEY: ${CONTEXT7_API_KEY:-}" \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"resolve-library-id","arguments":{"libraryName":"riverpod","query":"providers"}}}' \
  https://mcp.context7.com/mcp 2>/dev/null)
if echo "$c7" | grep -q 'rrousselgit/riverpod'; then report Context7 OK "MCP distant joignable, recherche de bibliothèque réussie"
elif echo "$c7" | grep -qi 'quota'; then report Context7 PARTIEL "joignable, mais quota anonyme épuisé : définir CONTEXT7_API_KEY (clé gratuite)"
elif [ -z "$c7" ]; then report Context7 PARTIEL "mcp.context7.com injoignable : hôte à autoriser dans l'environnement"
else report Context7 KO "$(echo "$c7" | head -c 200)"; fi

# Frontend Design
[ -f .claude/skills/frontend-design/SKILL.md ] && [ -f .claude/agents/design-reviewer.md ] \
  && report "Frontend Design" OK "skill + agent design-reviewer" || report "Frontend Design" KO "fichiers manquants"

# Codex
if command -v codex >/dev/null; then
  if codex login status 2>&1 | grep -qi "not logged" && [ -z "${CODEX_API_KEY:-}${OPENAI_API_KEY:-}" ]; then
    report Codex PARTIEL "$(codex --version) installé, aucune authentification OpenAI (CODEX_API_KEY)"
  else report Codex OK "$(codex --version), authentifié (appel réel non lancé par ce script)"; fi
else report Codex PARTIEL "CLI absent (installé en arrière-plan par le hook SessionStart)"; fi

# Playwright
dir=$(mktemp -d); echo '<title>verify</title><button>Valider</button>' > "$dir/index.html"
python3 -m http.server 8799 -d "$dir" >/dev/null 2>&1 & srv=$!; sleep 1
out=$($SMOKE '[{"name":"browser_navigate","arguments":{"url":"http://localhost:8799/"}},{"name":"browser_snapshot","arguments":{}}]' -- \
  npx -y @playwright/mcp@0.0.88 --headless --isolated --no-sandbox --executable-path /opt/pw-browsers/chromium --output-dir /tmp/playwright-mcp 2>&1)
kill $srv 2>/dev/null; rm -rf "$dir"
echo "$out" | grep -q 'button "Valider"' && report Playwright OK "MCP + Chromium, page locale pilotée" || report Playwright KO "$(echo "$out" | tail -1)"
