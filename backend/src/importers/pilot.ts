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
 *  - une information que la source ne publie plus redevient inconnue (historisée) ;
 *  - une valeur importée qui contredit une valeur communautaire marque l'information « contestée ».
 */
/** Sources d'import connues et libellé affiché (provenance). */
export const SOURCE_LABELS: Record<string, string> = {
  acceslibre: 'Acceslibre',
  openstreetmap: 'OpenStreetMap',
  ville_de_lyon: 'Ville de Lyon (données ouvertes)',
};

/** Information issue d'un import, et non de la communauté ni d'une vérification. */
const isImported = (source: string | null) => Object.values(SOURCE_LABELS).some((l) => source?.startsWith(l));

export interface SnapshotPlace {
  sourceName: 'acceslibre' | 'openstreetmap' | 'ville_de_lyon';
  externalId: string;
  name: string;
  category: PlaceCategory;
  address: string;
  city: string;
  latitude: number;
  longitude: number;
  website?: string | null;
  phone?: string | null;
  /** Tag « opening_hours » tel que publié. */
  openingHours?: string | null;
  license: string;
  sourceUrl?: string | null;
  sourceUpdatedAt?: string | null;
  attributes: Array<{ key: AccessKey; value: string; source: string }>;
  photo?: { url: string; pageUrl: string; license: string; author: string; source: string } | null;
}
/** Emprise [sud, ouest, nord, est]. */
export type BBox = [number, number, number, number];
export interface Snapshot {
  meta: { zone: string; zoneId?: string; bbox?: BBox; sources: Array<Record<string, unknown>>; counts: Record<string, number> };
  places: SnapshotPlace[];
}

/** Zones pilotes connues, dans l'ordre d'import. Nancy reste la zone par défaut. */
export const PILOT_ZONES = ['nancy', 'lyon'] as const;
export type PilotZone = (typeof PILOT_ZONES)[number];

// src/importers (tsx) ou dist/src/importers (compilé) : on remonte jusqu'au dossier backend/data.
const DATA_DIRS = [path.join(__dirname, '..', '..', 'data'), path.join(__dirname, '..', '..', '..', 'data'), path.join(process.cwd(), 'data')];
export const PILOT_DIR = DATA_DIRS.map((d) => path.join(d, 'pilot')).find((d) => existsSync(d)) ?? path.join(process.cwd(), 'data', 'pilot');

export const DEFAULT_SNAPSHOT =
  DATA_DIRS.map((d) => path.join(d, 'pilot', 'nancy.json')).find((f) => existsSync(f)) ?? path.join(process.cwd(), 'data', 'pilot', 'nancy.json');

/** Fichiers présents pour chaque zone (une zone sans fichier, ex. Lyon avant la première extraction, est ignorée). */
export function zoneFiles(dir = PILOT_DIR) {
  return PILOT_ZONES.map((zone) => {
    const places = path.join(dir, `${zone}.json`);
    const events = path.join(dir, `${zone}-events.json`);
    return { zone, places: existsSync(places) ? places : null, events: existsSync(events) ? events : null };
  }).filter((z) => z.places || z.events);
}

/**
 * Emprise sur laquelle un instantané fait foi pour le retrait des lieux disparus.
 * meta.bbox si présente (instantanés multi-zones) ; sinon l'enveloppe des lieux de l'instantané, élargie
 * d'environ 5 km (anciens instantanés) : un import de Lyon ne retire jamais un lieu de Nancy, et inversement.
 */
export function retireBounds(points: Array<{ latitude: number; longitude: number }>, bbox?: BBox | null, margin = 0.05): BBox | null {
  if (bbox && bbox.length === 4 && bbox.every((n) => Number.isFinite(n))) return bbox;
  if (!points.length) return null;
  const lats = points.map((p) => p.latitude);
  const lons = points.map((p) => p.longitude);
  return [Math.min(...lats) - margin, Math.min(...lons) - margin, Math.max(...lats) + margin, Math.max(...lons) + margin];
}

