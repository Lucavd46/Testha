import { Router } from 'express';
import { z } from 'zod';
import { PlaceCategory, ReportType, AccessKey } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { ah, HttpError } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { getFullProfile } from '../profile/service';
import { placeDetail, searchPlaces } from './service';

export const placesRouter = Router();

const csv = <T extends z.ZodTypeAny>(item: T) =>
  z.preprocess((v) => (typeof v === 'string' ? v.split(',').filter(Boolean) : v), z.array(item));

const searchSchema = z.object({
  q: z.string().trim().max(100).optional(),
  city: z.string().trim().max(80).optional(),
  category: csv(z.nativeEnum(PlaceCategory)).optional(),
  lat: z.coerce.number().min(-90).max(90).optional(),
  lng: z.coerce.number().min(-180).max(180).optional(),
  radiusKm: z.coerce.number().min(0.1).max(100).optional(),
  matchMyNeeds: z.enum(['true', 'false']).optional(),
  limit: z.coerce.number().int().min(1).max(200).optional(),
  offset: z.coerce.number().int().min(0).max(10000).optional(),
  includeDemo: z.enum(['true', 'false']).optional(),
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

placesRouter.get(
  '/:id',
  ah(async (req, res) => {
    const profile = await getFullProfile(uid(req));
    res.json(await placeDetail(z.string().uuid().parse(req.params.id), uid(req), profile.sensitive));
  }),
);

const reviewSchema = z.object({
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
    await prisma.place.findUniqueOrThrow({ where: { id: placeId } });
    const review = await prisma.review.upsert({
      where: { placeId_userId: { placeId, userId } },
      create: { placeId, userId, ...body },
      update: body,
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

const reportSchema = z.object({
  type: z.nativeEnum(ReportType),
  description: z.string().trim().max(1000).nullable().optional(),
});

placesRouter.post(
  '/:id/reports',
  ah(async (req, res) => {
    const placeId = z.string().uuid().parse(req.params.id);
    const body = reportSchema.parse(req.body);
    const userId = uid(req);
    await prisma.place.findUniqueOrThrow({ where: { id: placeId } });
    // Anti-abus simple : 10 signalements max par utilisateur et par 24 h.
    const recent = await prisma.report.count({ where: { userId, createdAt: { gte: new Date(Date.now() - 86400_000) } } });
    if (recent >= 10) throw new HttpError(429, 'rate_limited', 'Limite de signalements atteinte pour aujourd’hui');
    const report = await prisma.report.create({ data: { placeId, userId, ...body } });
    res.status(201).json(report);
  }),
);

const contributionSchema = z.object({
  key: z.nativeEnum(AccessKey),
  value: z.string().trim().min(1).max(200),
});

/**
 * Contribution communautaire : enregistrée comme « déclarée », jamais « vérifiée ».
 * Une information vérifiée n'est pas écrasée : un signalement est créé à la place.
 */
placesRouter.post(
  '/:id/contributions',
  ah(async (req, res) => {
    const placeId = z.string().uuid().parse(req.params.id);
    const body = contributionSchema.parse(req.body);
    const userId = uid(req);
    const existing = await prisma.accessibilityAttribute.findUnique({ where: { placeId_key: { placeId, key: body.key } } });
    await prisma.place.findUniqueOrThrow({ where: { id: placeId } });
    if (existing?.status === 'VERIFIED') {
      // Une contribution divergente ne remplace pas l'info vérifiée, mais la marque « contestée »
      // (traitée comme inconnue) jusqu'à modération.
      const diverges = existing.value !== body.value;
      const [report] = await prisma.$transaction([
        prisma.report.create({ data: { placeId, userId, type: 'INACCURATE_INFO', description: `Contribution sur ${body.key} : ${body.value}` } }),
        ...(diverges ? [prisma.accessibilityAttribute.update({ where: { id: existing.id }, data: { contested: true } })] : []),
      ]);
      return res.status(202).json({ outcome: diverges ? 'contested' : 'report_created', report });
    }
    const attr = await prisma.accessibilityAttribute.upsert({
      where: { placeId_key: { placeId, key: body.key } },
      create: { placeId, key: body.key, value: body.value, status: 'DECLARED', source: 'Communauté UNLIMITED', collectedAt: new Date() },
      update: {
        value: body.value,
        status: 'DECLARED',
        source: 'Communauté UNLIMITED',
        verifiedAt: null,
        collectedAt: new Date(),
        // Deux déclarations divergentes : contradiction signalée.
        contested: existing?.status === 'DECLARED' && existing.value !== body.value,
      },
    });
    res.status(201).json({ outcome: 'declared', attribute: attr });
  }),
);
