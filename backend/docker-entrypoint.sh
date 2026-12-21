#!/bin/sh
# Démarrage du conteneur API : migrations Prisma, données pilote (si changées), puis serveur.
set -e
# Verrou consultatif de session incompatible avec certains poolers (bases serverless) : désactivable.
export PRISMA_SCHEMA_DISABLE_ADVISORY_LOCK="${PRISMA_SCHEMA_DISABLE_ADVISORY_LOCK:-}"
npx prisma migrate deploy
if [ "${IMPORT_PILOT_DATA:-true}" = "true" ]; then
  # Un échec d'import ne bloque pas l'API (inscription et connexion restent possibles).
  node dist/src/scripts/deployImport.js || echo "Avertissement : import des données pilote échoué"
fi
exec node dist/src/server.js
