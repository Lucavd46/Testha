import { Router, type Request } from 'express';
import { z } from 'zod';
import { ah } from '../../../lib/errors';
import { uid } from '../../../lib/auth';
import { addStep, applyEdit, discardEdit, dropMessage, editActionsSchema, editApplySchema, editRevisionSchema, editSchema, publicView, readEdit, rebaseEdit, setActions, undoStep, type EditAnswer } from './service';

export const planEditRouter = Router();
const planId = (req: Request) => z.string().uuid().parse(req.params.id);
const out = (a: EditAnswer) => ({ ...a, edit: a.edit && publicView(a.edit) });

/** Modification en préparation : retrouvée après une interruption, sur ce compte seulement. */
planEditRouter.get('/plans/:id/edit', ah(async (req, res) => { res.json(out(await readEdit(uid(req), planId(req)))); }));
planEditRouter.post('/plans/:id/edit', ah(async (req, res) => {
  const b = editSchema.parse(req.body);
  res.json(out(await addStep(uid(req), planId(req), b.ops, b.revision)));
}));
planEditRouter.post('/plans/:id/edit/actions', ah(async (req, res) => { res.json(out(await setActions(uid(req), planId(req), editActionsSchema.parse(req.body)))); }));
planEditRouter.delete('/plans/:id/edit/message', ah(async (req, res) => { await dropMessage(uid(req), planId(req)); res.status(204).end(); }));
planEditRouter.post('/plans/:id/edit/undo', ah(async (req, res) => { res.json(out(await undoStep(uid(req), planId(req), editRevisionSchema.parse(req.body).revision))); }));
planEditRouter.post('/plans/:id/edit/rebase', ah(async (req, res) => { res.json(out(await rebaseEdit(uid(req), planId(req)))); }));
planEditRouter.post('/plans/:id/edit/apply', ah(async (req, res) => { res.json(await applyEdit(uid(req), planId(req), editApplySchema.parse(req.body))); }));
planEditRouter.delete('/plans/:id/edit', ah(async (req, res) => { await discardEdit(uid(req), planId(req)); res.status(204).end(); }));
