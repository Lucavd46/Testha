import { Router } from 'express';
import { z } from 'zod';
import { appealOwn, createReport, denialSchema, deny, outcomeOf, previewReport, reportSchema, resolveOwn, undeny, withdrawOwn } from './reports';
import { PlaceCategory, AccessKey } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { ah, HttpError } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { claimsFor } from '../moderation/claims';
import { getFullProfile } from '../profile/service';
import { serial } from '../together/core';
import { placeDetail, searchPlaces, assertPlaceVisible } from './service';

export const placesRouter = Router();

const csv = <T extends z.ZodTypeAny>(item: T) =>
  z.preprocess((v) => (typeof v === 'string' ? v.split(',').filter(Boolean) : v), z.array(item));

export const searchSchema = z.object({
  q: z.string().trim().max(100).optional(),
  city: z.string().trim().max(80).optional(),
  category: csv(z.nativeEnum(PlaceCategory)).optional(),
  lat: z.coerce.number().min(-90).max(90).optional(),
  lng: z.coerce.number().min(-180).max(180).optional(),
  radiusKm: z.coerce.number().min(0.1).max(100).optional(),
  /** Zone visible de la carte (les quatre bornes ensemble). */
  minLat: z.coerce.number().min(-90).max(90).optional(),
  maxLat: z.coerce.number().min(-90).max(90).optional(),
  minLng: z.coerce.number().min(-180).max(180).optional(),
  maxLng: z.coerce.number().min(-180).max(180).optional(),
  matchMyNeeds: z.enum(['true', 'false']).optional(),
  limit: z.coerce.number().int().min(1).max(200).optional(),
  offset: z.coerce.number().int().min(0).max(10000).optional(),
  includeDemo: z.enum(['true', 'false']).optional(),
  dataset: z.enum(['real', 'demo', 'all']).optional(),
});

placesRouter.get(
  '/',
  ah(async (req, res) => {
    const q = searchSchema.parse(req.query);
    const profile = await getFullProfile(uid(req));
    const result = await searchPlaces(
      { ...q, categories: q.category, excludeUnmet: q.matchMyNeeds === 'true', includeDemo: q.includeDemo ? q.includeDemo === 'true' : undefined },
      profile.sensitive,
    );
    res.json(result);
  }),
);

/** Suivi de mes signalements de lieux : reçu, en cours, traité. Ni la décision détaillée, ni qui l'a prise. */
placesRouter.get(
  '/reports/mine',
  ah(async (req, res) => {
    const userId = uid(req);
    const rows = await prisma.report.findMany({
      where: { userId }, orderBy: { createdAt: 'desc' }, take: 50,
      select: { id: true, type: true, status: true, createdAt: true, moderatedAt: true, expiresAt: true, appealedAt: true, zone: true, observedOn: true, place: { select: { id: true, name: true } } },
    });
    const claims = await claimsFor(prisma, 'PLACE_REPORT', rows.filter((r) => r.status === 'OPEN').map((r) => r.id), userId);
    res.json({ items: rows.map(({ status, moderatedAt, appealedAt, observedOn, ...r }) => ({
      ...r, observedOn: observedOn.toISOString().slice(0, 10), ...outcomeOf({ status, expiresAt: r.expiresAt, appealedAt }), state: status === 'APPEALED' ? 'IN_PROGRESS' : status !== 'OPEN' ? 'DONE' : claims.get(r.id) ? 'IN_PROGRESS' : 'RECEIVED', closedAt: moderatedAt,
    })) });
  }),
);

placesRouter.get(
  '/:id',
  ah(async (req, res) => {
    const profile = await getFullProfile(uid(req));
    res.json(await placeDetail(z.string().uuid().parse(req.params.id), uid(req), profile.sensitive));
  }),
);

export const reviewSchema = z.object({
  rating: z.number().int().min(1).max(5),
  accessibilityRating: z.number().int().min(1).max(5).nullable().optional(),
  comment: z.string().trim().max(1000).nullable().optional(),
});

