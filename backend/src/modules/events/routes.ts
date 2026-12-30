import { nancyOnly, realNancy } from '../../lib/catalogue';
import { Router } from 'express';
import type { Prisma } from '@prisma/client';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { ah, notFound } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { config } from '../../config';

/**
 * Freedom Night : concerts, spectacles et soirées réels (DATAtourisme, Licence Ouverte).
 * Règles : aucun événement, tarif ou billet n'est inventé. Ce que la source ne publie pas est
 * renvoyé à null et affiché « non communiqué ». Aucune disponibilité de billets n'est simulée :
 * la seule action proposée est le lien officiel publié par la source.
 */
export const eventsRouter = Router();

export const eventSearchSchema = z.object({
  q: z.string().trim().max(80).optional(),
  city: z.string().trim().max(80).optional(),
  genre: z.string().trim().max(60).optional(),
  from: z.coerce.date().optional(),
  to: z.coerce.date().optional(),
  page: z.coerce.number().int().min(1).max(500).default(1),
  pageSize: z.coerce.number().int().min(1).max(50).default(20),
});

export function eventVisibility(now = new Date()): Prisma.CultureEventWhereInput {
  const today = new Date(now.getTime() - 12 * 3600_000);
  return {
    ...(nancyOnly() ? realNancy : config.SHOW_DEMO_DATA ? {} : { isDemo: false }),
    OR: [{ endDate: { gte: today } }, { endDate: null, startDate: { gte: today } }],
  };
}

export function eventWhere(q: z.infer<typeof eventSearchSchema>, now = new Date()): Prisma.CultureEventWhereInput {
  const and: Prisma.CultureEventWhereInput[] = [eventVisibility(now)];
  if (q.q) {
    const words = q.q.split(/\s+/).filter(Boolean).slice(0, 5);
    for (const w of words) {
      and.push({
        OR: [
          { title: { contains: w, mode: 'insensitive' } },
          { description: { contains: w, mode: 'insensitive' } },
          { venueName: { contains: w, mode: 'insensitive' } },
          { performers: { has: w } },
          { types: { has: w } },
        ],
      });
    }
  }
  if (q.city) and.push({ city: { equals: q.city, mode: 'insensitive' } });
  if (q.genre) and.push({ types: { has: q.genre } });
  // Un événement sur plusieurs jours est retenu s'il chevauche l'intervalle demandé.
  if (q.from) and.push({ OR: [{ endDate: { gte: q.from } }, { endDate: null, startDate: { gte: q.from } }] });
  if (q.to) and.push({ startDate: { lte: q.to } });
  return { AND: and };
}

type Row = Prisma.CultureEventGetPayload<object>;
export function eventSummary(e: Row, favorite = false) {
  return {
    id: e.id,
    title: e.title,
    types: e.types,
    startDate: e.startDate,
    endDate: e.endDate,
    allDay: e.allDay,
    venueName: e.venueName,
    city: e.city,
    lat: e.lat,
    lon: e.lon,
    hasBookingLink: !!e.bookingUrl,
    hasAccessibilityInfo: !!(e.accessibilityText || e.accessibilityLabels.length),
    isDemo: e.isDemo,
    favorite,
  };
}

