import { Router, type Request } from 'express';
import { z } from 'zod';
import { uid } from '../../lib/auth';
import { ah } from '../../lib/errors';
import { prisma } from '../../lib/prisma';
import { getFullProfile } from '../profile/service';
import { change, changeSchema, create, list, lodgingSchema, own, view } from './service';

export const lodgingsRouter = Router();
const id = (req: Request) => z.string().uuid().parse(req.params.id);
const query = z.object({ placeId: z.string().uuid().optional(), tripId: z.string().uuid().optional() }).strict();

lodgingsRouter.get('/', ah(async (req, res) => void res.json({ items: await list(uid(req), await getFullProfile(uid(req)), query.parse(req.query)) })));
lodgingsRouter.post('/', ah(async (req, res) => {
  const p = await getFullProfile(uid(req));
  res.status(201).json(await view(await create(uid(req), lodgingSchema.parse(req.body), p), p));
}));
lodgingsRouter.get('/:id', ah(async (req, res) => void res.json(await view(await own(uid(req), id(req)), await getFullProfile(uid(req))))));
lodgingsRouter.post('/:id/changes', ah(async (req, res) => void res.json(await change(uid(req), id(req), changeSchema.parse(req.body)))));
lodgingsRouter.delete('/:id', ah(async (req, res) => {
  await own(uid(req), id(req));
  await prisma.lodging.deleteMany({ where: { id: id(req), userId: uid(req) } });
  res.status(204).end();
}));
