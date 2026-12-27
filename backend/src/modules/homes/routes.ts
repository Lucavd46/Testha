import { Router, type Request } from 'express';
import { z } from 'zod';
import { uid } from '../../lib/auth';
import { ah } from '../../lib/errors';
import { prisma } from '../../lib/prisma';
import { localDateStr } from '../../lib/tz';
import { getFullProfile } from '../profile/service';
import { readAd } from './read';
import { change, changeSearch, create, getHome, getSearch, homeChangeSchema, homeSchema, list, own, searchChangeSchema, visit, visitSchema } from './service';

export const homesRouter = Router();
const id = (req: Request) => z.string().uuid().parse(req.params.id);
/** Montant mensuel maximal en centimes. */
export const listQuery = z.object({ maxCents: z.coerce.number().int().min(0).max(100_000_000).optional() }).strict();
export const readSchema = z.object({ text: z.string().trim().min(1).max(8000) }).strict();

homesRouter.get('/', ah(async (req, res) => void res.json(await list(uid(req), listQuery.parse(req.query).maxCents ?? null))));
homesRouter.post('/', ah(async (req, res) => void res.status(201).json(await create(uid(req), homeSchema.parse(req.body)))));
/** Lecture d'une annonce collée : des propositions, rien n'est enregistré ni téléchargé. */
homesRouter.post('/read', ah(async (req, res) => {
  const { timeZone } = await getFullProfile(uid(req));
  res.json({ found: readAd(readSchema.parse(req.body).text, localDateStr(new Date(), timeZone)) });
}));
homesRouter.get('/search', ah(async (req, res) => void res.json(await getSearch(uid(req)))));
homesRouter.post('/search/changes', ah(async (req, res) => void res.json(await changeSearch(uid(req), searchChangeSchema.parse(req.body)))));
homesRouter.get('/:id', ah(async (req, res) => void res.json(await getHome(uid(req), id(req)))));
homesRouter.post('/:id/changes', ah(async (req, res) => void res.json(await change(uid(req), id(req), homeChangeSchema.parse(req.body)))));
homesRouter.post('/:id/visits', ah(async (req, res) => void res.json(await visit(uid(req), id(req), visitSchema.parse(req.body)))));
homesRouter.delete('/:id', ah(async (req, res) => {
  await own(uid(req), id(req));
  await prisma.homeListing.deleteMany({ where: { id: id(req), userId: uid(req) } });
  res.status(204).end();
}));
