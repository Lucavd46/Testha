import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { ah, HttpError } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { briefing, briefingSchema, getSettings, listMemories, memorySchema, MODULE_LABELS, MODULES, settingsSchema, updateSettings } from './service';

export const copilotRouter = Router();

copilotRouter.get(
  '/settings',
  ah(async (req, res) => {
    res.json({ ...(await getSettings(uid(req))), modules: MODULES.map((m) => ({ key: m, ...MODULE_LABELS[m] })) });
  }),
);

copilotRouter.patch(
  '/settings',
  ah(async (req, res) => {
    res.json({ ...(await updateSettings(uid(req), settingsSchema.parse(req.body))), modules: MODULES.map((m) => ({ key: m, ...MODULE_LABELS[m] })) });
  }),
);

copilotRouter.get(
  '/memory',
  ah(async (req, res) => {
    const userId = uid(req);
    res.json({ memoryOn: (await getSettings(userId)).memoryOn, items: await listMemories(userId) });
  }),
);

copilotRouter.post(
  '/memory',
  ah(async (req, res) => {
    const userId = uid(req);
    if (!(await getSettings(userId)).memoryOn) throw new HttpError(409, 'memory_off', 'La mémoire du Copilot est désactivée dans vos réglages.');
    const body = memorySchema.parse(req.body);
    if ((await prisma.copilotMemory.count({ where: { userId } })) >= 100) throw new HttpError(409, 'memory_full', 'Mémoire pleine (100 éléments) : supprimez-en avant d’ajouter.');
    res.status(201).json(await prisma.copilotMemory.create({ data: { ...body, userId } }));
  }),
);

copilotRouter.patch(
  '/memory/:id',
  ah(async (req, res) => {
    const userId = uid(req);
    const id = z.string().uuid().parse(req.params.id);
    const body = memorySchema.partial().parse(req.body);
    const r = await prisma.copilotMemory.updateMany({ where: { id, userId }, data: body });
    if (!r.count) throw new HttpError(404, 'not_found', 'Souvenir introuvable');
    res.json(await prisma.copilotMemory.findFirstOrThrow({ where: { id, userId } }));
  }),
);

copilotRouter.delete(
  '/memory/:id',
  ah(async (req, res) => {
    await prisma.copilotMemory.deleteMany({ where: { id: z.string().uuid().parse(req.params.id), userId: uid(req) } });
    res.status(204).end();
  }),
);

copilotRouter.delete(
  '/memory',
  ah(async (req, res) => {
    await prisma.copilotMemory.deleteMany({ where: { userId: uid(req) } });
    res.status(204).end();
  }),
);

copilotRouter.get(
  '/briefing',
  ah(async (req, res) => {
    const { date } = briefingSchema.parse(req.query);
    res.json(await briefing(uid(req), date));
  }),
);
