import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import type { AccessKey, PlaceCategory, Prisma } from '@prisma/client';
import { prisma } from '../lib/prisma';

/**
 * Import de l'instantané de données réelles (zone pilote) produit par tools/pilot-data/build_snapshot.py.
 *
 *  - origine IMPORTED, jamais isDemo : séparation stricte avec les données fictives ;
 *  - statut toujours DECLARED (aucune source importée n'est une visite de vérification) ;
 *  - idempotent : upsert par (sourceName, externalId) ; une valeur inchangée ne crée pas d'historique ;
 *  - une information communautaire (modérée) ou vérifiée sur place n'est jamais écrasée par un import ;
 *  - chaque changement de valeur est historisé (AttributeChange) ;
 *  - une valeur importée qui contredit une valeur communautaire marque l'information « contestée ».
 */
export interface SnapshotPlace {
  sourceName: 'acceslibre' | 'openstreetmap';
  externalId: string;
  name: string;
  category: PlaceCategory;
  address: string;
  city: string;
  latitude: number;
  longitude: number;
  website?: string | null;
  phone?: string | null;
  license: string;
  sourceUrl?: string | null;
  sourceUpdatedAt?: string | null;
  attributes: Array<{ key: AccessKey; value: string; source: string }>;
  photo?: { url: string; pageUrl: string; license: string; author: string; source: string } | null;
}
export interface Snapshot {
  meta: { zone: string; sources: Array<Record<string, unknown>>; counts: Record<string, number> };
  places: SnapshotPlace[];
}

// src/importers (tsx) ou dist/src/importers (compilé) : on remonte jusqu'au dossier backend/data.
export const DEFAULT_SNAPSHOT =
  [path.join(__dirname, '..', '..', 'data'), path.join(__dirname, '..', '..', '..', 'data'), path.join(process.cwd(), 'data')]
    .map((d) => path.join(d, 'pilot', 'nancy.json'))
    .find((f) => existsSync(f)) ?? path.join(process.cwd(), 'data', 'pilot', 'nancy.json');

export function loadSnapshot(file = DEFAULT_SNAPSHOT): Snapshot {
  return JSON.parse(readFileSync(file, 'utf8')) as Snapshot;
}

/** retire : supprimer les lieux importés absents de l'instantané (uniquement pour un instantané complet de la zone). */
export async function importSnapshot(snap: Snapshot, now = new Date(), opts: { retire?: boolean } = {}) {
  const stats = { created: 0, updated: 0, attributesChanged: 0, attributesUnchanged: 0, communityKept: 0, contested: 0, retired: 0, retiredKept: 0 };
  for (const sp of snap.places) {
    const sourceUpdatedAt = sp.sourceUpdatedAt ? new Date(sp.sourceUpdatedAt) : null;
    const data = {
      name: sp.name,
      category: sp.category,
      address: sp.address,
      city: sp.city,
      latitude: sp.latitude,
      longitude: sp.longitude,
      website: sp.website ?? null,
      phone: sp.phone ?? null,
      isDemo: false,
      origin: 'IMPORTED' as const,
      source: sp.sourceName === 'acceslibre' ? 'Acceslibre' : 'OpenStreetMap',
      license: sp.license,
      sourceUrl: sp.sourceUrl ?? null,
      sourceUpdatedAt,
      importedAt: now,
      photoUrls: sp.photo ? [sp.photo.url] : [],
      photoCredit: (sp.photo ?? undefined) as Prisma.InputJsonValue | undefined,
    };
    await prisma.$transaction(async (tx) => {
      const existing = await tx.place.findUnique({ where: { sourceName_externalId: { sourceName: sp.sourceName, externalId: sp.externalId } }, include: { attributes: true } });
      const place = existing
        ? await tx.place.update({ where: { id: existing.id }, data })
        : await tx.place.create({ data: { ...data, sourceName: sp.sourceName, externalId: sp.externalId } });
      if (existing) stats.updated++;
      else stats.created++;
      const current = new Map((existing?.attributes ?? []).map((a) => [a.key, a]));
      for (const a of sp.attributes) {
        const cur = current.get(a.key);
        const cause = `import:${sp.sourceName}`;
        if (cur && (cur.source?.startsWith('Communauté') || cur.status === 'VERIFIED')) {
          // Information communautaire modérée ou vérifiée sur place : conservée ; contradiction signalée.
          stats.communityKept++;
          if (cur.value !== a.value && !cur.contested) {
            await tx.accessibilityAttribute.update({ where: { id: cur.id }, data: { contested: true } });
            stats.contested++;
          }
          continue;
        }
        if (cur && cur.value === a.value && cur.status === 'DECLARED') {
          stats.attributesUnchanged++;
          continue;
        }
        await tx.accessibilityAttribute.upsert({
          where: { placeId_key: { placeId: place.id, key: a.key } },
          // collectedAt inconnu : les sources ne datent pas chaque information (ne pas faire croire qu'elle est récente).
          create: { placeId: place.id, key: a.key, value: a.value, status: 'DECLARED', source: a.source, collectedAt: null },
          update: { value: a.value, status: 'DECLARED', source: a.source, verifiedAt: null, collectedAt: null, contested: false },
        });
        await tx.attributeChange.create({
          data: { placeId: place.id, key: a.key, oldValue: cur?.value ?? null, newValue: a.value, oldStatus: cur?.status ?? null, newStatus: 'DECLARED', cause },
        });
        stats.attributesChanged++;
      }
    });
  }
  // Lieux absents du nouvel instantané (fermés, ou doublons désormais fusionnés) : supprimés s'ils ne portent
  // aucune contribution d'utilisateur ; sinon conservés (comptés) pour ne pas perdre d'avis ni de favoris.
  const sources = opts.retire ? [...new Set(snap.places.map((p) => p.sourceName))] : [];
  for (const sourceName of sources) {
    const keep = new Set(snap.places.filter((p) => p.sourceName === sourceName).map((p) => p.externalId));
    const stale = await prisma.place.findMany({
      where: { origin: 'IMPORTED', isDemo: false, sourceName, externalId: { notIn: [...keep] } },
      select: { id: true, _count: { select: { reviews: true, reports: true, favorites: true, contributions: true, venueEvents: true } } },
    });
    for (const st of stale) {
      if (Object.values(st._count).some((n) => n > 0)) {
        stats.retiredKept++;
        continue;
      }
      await prisma.place.delete({ where: { id: st.id } });
      stats.retired++;
    }
  }
  return stats;
}

if (require.main === module) {
  const file = process.argv[2] ?? DEFAULT_SNAPSHOT;
  const snap = loadSnapshot(file);
  importSnapshot(snap, new Date(), { retire: true })
    .then((s) => console.log(`Import ${snap.meta.zone} :`, s))
    .finally(() => prisma.$disconnect());
}
