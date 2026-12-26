import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { uid } from '../../lib/auth';
import { ah } from '../../lib/errors';
import { requireModerator } from '../moderation/routes';
import { deleteFeedback, FEEDBACK_PER_DAY, feedbackSchema, feedbackStatusSchema, inbox, inboxQuery, myFeedback, sendFeedback, setFeedbackStatus } from './service';

/** Vague 8 : retours de bêta (bug, idée, obstacle d'accessibilité). */
export const betaRouter = Router();
betaRouter.use((_req, res, next) => { res.set('Cache-Control', 'no-store'); next(); });

const limiter = rateLimit({
  windowMs: 24 * 3600_000,
  limit: FEEDBACK_PER_DAY,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  keyGenerator: (req) => uid(req),
  // Un envoi refusé (texte trop court, par exemple) ne compte pas.
  skipFailedRequests: true,
  message: { error: { code: 'rate_limited', message: `Vous avez déjà envoyé ${FEEDBACK_PER_DAY} retours aujourd’hui. Merci ! Réessayez demain.` } },
});

const idOf = (v: unknown) => z.string().uuid().parse(v);

betaRouter.get('/feedback', ah(async (req, res) => { res.json({ items: await myFeedback(uid(req)) }); }));
betaRouter.post('/feedback', limiter, ah(async (req, res) => { res.status(201).json(await sendFeedback(uid(req), feedbackSchema.parse(req.body))); }));
betaRouter.delete('/feedback/:id', ah(async (req, res) => {
  await deleteFeedback(uid(req), idOf(req.params.id));
  res.status(204).end();
}));

betaRouter.get('/inbox', requireModerator, ah(async (req, res) => { res.json(await inbox(inboxQuery.parse(req.query).status)); }));
betaRouter.patch('/inbox/:id', requireModerator, ah(async (req, res) => {
  res.json(await setFeedbackStatus(idOf(req.params.id), feedbackStatusSchema.parse(req.body).status));
}));
