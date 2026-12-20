import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { prisma } from '../lib/prisma';
import { DEFAULT_SNAPSHOT, importSnapshot, loadSnapshot } from '../importers/pilot';
import { DEFAULT_EVENTS, importEvents, type EventsSnapshot } from '../importers/events';

const KEY = 'pilot_data_hash';

/** Empreinte des instantanés embarqués dans l'image. */
export function pilotDataHash(files = [DEFAULT_SNAPSHOT, DEFAULT_EVENTS]) {
  const h = createHash('sha256');
  for (const f of files) h.update(readFileSync(f));
  return h.digest('hex');
}

/**
 * Au démarrage d'un conteneur : importe les données pilote seulement si elles ont changé depuis le
 * dernier import (un conteneur qui se réveille ne refait pas l'import).
 */
export async function importIfChanged() {
  const hash = pilotDataHash();
  const current = await prisma.appMeta.findUnique({ where: { key: KEY } });
  if (current?.value === hash) return { imported: false as const, hash };
  const places = await importSnapshot(loadSnapshot(), new Date(), { retire: true });
  const events = await importEvents(JSON.parse(readFileSync(DEFAULT_EVENTS, 'utf8')) as EventsSnapshot, { retire: true });
  await prisma.appMeta.upsert({ where: { key: KEY }, create: { key: KEY, value: hash }, update: { value: hash } });
  return { imported: true as const, hash, places, events };
}

if (require.main === module) {
  importIfChanged()
    .then((r) => console.log(JSON.stringify(r.imported ? { imported: true, places: r.places, events: r.events } : { imported: false })))
    .catch((e) => {
      console.error('Import des données pilote échoué :', (e as Error).message);
      process.exitCode = 1;
    })
    .finally(() => prisma.$disconnect());
}
