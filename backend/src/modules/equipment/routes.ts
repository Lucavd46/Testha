import { Router } from 'express';
import { z } from 'zod';
import { uid } from '../../lib/auth';
import { ah } from '../../lib/errors';
import { breakdown, breakdownQuery, change, changeSchema, outing, preview, previewQuery, switchSchema, switchTo, view } from './service';

export const equipmentRouter = Router();
equipmentRouter.get('/', ah(async (req, res) => void res.json(await view(uid(req)))));
equipmentRouter.post('/changes', ah(async (req, res) => void res.json(await change(uid(req), changeSchema.parse(req.body)))));
equipmentRouter.get('/preview', ah(async (req, res) => void res.json(await preview(uid(req), previewQuery.parse(req.query).id))));
equipmentRouter.post('/switch', ah(async (req, res) => void res.json(await switchTo(uid(req), switchSchema.parse(req.body)))));
equipmentRouter.get('/outings/:planId', ah(async (req, res) => void res.json(await outing(uid(req), z.string().uuid().parse(req.params.planId)))));
equipmentRouter.get('/breakdown', ah(async (req, res) => void res.json(await breakdown(uid(req), breakdownQuery.parse(req.query).planId))));
