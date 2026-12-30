import { createHash } from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { prisma } from '../lib/prisma';
import { importSnapshot, loadSnapshot, zoneFiles } from '../importers/pilot';
import { importTerrain, TERRAIN_FILE } from '../importers/terrain';
import { importEvents, type EventsSnapshot } from '../importers/events';

const KEY = 'pilot_data_hash';

/** Instantanés embarqués, zone par zone (Nancy puis Lyon si présent), lieux avant événements, puis relevés sur place. */
export function pilotDataFiles(dir?: string) {
  const files = zoneFiles(dir).flatMap((z) => [z.places, z.events].filter((f): f is string => !!f));
  return !dir && existsSync(TERRAIN_FILE) ? [...files, TERRAIN_FILE] : files;
}

/** Empreinte des instantanés embarqués dans l'image (identique à l'ancienne tant que seul Nancy est présent). */
export function pilotDataHash(files = pilotDataFiles()) {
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
  const places: Record<string, Awaited<ReturnType<typeof importSnapshot>>> = {};
  const events: Record<string, Awaited<ReturnType<typeof importEvents>>> = {};
  // Chaque zone ne retire que dans sa propre emprise : l'ordre des zones est sans effet sur les autres.
  for (const z of zoneFiles()) {
    if (z.places) places[z.zone] = await importSnapshot(loadSnapshot(z.places), new Date(), { retire: true });
    if (z.events) events[z.zone] = await importEvents(JSON.parse(readFileSync(z.events, 'utf8')) as EventsSnapshot, { retire: true });
  }
  // Relevés faits sur place, après les bases ouvertes : ils portent leur date et leur source.
  if (existsSync(TERRAIN_FILE)) await importTerrain(JSON.parse(readFileSync(TERRAIN_FILE, 'utf8')));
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