export function loadSnapshot(file = DEFAULT_SNAPSHOT): Snapshot {
  return JSON.parse(readFileSync(file, 'utf8')) as Snapshot;
}

/** retire : supprimer les lieux importés absents de l'instantané (uniquement pour un instantané complet de la zone). */
export async function importSnapshot(snap: Snapshot, now = new Date(), opts: { retire?: boolean } = {}) {
  const stats = { created: 0, updated: 0, attributesChanged: 0, attributesUnchanged: 0, attributesWithdrawn: 0, communityKept: 0, contested: 0, retired: 0, retiredKept: 0 };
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
      openingHours: sp.openingHours?.slice(0, 300) ?? null,
      isDemo: false,
      origin: 'IMPORTED' as const,
      source: SOURCE_LABELS[sp.sourceName] ?? sp.sourceName,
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
      // Information que la source ne publie plus : inconnue, et non « oui » jusqu'à péremption.
      const published = new Set(sp.attributes.map((a) => a.key));
      for (const cur of current.values()) {
        if (published.has(cur.key) || cur.status !== 'DECLARED' || !isImported(cur.source)) continue;
        await tx.accessibilityAttribute.update({ where: { id: cur.id }, data: { value: null, status: 'UNKNOWN', source: null, collectedAt: null, contested: false } });
        await tx.attributeChange.create({
          data: { placeId: place.id, key: cur.key, oldValue: cur.value, newValue: null, oldStatus: cur.status, newStatus: 'UNKNOWN', cause: `import:${sp.sourceName}` },
        });
        stats.attributesWithdrawn++;
      }
    });
  }
  // Lieux absents du nouvel instantané (fermés, ou doublons désormais fusionnés) : supprimés s'ils ne portent
  // aucune contribution d'utilisateur ; sinon conservés (comptés) pour ne pas perdre d'avis ni de favoris.
  // Retrait limité à l'emprise de la zone de l'instantané (plusieurs zones coexistent en base).
  const bounds = opts.retire ? retireBounds(snap.places, snap.meta.bbox) : null;
  const sources = bounds ? [...new Set(snap.places.map((p) => p.sourceName))] : [];
  for (const sourceName of sources) {
    const keep = new Set(snap.places.filter((p) => p.sourceName === sourceName).map((p) => p.externalId));
    const [south, west, north, east] = bounds!;
    const stale = await prisma.place.findMany({
      where: {
        origin: 'IMPORTED',
        isDemo: false,
        sourceName,
        externalId: { notIn: [...keep] },
        latitude: { gte: south, lte: north },
        longitude: { gte: west, lte: east },
      },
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

/** CLI : `npm run import:pilot` (Nancy), `-- --zone lyon`, `-- --all` (toutes les zones présentes) ou `-- <fichier>`. */
export function cliPlaceFiles(args: string[], dir = PILOT_DIR): string[] {
  if (args.includes('--all')) return zoneFiles(dir).flatMap((z) => (z.places ? [z.places] : []));
  const i = args.indexOf('--zone');
  if (i >= 0) {
    const zone = args[i + 1];
    if (!(PILOT_ZONES as readonly string[]).includes(zone)) throw new Error(`zone inconnue : ${zone} (attendu : ${PILOT_ZONES.join(', ')})`);
    return [path.join(dir, `${zone}.json`)];
  }
  return [args[0] ?? DEFAULT_SNAPSHOT];
}

if (require.main === module) {
  (async () => {
    for (const file of cliPlaceFiles(process.argv.slice(2))) {
      const snap = loadSnapshot(file);
      const s = await importSnapshot(snap, new Date(), { retire: true });
      console.log(`Import ${snap.meta.zone} :`, s);
    }
  })()
    .catch((e) => {
      console.error(e);
      process.exitCode = 1;
    })
    .finally(() => prisma.$disconnect());
}
