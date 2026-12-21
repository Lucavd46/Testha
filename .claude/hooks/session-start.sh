#!/usr/bin/env bash
# Hook SessionStart du dépôt (déclaré dans .claude/settings.json).
#
# 1. Injecte la skill Superpowers « using-superpowers » dans le contexte
#    (même rôle que le hook officiel du plugin Superpowers, sans /plugin).
# 2. Au démarrage d'une session Claude Code Cloud (CLAUDE_CODE_REMOTE=true),
#    réinstalle les CLI qui ne survivent pas au conteneur éphémère :
#      - graphify (uv tool, version figée)        -> synchrone (~2-20 s)
#      - graphe de connaissances graphify-out/     -> synchrone (~3 s, AST local)
#      - Codex CLI (npm global, version figée)     -> en arrière-plan
#    En local, rien n'est installé sauf si UNLIMITED_TOOLS_AUTOINSTALL=1.
#
# Le hook ne doit jamais bloquer ni faire échouer la session : toute erreur
# est journalisée dans /tmp/claude-tools-setup.log et ignorée.

set -u
ROOT="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
LOG=/tmp/claude-tools-setup.log
GRAPHIFY_VERSION=0.9.131
CODEX_VERSION=0.179.0

# Le matcher reçoit la source (startup|resume|clear|compact) sur stdin en JSON.
INPUT="$(cat 2>/dev/null || true)"
SOURCE="$(printf '%s' "$INPUT" | sed -n 's/.*"source"[[:space:]]*:[[:space:]]*"\([a-z]*\)".*/\1/p')"

log() { printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*" >>"$LOG"; }

setup_tools() {
  export PATH="$HOME/.local/bin:$PATH"
  # --- Graphify -----------------------------------------------------------
  if ! command -v graphify >/dev/null 2>&1 || ! graphify --version 2>/dev/null | grep -q "$GRAPHIFY_VERSION"; then
    if command -v uv >/dev/null 2>&1; then
      log "installation graphifyy[mcp]==$GRAPHIFY_VERSION"
      timeout 120 uv tool install --force "graphifyy[mcp]==$GRAPHIFY_VERSION" >>"$LOG" 2>&1 || log "échec installation graphify"
    else
      log "uv absent : graphify non installé"
    fi
  fi
  if command -v graphify >/dev/null 2>&1 && [ ! -f "$ROOT/graphify-out/graph.json" ]; then
    log "construction du graphe (AST, hors ligne)"
    (cd "$ROOT" && GRAPHIFY_BACKEND=none GRAPHIFY_QUERY_LOG_DISABLE=1 timeout 120 graphify update . >>"$LOG" 2>&1) || log "échec construction du graphe"
  fi
  # --- Codex CLI (arrière-plan : seulement utile avec une clé OpenAI) -------
  if ! command -v codex >/dev/null 2>&1; then
    log "installation @openai/codex@$CODEX_VERSION en arrière-plan"
    (nohup timeout 300 npm install -g --silent "@openai/codex@$CODEX_VERSION" >>"$LOG" 2>&1 &) || true
  fi
}

if [ "$SOURCE" = "startup" ] || [ -z "$SOURCE" ]; then
  if [ "${CLAUDE_CODE_REMOTE:-}" = "true" ] || [ "${UNLIMITED_TOOLS_AUTOINSTALL:-}" = "1" ]; then
    setup_tools
  fi
  # Rendre graphify visible pour les commandes Bash de la session.
  if [ -n "${CLAUDE_ENV_FILE:-}" ]; then
    echo "export PATH=\"$HOME/.local/bin:\$PATH\"" >>"$CLAUDE_ENV_FILE" 2>/dev/null || true
    echo "export GRAPHIFY_QUERY_LOG_DISABLE=1" >>"$CLAUDE_ENV_FILE" 2>/dev/null || true
  fi
fi

# --- Injection Superpowers ------------------------------------------------
SKILL="$ROOT/.claude/skills/using-superpowers/SKILL.md"
if [ -r "$SKILL" ] && command -v node >/dev/null 2>&1; then
  node -e '
    const fs = require("fs");
    const body = fs.readFileSync(process.argv[1], "utf8");
    const ctx = "<EXTREMELY_IMPORTANT>\nYou have superpowers (installées dans ce dépôt sous .claude/skills/, sans plugin : « superpowers:X » désigne la skill X).\n\n**Below is the full content of your using-superpowers skill - your introduction to using skills. For all other skills, use the Skill tool:**\n\n" + body + "\n</EXTREMELY_IMPORTANT>";
    process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: "SessionStart", additionalContext: ctx } }));
  ' "$SKILL" 2>>"$LOG" || true
fi
exit 0
