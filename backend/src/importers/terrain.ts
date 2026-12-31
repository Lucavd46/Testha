import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import type { AccessKey } from '@prisma/client';
import { z } from 'zod';
import { prisma } from '../lib/prisma';
import { localDateStr } from '../lib/tz';
import { evidenceIssue } from '../modules/places/accessibility';

/**
 * Relevés faits sur place : la seule façon, pour une information importée, de devenir « Vérifié ».
 *
 *  - une date d'observation et une personne sont exigées ; « je ne sais pas » ne s'enregistre pas ;
 *  - une valeur mal écrite, une date future ou un lieu introuvable arrête tout, sans rien écrire ;
 *  - un relevé plus ancien ne remplace jamais un plus récent ;
 *  - la vérification expire ensuite toute seule (`reviewDays`), comme les autres.
 *
 * Usage : npm run import:terrain -- data/terrain/nancy.json [--apercu]
 */
const KEYS = ['ENTRANCE_STEP_FREE', 'STEPS_COUNT', 'DOOR_WIDTH_CM', 'ACCESSIBLE_TOILET', 'INTERIOR_CIRCULATION', 'PMR_PARKING', 'PMR_SEATING', 'ELEVATOR'] as const satisfies readonly AccessKey[];
export const terrainSchema = z.array(
  z
    .object({
      /** « acceslibre:… » ou « openstreetmap:… » : identifiant du lieu dans sa source. */
      ref: z.string().regex(/^[a-z]+:.+$/),
      /** Relu à l'écran, jamais utilisé pour deviner un lieu. */
      name: z.string().min(1),
      observedOn: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
      /** Prénom ou initiales : prouve qu'une personne est venue. N'est ni importé ni affiché. */
      by: z.string().trim().min(1),
      values: z.partialRecord(z.enum(KEYS), z.string().trim().min(1)).refine((v) => Object.keys(v).length > 0, 'Aucune réponse'),
    })
    .strict(),
);
export type Terrain = z.infer<typeof terrainSchema>;
export const TERRAIN_SOURCE = 'Relevé SEUIL sur place';
export const TERRAIN_FILE = join(__dirname, '../../data/terrain/nancy.json');

export async function importTerrain(raw: unknown, opts: { now?: Date; preview?: boolean } = {}) {
  const now = opts.now ?? new Date();
  const rows = terrainSchema.parse(raw);
  const work: { placeId: string; key: AccessKey; value: string; verifiedAt: Date }[] = [];
  for (const r of rows) {
    const [sourceName, ...rest] = r.ref.split(':');
    const place = await prisma.place.findUnique({ where: { sourceName_externalId: { sourceName: sourceName!, externalId: rest.join(':') } }, select: { id: true, isDemo: true } });
    if (!place || place.isDemo) throw new Error(`Lieu introuvable : ${r.name} (${r.ref})`);
    const at = new Date(`${r.observedOn}T12:00:00Z`);
    if (Number.isNaN(at.getTime()) || at.toISOString().slice(0, 10) !== r.observedOn) throw new Error(`${r.name} : date impossible`);
    if (r.observedOn > localDateStr(now, 'Europe/Paris')) throw new Error(`${r.name} : date future`);
    // Fait ce matin : midi ne doit pas devenir une date future.
    const verifiedAt = at > now ? now : at;
    for (const [key, value] of Object.entries(r.values) as [AccessKey, string][]) {
      const issue = evidenceIssue({ key, value, status: 'VERIFIED', source: TERRAIN_SOURCE, verifiedAt }, verifiedAt, []);
      if (issue) throw new Error(`${r.name}, ${key} : ${issue}`);
      work.push({ placeId: place.id, key, value, verifiedAt });
    }
    const steps = Number(r.values.STEPS_COUNT ?? 0);
    if (r.values.ENTRANCE_STEP_FREE === 'yes' && steps > 0) throw new Error(`${r.name} : « sans marche » et ${steps} marche(s) se contredisent`);
  }
  const stats = { places: rows.length, written: 0, unchanged: 0, older: 0, preview: !!opts.preview };
  await prisma.$transaction(async (tx) => {
    for (const w of work) {
      const cur = await tx.accessibilityAttribute.findUnique({ where: { placeId_key: { placeId: w.placeId, key: w.key } } });
      if (cur?.status === 'VERIFIED' && cur.verifiedAt && cur.verifiedAt >= w.verifiedAt) {
        if (cur.verifiedAt > w.verifiedAt) stats.older++;
        else stats.unchanged++;
        continue;
      }
      stats.written++;
      if (opts.preview) continue;
      const data = { value: w.value, status: 'VERIFIED' as const, source: TERRAIN_SOURCE, verifiedAt: w.verifiedAt, collectedAt: w.verifiedAt, contested: false };
      await tx.accessibilityAttribute.upsert({ where: { placeId_key: { placeId: w.placeId, key: w.key } }, create: { placeId: w.placeId, key: w.key, ...data }, update: data });
      await tx.attributeChange.create({ data: { placeId: w.placeId, key: w.key, oldValue: cur?.value ?? null, newValue: w.value, oldStatus: cur?.status ?? null, newStatus: 'VERIFIED', cause: 'terrain' } });
    }
  });
  return stats;
}

if (require.main === module) {
  const file = process.argv.slice(2).find((a) => !a.startsWith('--')) ?? TERRAIN_FILE;
  if (!existsSync(file)) {
    console.error(`Aucun relevé : ${file}`);
    process.exit(1);
  }
  importTerrain(JSON.parse(readFileSync(file, 'utf8')), { preview: process.argv.includes('--apercu') })
    .then((s) => console.log(JSON.stringify(s)))
    .catch((e: unknown) => {
      console.error('Rien n’a été importé :', (e as Error).message);
      process.exitCode = 1;
    })
    .finally(() => prisma.$disconnect());
}