export function eventDetail(e: Row, favorite = false) {
  return {
    ...eventSummary(e, favorite),
    description: e.description,
    performers: e.performers,
    street: e.street,
    postalCode: e.postalCode,
    placeId: e.placeId,
    // Contacts et liens tels que publiés par la source.
    contacts: { email: e.email, phone: e.phone, website: e.website },
    bookingUrl: e.bookingUrl,
    priceText: e.priceText,
    accessibility: {
      text: e.accessibilityText,
      labels: e.accessibilityLabels,
      // Rien n'est déduit : sans information publiée, on oriente vers l'organisateur.
      status: e.accessibilityText || e.accessibilityLabels.length ? 'published_by_source' : 'not_published',
      advice:
        e.accessibilityText || e.accessibilityLabels.length
          ? "Information publiée par la source : confirmez les places PMR et l'accueil de votre accompagnant·e auprès de l'organisateur."
          : "Places PMR et accompagnateurs : non communiqué par la source. Contactez l'organisateur avant de réserver.",
    },
    ticketAvailability: {
      status: 'unknown',
      note: "La disponibilité des billets n'est pas connue d'UNLIMITED : aucune billetterie n'est connectée. Vérifiez sur le lien officiel.",
    },
    provenance: { source: e.source, sourceId: e.sourceId, sourceUrl: e.sourceUrl, license: e.license, sourceUpdatedAt: e.sourceUpdatedAt, importedAt: e.importedAt },
  };
}

eventsRouter.get(
  '/',
  ah(async (req, res) => {
    const q = eventSearchSchema.parse(req.query);
    const where = eventWhere(q);
    const [total, rows] = await Promise.all([
      prisma.cultureEvent.count({ where }),
      prisma.cultureEvent.findMany({ where, orderBy: [{ startDate: 'asc' }, { title: 'asc' }], skip: (q.page - 1) * q.pageSize, take: q.pageSize }),
    ]);
    const favs = new Set((await prisma.eventFavorite.findMany({ where: { userId: uid(req), eventId: { in: rows.map((r) => r.id) } } })).map((f) => f.eventId));
    res.json({ items: rows.map((r) => eventSummary(r, favs.has(r.id))), page: q.page, pageSize: q.pageSize, total, hasMore: q.page * q.pageSize < total });
  }),
);

/** Villes et genres disponibles (pour les filtres). */
eventsRouter.get(
  '/facets',
  ah(async (_req, res) => {
    const rows = await prisma.cultureEvent.findMany({ where: eventVisibility(), select: { city: true, types: true } });
    const count = (xs: (string | null)[]) => {
      const m = new Map<string, number>();
      for (const x of xs) if (x) m.set(x, (m.get(x) ?? 0) + 1);
      return [...m.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0], 'fr')).map(([value, n]) => ({ value, count: n }));
    };
    res.json({ cities: count(rows.map((r) => r.city)), genres: count(rows.flatMap((r) => r.types)), total: rows.length });
  }),
);

eventsRouter.get(
  '/favorites',
  ah(async (req, res) => {
    const favs = await prisma.eventFavorite.findMany({ where: { userId: uid(req), event: eventVisibility() }, include: { event: true }, orderBy: { event: { startDate: 'asc' } } });
    res.json({ items: favs.map((f) => eventSummary(f.event, true)) });
  }),
);

async function visibleEvent(id: string) {
  const e = await prisma.cultureEvent.findFirst({ where: { id, ...(nancyOnly() ? realNancy : config.SHOW_DEMO_DATA ? {} : { isDemo: false }) } });
  if (!e) throw notFound('Événement');
  return e;
}

eventsRouter.get(
  '/:id',
  ah(async (req, res) => {
    const e = await visibleEvent(z.string().uuid().parse(req.params.id));
    const fav = await prisma.eventFavorite.findUnique({ where: { userId_eventId: { userId: uid(req), eventId: e.id } } });
    res.json(eventDetail(e, !!fav));
  }),
);

eventsRouter.put(
  '/:id/favorite',
  ah(async (req, res) => {
    const e = await visibleEvent(z.string().uuid().parse(req.params.id));
    await prisma.eventFavorite.upsert({ where: { userId_eventId: { userId: uid(req), eventId: e.id } }, create: { userId: uid(req), eventId: e.id }, update: {} });
    res.status(204).end();
  }),
);

eventsRouter.delete(
  '/:id/favorite',
  ah(async (req, res) => {
    const id = z.string().uuid().parse(req.params.id);
    await prisma.eventFavorite.deleteMany({ where: { userId: uid(req), eventId: id } });
    res.status(204).end();
  }),
);
