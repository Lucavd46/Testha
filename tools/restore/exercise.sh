#!/usr/bin/env bash
# Exercice de restauration, en local : sauvegarde, restauration dans une base neuve, vérification du contenu
# puis du déchiffrement. La base d'origine n'est que lue.
#
# Usage : DATABASE_URL=postgresql://…/unlimited FIELD_ENCRYPTION_KEY=… bash tools/restore/exercise.sh
set -euo pipefail
: "${DATABASE_URL:?}" "${FIELD_ENCRYPTION_KEY:?}"
# La vérification du déchiffrement charge toute la configuration : ces deux secrets n'y servent pas, une valeur jetable suffit.
export JWT_ACCESS_SECRET=${JWT_ACCESS_SECRET:-$(openssl rand -hex 32)} JWT_REFRESH_SECRET=${JWT_REFRESH_SECRET:-$(openssl rand -hex 32)}
src=${DATABASE_URL%%\?*}
case "$src" in *@localhost[:/]*|*@127.0.0.1[:/]*) ;; *) echo "Base locale uniquement." >&2; exit 1 ;; esac
name="restore_$(date +%s)"
dst="${src%/*}/$name"
dir=$(mktemp -d)
cleanup() { psql -q "$src" -c "DROP DATABASE IF EXISTS \"$name\"" >/dev/null 2>&1 || true; rm -rf "$dir"; }
trap cleanup EXIT
ms() { date +%s%3N; }

t=$(ms); pg_dump --format=custom --no-owner --file="$dir/dump" "$src"
echo "Sauvegarde     : $(( $(ms) - t )) ms, $(du -h "$dir/dump" | cut -f1)"
psql -q "$src" -c "CREATE DATABASE \"$name\""
t=$(ms); pg_restore --no-owner --exit-on-error --dbname="$dst" "$dir/dump"
echo "Restauration   : $(( $(ms) - t )) ms"

# Empreinte de chaque table : nombre de lignes et contenu, indépendamment de l'ordre de stockage.
prints() {
  psql -At "$1" -c "SELECT quote_ident(tablename) FROM pg_tables WHERE schemaname='public' ORDER BY 1" | while read -r t; do
    psql -At "$1" -c "SELECT '$t', count(*), coalesce(md5(string_agg(h, '' ORDER BY h)), '') FROM (SELECT md5(x::text) h FROM $t x) s"
  done
}
prints "$src" > "$dir/a"; prints "$dst" > "$dir/b"
diff "$dir/a" "$dir/b" || { echo "ÉCHEC : le contenu diffère (écritures pendant l'exercice ?)" >&2; exit 1; }
echo "Contenu        : $(wc -l < "$dir/a") tables, $(awk -F'|' '{n+=$2} END {print n}' "$dir/a") lignes, identiques"

cd "$(dirname "$0")/../../backend"
echo -n "Bonne clé      : "; DATABASE_URL="$dst" npx tsx src/scripts/checkDecrypt.ts
echo -n "Mauvaise clé   : "
code=0; DATABASE_URL="$dst" FIELD_ENCRYPTION_KEY=$(openssl rand -hex 32) npx tsx src/scripts/checkDecrypt.ts || code=$?
[ "$code" = 2 ] || { echo "ÉCHEC : refus attendu avec une mauvaise clé (code $code)" >&2; exit 1; }
echo "Exercice réussi."
