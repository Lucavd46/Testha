import { Router } from 'express';
import { uid } from '../../lib/auth';
import { ah } from '../../lib/errors';
import { dismiss, dismissedList, dismissSchema, ideaCostsSchema, ideaKey, readNotes, REASONS, restore, saveSettings, setCosts, settingsSchema } from './notes';
import { ideasSchema, searchIdeas } from './search';
import { findSpontaneous, spontaneousSchema } from './spontaneous';

export const ideasRouter = Router();

/** Lecture seule : rien n'est réservé, enregistré ni ajouté au planning. */
ideasRouter.post('/search', ah(async (req, res) => void res.json(await searchIdeas(uid(req), ideasSchema.parse(req.body)))));
/** « J'ai deux heures » : temps réellement disponible sur place, et ce qui y tient. Lecture seule. */
ideasRouter.post('/spontaneous', ah(async (req, res) => void res.json(await findSpontaneous(uid(req), spontaneousSchema.parse(req.body)))));

ideasRouter.get('/settings', ah(async (req, res) => void res.json((await readNotes(uid(req))).settings)));
ideasRouter.put('/settings', ah(async (req, res) => void res.json(await saveSettings(uid(req), settingsSchema.parse(req.body)))));

ideasRouter.put('/costs', ah(async (req, res) => {
  await setCosts(uid(req), ideaCostsSchema.parse(req.body));
  res.status(204).end();
}));

ideasRouter.get('/dismissed', ah(async (req, res) => void res.json({ items: await dismissedList(uid(req)), reasons: Object.entries(REASONS).map(([id, label]) => ({ id, label })) })));
/** Écarter, ou changer la raison : la même route. */
ideasRouter.put('/dismissed', ah(async (req, res) => {
  await dismiss(uid(req), dismissSchema.parse(req.body));
  res.status(204).end();
}));
ideasRouter.delete('/dismissed/:key', ah(async (req, res) => {
  await restore(uid(req), ideaKey.parse(req.params.key));
  res.status(204).end();
}));
