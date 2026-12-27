import { Router, type Request } from 'express';
import { z } from 'zod';
import { uid } from '../../lib/auth';
import { ah } from '../../lib/errors';
import { prisma } from '../../lib/prisma';
import { change, changeSchema, view, viewQuery } from './service';

export const accessesRouter = Router();
const place = (req: Request) => z.string().uuid().parse(req.params.placeId);

accessesRouter.get('/:placeId', ah(async (req, res) => void res.json(await view(uid(req), place(req), viewQuery.parse(req.query)))));
accessesRouter.post('/:placeId/changes', ah(async (req, res) => void res.json(await change(uid(req), place(req), changeSchema.parse(req.body), viewQuery.parse(req.query)))));
accessesRouter.delete('/:placeId', ah(async (req, res) => {
  await prisma.accessMap.deleteMany({ where: { userId: uid(req), placeId: place(req) } });
  res.status(204).end();
}));
