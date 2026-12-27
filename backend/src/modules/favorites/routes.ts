import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { ah } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { getFullProfile } from '../profile/service';
import { assertPlaceVisible, demoFilter, placeSummary } from '../places/service';
import { openReports } from '../places/reports';

export const favoritesRouter = Router();

favoritesRouter.get(
  '/',
  ah(async (req, res) => {
    const userId = uid(req);
    const profile = await getFullProfile(userId);
    const favs = await prisma.favorite.findMany({
      where: { userId, place: demoFilter() },
      orderBy: { createdAt: 'desc' },
      include: { place: { include: { attributes: true, reports: openReports() } } },
    });
    res.json({ items: favs.map((f) => placeSummary(f.place, profile.sensitive)) });
  }),
);

favoritesRouter.put(
  '/:placeId',
  ah(async (req, res) => {
    const placeId = z.string().uuid().parse(req.params.placeId);
    const userId = uid(req);
    await assertPlaceVisible(placeId);
    await prisma.favorite.upsert({ where: { userId_placeId: { userId, placeId } }, create: { userId, placeId }, update: {} });
    res.status(204).end();
  }),
);

favoritesRouter.delete(
  '/:placeId',
  ah(async (req, res) => {
    const placeId = z.string().uuid().parse(req.params.placeId);
    await prisma.favorite.deleteMany({ where: { userId: uid(req), placeId } });
    res.status(204).end();
  }),
);
