import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { ah, HttpError, notFound } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { getFullProfile } from '../profile/service';
import { assertPlaceVisible } from '../places/service';
import { earliestArrival, findStop, latestDepartureBefore, missingNetworks, periodLabel, OutOfValidityError, searchAllStops, snapshotAt, transitSnapshots, transitSource, type Point } from './transit';
import { redact } from '../../lib/redact';
import { denialSchema, deny, isContested, observedDay, observedOnSchema, undeny } from '../places/reports';
import { journeyOptions, obstaclesNear } from './service';
import { alternativesAt, networkAt, NETWORKS } from './networks';

export const moveRouter = Router();

const unavailable = () => new HttpError(503, 'transit_unavailable', 'Horaires de transport non disponibles');

moveRouter.get(
  '/source',
  ah(async (req, res) => {
    const all = transitSnapshots();
    // `transit` : le réseau de la personne (arrêt habituel), sinon le premier. `networks` : tous ceux du serveur.
    const mine = findStop((await getFullProfile(uid(req))).sensitive.homeStopId)?.snapshot ?? all[0];
    res.json({
      transit: mine ? transitSource(mine) : null,
      networks: all.map((n) => transitSource(n)),
      missing: missingNetworks(),
      alternatives: NETWORKS.flatMap((n) => n.alternatives),
    });
  }),
);

moveRouter.get(
  '/stops',
  ah(async (req, res) => {
    const { q } = z.object({ q: z.string().trim().min(2).max(60) }).parse(req.query);
    if (!transitSnapshots().length) throw unavailable();
    res.json({ items: searchAllStops(q) });
  }),
);

export const pointSchema = z.union([
  z.object({ stopId: z.string().max(40) }),
  z.object({ placeId: z.string().uuid() }),
  z.object({ lat: z.number().min(-90).max(90), lon: z.number().min(-180).max(180), label: z.string().max(80).optional() }),
  z.object({ home: z.literal(true) }),
]);

async function resolvePoint(userId: string, p: z.infer<typeof pointSchema>, homeStopId: string | null): Promise<Point> {
  if ('home' in p) {
    const st = findStop(homeStopId)?.stop;
    if (!st) throw new HttpError(400, 'home_stop_missing', 'Choisissez votre arrêt de départ habituel dans votre profil');
    return { lat: st.lat, lon: st.lon, label: st.name };
  }
  if ('stopId' in p) {
    const st = findStop(p.stopId)?.stop;
    if (!st) throw notFound('Arrêt');
    return { lat: st.lat, lon: st.lon, label: st.name };
  }
  if ('placeId' in p) {
    await assertPlaceVisible(p.placeId);
    const place = await prisma.place.findUniqueOrThrow({ where: { id: p.placeId }, select: { name: true, latitude: true, longitude: true } });
    return { lat: place.latitude, lon: place.longitude, label: place.name };
  }
  void userId;
  return { lat: p.lat, lon: p.lon, label: p.label ?? 'Point choisi' };
}

export const journeySchema = z
  .object({
    from: pointSchema,
    to: pointSchema,
    departAt: z.coerce.date().optional(),
    arriveBy: z.coerce.date().optional(),
  })
  .refine((b) => !!b.departAt !== !!b.arriveBy, 'Indiquez departAt OU arriveBy');

/** Itinéraire calculé sur les horaires réels (théoriques) ; l'accessibilité n'est jamais supposée. */
moveRouter.post(
  '/journeys',
  ah(async (req, res) => {
    const body = journeySchema.parse(req.body);
    const userId = uid(req);
    const profile = await getFullProfile(userId);
    const from = await resolvePoint(userId, body.from, profile.sensitive.homeStopId);
    const to = await resolvePoint(userId, body.to, profile.sensitive.homeStopId);
    const opts = journeyOptions(profile);
    const s = snapshotAt(from);
    // Départ dans une ville dont les horaires ne sont pas chargés : le dire, plutôt que « aucun trajet » d'un autre réseau.
    if (!s || (networkAt(from) && networkAt(from)!.id !== s.network.id)) throw unavailable();
    try {
      const journey = body.departAt
        ? earliestArrival(s, from, to, body.departAt, opts)
        : latestDepartureBefore(s, from, to, new Date(body.arriveBy!.getTime() - 3 * 3600_000), body.arriveBy!, opts);
      const obstacles = journey ? await obstaclesNear([from, to, ...journey.legs.flatMap((l) => (l.kind === 'ride' ? [l.from, l.to] : []))]) : [];
      res.json({
        method: 'calculated',
        journey,
        obstacles,
        assumptions: [`Marche ou fauteuil : ${opts.speedSource}, distance à vol d'oiseau × 1,3.`, `Marge de correspondance : ${Math.round(opts.transferBufferS / 60)} min.`],
        source: transitSource(s),
        alternatives: alternativesAt(to),
      });
    } catch (e) {
      if (e instanceof OutOfValidityError) {
        throw new HttpError(422, 'outside_timetable', `Date hors de la période des horaires publiés (${periodLabel(s)})`);
      }
      throw e;
    }
  }),
);

