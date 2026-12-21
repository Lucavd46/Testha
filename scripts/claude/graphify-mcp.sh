#!/usr/bin/env bash
# Lance le serveur MCP local de graphify (stdio) sur graphify-out/graph.json.
# Installe graphify et construit le graphe s'ils manquent (conteneur cloud neuf).
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.local/bin:$PATH"
export GRAPHIFY_QUERY_LOG_DISABLE=1
VERSION=0.9.131
if ! command -v graphify-mcp >/dev/null 2>&1; then
  uv tool install --force "graphifyy[mcp]==$VERSION" >&2 || exit 1
fi
if [ ! -f "$ROOT/graphify-out/graph.json" ]; then
  (cd "$ROOT" && GRAPHIFY_BACKEND=none graphify update . >&2) || exit 1
fi
exec graphify-mcp "$ROOT/graphify-out/graph.json"
