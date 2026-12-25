import { PrismaClient } from '@prisma/client';
import { decryptJson } from '../lib/crypto';

/**
 * Vérifie que toutes les valeurs chiffrées de la base se déchiffrent avec FIELD_ENCRYPTION_KEY.
 * Lecture seule ; n'affiche que des nombres, jamais un contenu.
 * Codes de sortie : 0 tout est lisible ; 2 au moins une valeur illisible ; 1 autre erreur (base injoignable…).
 */
const db = new PrismaClient();
const ENCRYPTED = /v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]+/g;

async function main() {
  const tables = await db.$queryRaw<Array<{ name: string }>>`SELECT quote_ident(tablename) AS name FROM pg_tables WHERE schemaname = 'public' ORDER BY 1`;
  let read = 0;
  let failed = 0;
  for (const { name } of tables) {
    for (let offset = 0; ; offset += 1000) {
      // Nom de table issu du catalogue et protégé par quote_ident ; aucune saisie extérieure.
      const rows = await db.$queryRawUnsafe<Array<{ row: string }>>(`SELECT x::text AS row FROM ${name} x ORDER BY x::text LIMIT 1000 OFFSET ${offset}`);
      for (const { row } of rows) {
        for (const value of row.match(ENCRYPTED) ?? []) {
          try {
            decryptJson(value, null);
            read++;
          } catch {
            failed++;
          }
        }
      }
      if (rows.length < 1000) break;
    }
  }
  console.log(`${read} valeur(s) chiffrée(s) lisible(s), ${failed} illisible(s)`);
  if (failed) process.exitCode = 2;
}

main()
  .catch((e) => {
    console.error(e instanceof Error ? e.message : e);
    process.exitCode = 1;
  })
  .finally(() => db.$disconnect());
