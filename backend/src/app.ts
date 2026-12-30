import { catalogue } from './lib/catalogue';
import express from 'express';
import helmet from 'helmet';
import cors from 'cors';
import pinoHttp from 'pino-http';
import { config } from './config';
import { loggedUrl, logger } from './lib/logger';
import { errorHandler } from './lib/errors';
import { gzipJson } from './lib/gzip';
import { requireAuth } from './lib/auth';
import { prisma } from './lib/prisma';
import { authRouter } from './modules/auth/routes';
import { profileRouter } from './modules/profile/routes';
import { placesRouter } from './modules/places/routes';
import { favoritesRouter } from './modules/favorites/routes';
import { calendarRouter } from './modules/calendar/routes';
import { plannerRouter } from './modules/planner/routes';
import { outingRouter } from './modules/outing/routes';
import { planEditRouter } from './modules/planner/edit/routes';
import { ideasRouter } from './modules/ideas/routes';
import { outingReviewsRouter } from './modules/outing/reviews';
import { outingTemplatesRouter } from './modules/outing/templates';
import { assistantRouter } from './modules/assistant/routes';
import { homeRouter } from './modules/home/routes';
import { sessionRouter } from './modules/auth/sessionRoutes';
import { moderationRouter } from './modules/moderation/routes';
import { moveRouter } from './modules/move/routes';
import { eventsRouter } from './modules/events/routes';
import { openApiSpec } from './openapi';
import { helpNeedsRouter } from './modules/help/routes';
import { lodgingsRouter } from './modules/lodgings/routes';
import { accessesRouter } from './modules/accesses/routes';
import { phrasesRouter } from './modules/phrases/routes';
import { homesRouter } from './modules/homes/routes';
import { equipmentRouter } from './modules/equipment/routes';
import { requestsRouter } from './modules/requests/routes';
import { tripsRouter } from './modules/trips/routes';
import { lifeRouter } from './modules/life/routes';
import { passRouter } from './modules/pass/routes';
import { togetherRouter } from './modules/together/routes';
import { adminRouter } from './modules/admin/routes';
import { piecesRouter } from './modules/admin/pieces';
import { pushRouter } from './modules/push/routes';
import { betaRouter } from './modules/beta/routes';
import { copilotRouter } from './modules/copilot/routes';
import { publicApiRouter, publicPagesRouter } from './modules/share/public';

export function createApp() {
  const app = express();
  app.disable('x-powered-by');
  app.set('trust proxy', 1);
  app.use(helmet());
  app.use(cors({ exposedHeaders: ['X-Seuil-Catalogue', 'X-Seuil-Evidence'], origin: config.CORS_ORIGINS === '*' ? true : config.CORS_ORIGINS.split(',') }));
  // Réponses privées, y compris les refus et les sessions expirées.
  app.use((req, res, next) => {
    if (req.headers.authorization || req.headers.cookie ||
        /^\/api\/v1\/auth(?:\/|$)/i.test(req.path)) {
      res.set('Cache-Control', 'private, no-store');
      res.vary('Authorization');
      res.vary('Cookie');
    }
    next();
  });
  app.use(gzipJson);
  // Un calendrier importé (500 000 caractères acceptés par la route) dépasse la limite des autres requêtes.
  app.use('/api/v1/life/import/ics', express.json({ limit: '2mb' }));
  // Un billet de 2 Mo devient 2,7 Mo en base64 ; seulement pour cette route.
  app.use(/^\/api\/v1\/trips\/[^/]+\/documents$/, express.json({ limit: '3mb' }));
  app.use(express.json({ limit: '100kb' }));
  app.use(
    pinoHttp({
      logger,
      // Ni corps de requête, ni paramètres de recherche, ni jeton de partage dans les journaux.
      serializers: { req: (req) => ({ method: req.method, url: loggedUrl(req.url) }), res: (res) => ({ statusCode: res.statusCode }) },
    }),
  );

  app.get('/health', async (_req, res) => {
    try {
      await prisma.$queryRaw`SELECT 1`;
      res.json({ status: 'ok', db: 'ok' });
    } catch {
      res.status(503).json({ status: 'degraded', db: 'unreachable' });
    }
  });

  // Pages publiques des partages (Freedom Pass, planning) : sans connexion, jeton révocable.
  app.use(publicPagesRouter);

  const api = express.Router();
  api.use(catalogue);
  api.get('/openapi.json', (_req, res) => res.json(openApiSpec()));
  api.use('/auth', authRouter);
  api.use('/public', publicApiRouter);
  api.use(requireAuth);
  api.use('/me', sessionRouter);
  api.use('/me', pushRouter);
  api.use('/me', profileRouter);
  api.use('/home', homeRouter);
  api.use('/places', placesRouter);
  api.use('/favorites', favoritesRouter);
  api.use('/calendar', calendarRouter);
  api.use('/planner', plannerRouter);
  api.use('/planner', planEditRouter);
  api.use('/outing-sessions', outingRouter);
  api.use('/outing-reviews', outingReviewsRouter);
  api.use('/outing-templates', outingTemplatesRouter);
  api.use('/ideas', ideasRouter);
  api.use('/assistant', assistantRouter);
  api.use('/move', moveRouter);
  api.use('/events', eventsRouter);
  api.use('/moderation', moderationRouter);
  api.use('/trips', tripsRouter);
  api.use('/lodgings', lodgingsRouter);
  api.use('/requests', requestsRouter);
  api.use('/accesses', accessesRouter);
  api.use('/equipment', equipmentRouter);
  api.use('/homes', homesRouter);
  api.use('/phrases', phrasesRouter);
  api.use('/life/help', helpNeedsRouter);
  api.use('/life', lifeRouter);
  api.use('/pass', passRouter);
  api.use('/together', togetherRouter);
  api.use('/admin', adminRouter);
  // Après adminRouter, qui exige l'accord pour tout enregistrement.
  api.use('/admin', piecesRouter);
  api.use('/copilot', copilotRouter);
  api.use('/beta', betaRouter);
  app.use('/api/v1', api);

  app.use((_req, res) => res.status(404).json({ error: { code: 'not_found', message: 'Route inconnue' } }));
  app.use(errorHandler);
  return app;
}