// ── Signalement d'obstacles ────────────────────────────────────────────────────
const KIND = ['ELEVATOR_OUT_OF_ORDER', 'SIDEWALK_BLOCKED', 'WORKS', 'MISSING_RAMP', 'STEP_OR_CURB', 'STOP_INACCESSIBLE', 'OTHER'] as const;
export const obstacleSchema = z.object({
  kind: z.enum(KIND),
  description: z.string().trim().max(500).optional(),
  lat: z.number().min(-90).max(90).optional(),
  lon: z.number().min(-180).max(180).optional(),
  stopId: z.string().max(40).optional(),
  /** Durée prévue de l'obstacle (jours) : 1 à 90, 7 par défaut. */
  durationDays: z.number().int().min(1).max(90).default(7),
  /** Jour de l'observation, AAAA-MM-JJ. */
  observedOn: observedOnSchema,
});

moveRouter.post(
  '/obstacles',
  ah(async (req, res) => {
    const b = obstacleSchema.parse(req.body);
    let { lat, lon } = b;
    if (b.stopId) {
      const st = findStop(b.stopId)?.stop;
      if (!st) throw notFound('Arrêt');
      lat = st.lat;
      lon = st.lon;
    }
    if (lat == null || lon == null) throw new HttpError(400, 'location_required', 'Choisissez un arrêt ou une position');
    const userId = uid(req);
    const observedOn = observedDay(b.observedOn);
    const me = await prisma.user.findUniqueOrThrow({ where: { id: userId }, select: { displayName: true } });
    const { text } = redact(b.description, [me.displayName]);
    const expiresAt = new Date(Date.now() + b.durationDays * 86400_000);
    // Le même obstacle, encore en attente : on le met à jour au lieu de l'empiler.
    const same = await prisma.obstacleReport.findFirst({ where: { userId, kind: b.kind, status: 'PENDING', expiresAt: { gt: new Date() }, ...(b.stopId ? { stopId: b.stopId } : { stopId: null, lat, lon }) } });
    if (same) {
      const o = await prisma.obstacleReport.update({ where: { id: same.id }, data: { observedOn, expiresAt, ...(text ? { description: text } : {}) } });
      res.status(201).json({ id: o.id, status: o.status, expiresAt: o.expiresAt, message: 'Vous l’aviez déjà signalé : la date est mise à jour.' });
      return;
    }
    // Anti-abus simple : 20 signalements en attente maximum par compte.
    const pending = await prisma.obstacleReport.count({ where: { userId, status: 'PENDING' } });
    if (pending >= 20) throw new HttpError(429, 'too_many_pending', 'Trop de signalements en attente de modération');
    const o = await prisma.obstacleReport.create({
      data: { userId, kind: b.kind, description: text, lat, lon, stopId: b.stopId ?? null, observedOn, expiresAt },
    });
    res.status(201).json({ id: o.id, status: o.status, expiresAt: o.expiresAt, message: 'Merci : le signalement sera visible après vérification par la modération.' });
  }),
);

/** Obstacles publiés dans une zone (et les miens, quel que soit leur statut). */
moveRouter.get(
  '/obstacles',
  ah(async (req, res) => {
    const q = z
      .object({ minLat: z.coerce.number(), maxLat: z.coerce.number(), minLon: z.coerce.number(), maxLon: z.coerce.number() })
      .partial()
      .parse(req.query);
    const userId = uid(req);
    const box = q.minLat != null && q.maxLat != null && q.minLon != null && q.maxLon != null ? { lat: { gte: q.minLat, lte: q.maxLat }, lon: { gte: q.minLon, lte: q.maxLon } } : {};
    const rows = await prisma.obstacleReport.findMany({
      where: { ...box, OR: [{ status: 'PUBLISHED', expiresAt: { gt: new Date() } }, { userId }] },
      orderBy: { createdAt: 'desc' },
      take: 200,
      include: { denials: { select: { userId: true, observedOn: true } } },
    });
    res.json({
      items: rows.map((o) => ({
        id: o.id,
        kind: o.kind,
        description: o.description,
        lat: o.lat,
        lon: o.lon,
        stopId: o.stopId,
        status: o.status,
        expiresAt: o.expiresAt,
        createdAt: o.createdAt,
        observedOn: o.observedOn.toISOString().slice(0, 10),
        contested: isContested(o),
        deniedByMe: o.denials.some((d) => d.userId === userId),
        mine: o.userId === userId,
      })),
    });
  }),
);

/** « Je n'ai pas vu cet obstacle » : l'information devient incertaine, elle n'est pas effacée. */
moveRouter.put('/obstacles/:id/denial', ah(async (req, res) => {
  await deny(uid(req), { obstacleId: z.string().uuid().parse(req.params.id) }, denialSchema.parse(req.body ?? {}).observedOn);
  res.status(204).end();
}));
moveRouter.delete('/obstacles/:id/denial', ah(async (req, res) => {
  await undeny(uid(req), { obstacleId: z.string().uuid().parse(req.params.id) });
  res.status(204).end();
}));

/** L'auteur peut déclarer l'obstacle levé ou retirer son signalement. */
moveRouter.post(
  '/obstacles/:id/resolve',
  ah(async (req, res) => {
    const id = z.string().uuid().parse(req.params.id);
    const r = await prisma.obstacleReport.updateMany({ where: { id, userId: uid(req), status: { in: ['PENDING', 'PUBLISHED'] } }, data: { status: 'RESOLVED' } });
    if (!r.count) throw notFound('Signalement');
    res.status(204).end();
  }),
);
