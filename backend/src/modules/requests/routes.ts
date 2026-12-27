import { Router, type Request } from 'express';
import { z } from 'zod';
import { uid } from '../../lib/auth';
import { ah } from '../../lib/errors';
import { prisma } from '../../lib/prisma';
import { getFullProfile } from '../profile/service';
import { change, changeSchema, create, list, own, preview, readSchema, requestSchema, view } from './service';

export const requestsRouter = Router();
const id = (req: Request) => z.string().uuid().parse(req.params.id);
const query = z.object({ planId: z.string().uuid().optional(), tripId: z.string().uuid().optional() }).strict();

requestsRouter.get('/', ah(async (req, res) => void res.json({ items: await list(uid(req), query.parse(req.query)) })));
requestsRouter.post('/', ah(async (req, res) => void res.status(201).json(await view(await create(uid(req), requestSchema.parse(req.body)), await getFullProfile(uid(req))))));
requestsRouter.get('/:id', ah(async (req, res) => void res.json(await view(await own(uid(req), id(req)), await getFullProfile(uid(req))))));
requestsRouter.post('/:id/read', ah(async (req, res) => void res.json(preview(await own(uid(req), id(req)), readSchema.parse(req.body)))));
requestsRouter.post('/:id/changes', ah(async (req, res) => void res.json(await change(uid(req), id(req), changeSchema.parse(req.body)))));
requestsRouter.delete('/:id', ah(async (req, res) => {
  await own(uid(req), id(req));
  await prisma.requestFile.deleteMany({ where: { id: id(req), userId: uid(req) } });
  res.status(204).end();
}));
