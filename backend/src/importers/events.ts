import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { prisma } from '../lib/prisma';
import { PILOT_DIR, PILOT_ZONES, retireBounds, zoneFiles, type BBox } from './pilot';

/**
 * Import des événements réels Freedom Night (instantané produit par tools/pilot-data/build_events.py
 * à partir de DATAtourisme, Licence Ouverte / Etalab).
 *
 *  - jamais isDemo ; aucun champ complété ou deviné : ce que la source ne publie pas reste null ;
 *  - idempotent : upsert par (source, sourceId) ;
 *  - retire (CLI uniquement) : supprime les événements de la source absents de l'instantané ;
 *  - lien vers un lieu UNLIMITED seulement si coordonnées à moins de 40 m ET nom de lieu proche.
 */
export interface SnapshotEvent {
  sourceId: string;
  sourceUrl?: string | null;
  title: string;
  description?: string | null;
  types: string[];
  performers?: string[];
  startDate: string;
  endDate?: string | null;
  allDay: boolean;
  venueName?: string | null;
  street?: string | null;
  postalCode?: string | null;
  city?: string | null;
  lat?: number | null;
  lon?: number | null;
  email?: string | null;
  phone?: string | null;
  website?: string | null;
  bookingUrl?: string | null;
  priceText?: string | null;
  accessibilityText?: string | null;
  accessibilityLabels?: string[];
  sourceUpdatedAt?: string | null;
}
export interface EventsSnapshot {
  meta: { source: string; license: string; url: string; fetchedAt: string; zone: string; zoneId?: string; bbox?: BBox; counts: Record<string, number> };
  events: SnapshotEvent[];
}

export const DEFAULT_EVENTS =
  [path.join(__dirname, '..', '..', 'data'), path.join(__dirname, '..', '..', '..', 'data'), path.join(process.cwd(), 'data')]
    .map((d) => path.join(d, 'pilot', 'nancy-events.json'))
    .find((f) => existsSync(f)) ?? path.join(process.cwd(), 'data', 'pilot', 'nancy-events.json');

const norm = (s: string) =>
  s
    .normalize('NFD')
    .replace(/\p{M}/gu, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .split(' ')
    .filter((w) => w.length > 2 && !GENERIC.has(w));
const GENERIC = new Set(['les', 'des', 'the', 'rue', 'salle', 'nancy', 'lyon', 'musee', 'place', 'restaurant', 'theatre', 'espace', 'centre']);
/** Ressemblance des noms : part des mots distinctifs communs (Jaccard). */
function nameSimilarity(a: string, b: string) {
  const x = new Set(norm(a));
  const y = new Set(norm(b));
  if (!x.size || !y.size) return 0;
  let inter = 0;
  for (const w of x) if (y.has(w)) inter++;
  return inter / (x.size + y.size - inter);
}

function distM(a: number, b: number, c: number, d: number) {
  const r = 6371000;
  const x = ((d - b) * Math.PI) / 180 * Math.cos((((a + c) / 2) * Math.PI) / 180);
  const y = ((c - a) * Math.PI) / 180;
  return Math.sqrt(x * x + y * y) * r;
}

export async function importEvents(snap: EventsSnapshot, opts: { retire?: boolean } = {}) {
  const stats = { created: 0, updated: 0, linked: 0, retired: 0 };
  const source = snap.meta.source;
  const places = await prisma.place.findMany({ where: { isDemo: false }, select: { id: true, name: true, latitude: true, longitude: true } });
  for (const e of snap.events) {
    let placeId: string | null = null;
    // Une place publique (« Place Vaudémont ») n'est pas un établissement : jamais liée.
    if (e.lat != null && e.lon != null && e.venueName && !/^place\s/i.test(e.venueName)) {
      const match = places.find((p) => distM(e.lat!, e.lon!, p.latitude, p.longitude) <= 40 && nameSimilarity(e.venueName!, p.name) >= 0.34);
      if (match) {
        placeId = match.id;
        stats.linked++;
      }
    }
    const data = {
      sourceUrl: e.sourceUrl ?? null,
      license: snap.meta.license,
      title: e.title,
      description: e.description ?? null,
      types: e.types,
      performers: e.performers ?? [],
      startDate: new Date(e.startDate),
      endDate: e.endDate ? new Date(e.endDate) : null,
      allDay: e.allDay,
      venueName: e.venueName ?? null,
      street: e.street ?? null,
      postalCode: e.postalCode ?? null,
      city: e.city ?? null,
      lat: e.lat ?? null,
      lon: e.lon ?? null,
      email: e.email ?? null,
      phone: e.phone ?? null,
      website: e.website ?? null,
      bookingUrl: e.bookingUrl ?? null,
      priceText: e.priceText ?? null,
      accessibilityText: e.accessibilityText ?? null,
      accessibilityLabels: e.accessibilityLabels ?? [],
      sourceUpdatedAt: e.sourceUpdatedAt ? new Date(e.sourceUpdatedAt) : null,
      importedAt: new Date(),
      placeId,
      isDemo: false,
    };
    const existing = await prisma.cultureEvent.findUnique({ where: { source_sourceId: { source, sourceId: e.sourceId } }, select: { id: true } });
    if (existing) {
      await prisma.cultureEvent.update({ where: { id: existing.id }, data });
      stats.updated++;
    } else {
      await prisma.cultureEvent.create({ data: { ...data, source, sourceId: e.sourceId } });
      stats.created++;
    }
  }
  // Retrait limité à l'emprise de la zone de l'instantané : importer Lyon ne retire pas les événements de Nancy.
  // Un événement sans coordonnées n'est jamais retiré automatiquement.
  const located = snap.events.filter((e) => e.lat != null && e.lon != null).map((e) => ({ latitude: e.lat!, longitude: e.lon! }));
  const bounds = opts.retire ? retireBounds(located, snap.meta.bbox) : null;
  if (bounds) {
    const [south, west, north, east] = bounds;
    const keep = snap.events.map((e) => e.sourceId);
    const r = await prisma.cultureEvent.deleteMany({
      where: { source, sourceId: { notIn: keep }, lat: { gte: south, lte: north }, lon: { gte: west, lte: east } },
    });
    stats.retired = r.count;
  }
  return stats;
}

/** CLI : `npm run import:events` (Nancy), `-- --zone lyon`, `-- --all` ou `-- <fichier>`. */
export function cliEventFiles(args: string[], dir = PILOT_DIR): string[] {
  if (args.includes('--all')) return zoneFiles(dir).flatMap((z) => (z.events ? [z.events] : []));
  const i = args.indexOf('--zone');
  if (i >= 0) {
    const zone = args[i + 1];
    if (!(PILOT_ZONES as readonly string[]).includes(zone)) throw new Error(`zone inconnue : ${zone} (attendu : ${PILOT_ZONES.join(', ')})`);
    return [path.join(dir, `${zone}-events.json`)];
  }
  return [args[0] ?? DEFAULT_EVENTS];
}

if (require.main === module) {
  (async () => {
    for (const file of cliEventFiles(process.argv.slice(2))) {
      const snap = JSON.parse(readFileSync(file, 'utf8')) as EventsSnapshot;
      const s = await importEvents(snap, { retire: true });
      console.log(JSON.stringify({ file, ...s }));
    }
    await prisma.$disconnect();
  })()
    .catch(async (e) => {
      console.error(e);
      await prisma.$disconnect();
      process.exit(1);
    });
}
