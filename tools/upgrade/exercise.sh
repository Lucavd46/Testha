#!/usr/bin/env bash
# Exercice de mise à niveau, en local : une ancienne version crée de vraies données par son API, la version actuelle
# migre la même base, démarre, relit tout et s'en sert. L'ancienne version est ensuite relancée sur la base migrée. Base jetable, comptes fictifs.
#
# Usage : DATABASE_URL=postgresql://…@localhost:5432/unlimited bash tools/upgrade/exercise.sh [ancien-commit]
set -euo pipefail
: "${DATABASE_URL:?}"
old=${1:-40e4fb7}
root=$(cd "$(dirname "$0")/../.." && pwd)
src=${DATABASE_URL%%\?*}
case "$src" in *@localhost[:/]*|*@127.0.0.1[:/]*) ;; *) echo "Base locale uniquement." >&2; exit 1 ;; esac
name="upgrade_$(date +%s)"
dir=$(mktemp -d)
pid=
cleanup() {
  [ -n "$pid" ] && kill "$pid" 2>/dev/null; sleep 1
  psql -q "$src" -c "DROP DATABASE IF EXISTS \"$name\" WITH (FORCE)" >/dev/null 2>&1 || true
  git -C "$root" worktree remove --force "$dir/old" >/dev/null 2>&1 || true
  rm -rf "$dir"
}
trap cleanup EXIT
psql -q "$src" -c "CREATE DATABASE \"$name\""
export DATABASE_URL="${src%/*}/$name" NODE_ENV=development TZ=Europe/Paris PORT=3055 CORS_ORIGINS='*' AI_PROVIDER=local
export JWT_ACCESS_SECRET=$(openssl rand -hex 32) JWT_REFRESH_SECRET=$(openssl rand -hex 32) FIELD_ENCRYPTION_KEY=$(openssl rand -hex 32)

serve() { # dossier du serveur
  (cd "$1" && exec node dist/src/server.js) > "$dir/api.log" 2>&1 & pid=$!
  for _ in $(seq 1 30); do curl -sf localhost:$PORT/health >/dev/null && return; sleep 1; done
  tail -20 "$dir/api.log" >&2; exit 1
}
prepare() { (cd "$1" && npx prisma generate >/dev/null 2>&1 && npm run build >/dev/null && npx prisma migrate deploy | tail -1); }

git -C "$root" worktree add -q --detach "$dir/old" "$old"
cp -r "$root/backend/node_modules" "$dir/old/backend/node_modules"
echo "== Ancienne version $old"
prepare "$dir/old/backend"
(cd "$dir/old/backend" && npm run db:seed >/dev/null)
serve "$dir/old/backend"
node "$root/tools/upgrade/data.mjs" create "$dir/state.json"
kill $pid; wait $pid 2>/dev/null || true; pid=
echo "== Version actuelle"
prepare "$root/backend"
serve "$root/backend"
node "$root/tools/upgrade/data.mjs" check "$dir/state.json"
kill $pid; wait $pid 2>/dev/null || true; pid=
echo "== Retour à l'ancienne version, sur la base migrée"
(cd "$dir/old/backend" && npx prisma generate >/dev/null 2>&1)
serve "$dir/old/backend"
node "$root/tools/upgrade/data.mjs" back "$dir/state.json"
echo "Exercice réussi."