placesRouter.put(
  '/:id/review',
  ah(async (req, res) => {
    const placeId = z.string().uuid().parse(req.params.id);
    const body = reviewSchema.parse(req.body);
    const userId = uid(req);
    await assertPlaceVisible(placeId);
    const review = await serial(async (tx) => {
      const key = { placeId_userId: { placeId, userId } };
      const previous = await tx.review.findUnique({ where: key, select: { comment: true } });
      // Un commentaire nouveau ou modifié repasse par la relecture ; changer la note seule n'y change rien.
      const changed = !previous || (body.comment !== undefined && (body.comment || null) !== previous.comment);
      const data = {
        ...body, ...(body.comment === '' ? { comment: null } : {}),
        ...(changed ? { commentStatus: 'PENDING' as const, commentReason: null, commentModeratedAt: null, commentModeratorId: null } : {}),
      };
      return tx.review.upsert({ where: key, create: { placeId, userId, ...data }, update: data });
    });
    res.json(review);
  }),
);

placesRouter.delete(
  '/:id/review',
  ah(async (req, res) => {
    const placeId = z.string().uuid().parse(req.params.id);
    await prisma.review.deleteMany({ where: { placeId, userId: uid(req) } });
    res.status(204).end();
  }),
);

placesRouter.post('/:id/reports/preview', ah(async (req, res) => {
  await assertPlaceVisible(z.string().uuid().parse(req.params.id));
  res.json(await previewReport(uid(req), reportSchema.parse(req.body)));
}));

placesRouter.post(
  '/:id/reports',
  ah(async (req, res) => {
    const placeId = z.string().uuid().parse(req.params.id);
    const body = reportSchema.parse(req.body);
    await assertPlaceVisible(placeId);
    res.status(201).json(await createReport(uid(req), placeId, body));
  }),
);

const reportId = (req: { params: Record<string, string> }) => z.string().uuid().parse(req.params.id);
placesRouter.post('/reports/:id/resolve', ah(async (req, res) => { await resolveOwn(uid(req), reportId(req)); res.status(204).end(); }));
placesRouter.post('/reports/:id/appeal', ah(async (req, res) => { await appealOwn(uid(req), reportId(req)); res.status(204).end(); }));
placesRouter.delete('/reports/:id', ah(async (req, res) => { await withdrawOwn(uid(req), reportId(req)); res.status(204).end(); }));
placesRouter.put('/reports/:id/denial', ah(async (req, res) => { await deny(uid(req), { reportId: reportId(req) }, denialSchema.parse(req.body ?? {}).observedOn); res.status(204).end(); }));
placesRouter.delete('/reports/:id/denial', ah(async (req, res) => { await undeny(uid(req), { reportId: reportId(req) }); res.status(204).end(); }));

export const contributionSchema = z.object({
  key: z.nativeEnum(AccessKey),
  value: z.string().trim().min(1).max(200),
});

/**
 * Contribution communautaire (V2) : enregistrée « en attente », appliquée seulement après modération.
 * Si elle contredit l'information affichée, celle-ci passe immédiatement « à revérifier »
 * (traitée comme inconnue) : on préfère l'incertitude à une information peut-être fausse.
 */
placesRouter.post(
  '/:id/contributions',
  ah(async (req, res) => {
    const placeId = z.string().uuid().parse(req.params.id);
    const body = contributionSchema.parse(req.body);
    const userId = uid(req);
    await assertPlaceVisible(placeId);
    const recent = await prisma.contribution.count({ where: { userId, createdAt: { gte: new Date(Date.now() - 86400_000) } } });
    if (recent >= 20) throw new HttpError(429, 'rate_limited', 'Limite de contributions atteinte pour aujourd’hui');
    const existing = await prisma.accessibilityAttribute.findUnique({ where: { placeId_key: { placeId, key: body.key } } });
    const known = existing && existing.status !== 'UNKNOWN' && existing.value != null;
    const contradicts = !!known && existing!.value !== body.value;
    const [contribution] = await prisma.$transaction([
      prisma.contribution.create({
        data: { placeId, userId, key: body.key, value: body.value, previousValue: existing?.value ?? null, previousStatus: existing?.status ?? null, contradicts },
      }),
      ...(contradicts ? [prisma.accessibilityAttribute.update({ where: { id: existing!.id }, data: { contested: true } })] : []),
    ]);
    res.status(202).json({ outcome: contradicts ? 'pending_contested' : 'pending', contribution });
  }),
);
