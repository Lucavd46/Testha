import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { prisma } from '../lib/prisma';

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
  meta: { source: string; license: string; url: string; fetchedAt: string; zone: string; counts: Record<string, number> };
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
const GENERIC = new Set(['les', 'des', 'the', 'rue', 'salle', 'nancy', 'musee', 'place', 'restaurant', 'theatre', 'espace', 'centre']);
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
  if (opts.retire) {
    const keep = snap.events.map((e) => e.sourceId);
    const r = await prisma.cultureEvent.deleteMany({ where: { source, sourceId: { notIn: keep } } });
    stats.retired = r.count;
  }
  return stats;
}

if (require.main === module) {
  const file = process.argv[2] ?? DEFAULT_EVENTS;
  const snap = JSON.parse(readFileSync(file, 'utf8')) as EventsSnapshot;
  importEvents(snap, { retire: true })
    .then((s) => {
      console.log(JSON.stringify({ file, ...s }));
      return prisma.$disconnect();
    })
    .catch(async (e) => {
      console.error(e);
      await prisma.$disconnect();
      process.exit(1);
    });
}
