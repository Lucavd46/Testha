import type { NextFunction, Request, Response } from 'express';
import { ZodError } from 'zod';
import { Prisma } from '@prisma/client';
import { logger } from './logger';

export class HttpError extends Error {
  constructor(public status: number, public code: string, message: string, public details?: Record<string, unknown>) {
    super(message);
  }
}

export const notFound = (what = 'Ressource') => new HttpError(404, 'not_found', `${what} introuvable`);

/** Erreur telle qu'on peut la journaliser : une erreur de la base peut citer les valeurs envoyées, on n'en garde que le nom, le code et la pile. */
export function loggedError(err: unknown) {
  if (!(err instanceof Error)) return { name: typeof err };
  const fromDb = err.name.startsWith('PrismaClient');
  const code = (err as Error & { code?: unknown }).code;
  const frames = (err.stack ?? '').split('\n').filter((l) => /^\s+at /.test(l)).join('\n');
  return { name: err.name, ...(typeof code === 'string' ? { code } : {}), ...(fromDb ? {} : { message: err.message }), stack: frames };
}

export function errorHandler(err: unknown, _req: Request, res: Response, _next: NextFunction) {
  if (err instanceof HttpError) {
    return res.status(err.status).json({ error: { code: err.code, message: err.message, ...(err.details ? { details: err.details } : {}) } });
  }
  if (err instanceof ZodError) {
    return res.status(400).json({
      error: {
        code: 'validation_error',
        message: 'Certaines informations sont invalides',
        fields: err.issues.map((i) => ({ path: i.path.join('.'), message: i.message })),
      },
    });
  }
  if (err instanceof Prisma.PrismaClientKnownRequestError && err.code === 'P2025') {
    return res.status(404).json({ error: { code: 'not_found', message: 'Ressource introuvable' } });
  }
  if (err instanceof SyntaxError && 'body' in (err as object)) {
    return res.status(400).json({ error: { code: 'bad_json', message: 'Corps de requête JSON invalide' } });
  }
  // Demande refusée avant d'atteindre une route (corps trop volumineux, adresse mal formée…) : ce n'est pas une panne.
  const status = err instanceof Error ? (err as Error & { status?: unknown }).status : undefined;
  if (typeof status === 'number' && status >= 400 && status < 500) {
    return status === 413
      ? res.status(413).json({ error: { code: 'too_large', message: 'Contenu trop volumineux' } })
      : res.status(status).json({ error: { code: 'bad_request', message: 'Requête invalide' } });
  }
  logger.error({ err: loggedError(err) }, 'unhandled');
  return res.status(500).json({ error: { code: 'internal', message: 'Une erreur inattendue est survenue' } });
}

/** Enveloppe un handler async pour transmettre les erreurs à Express 4. */
export const ah =
  <T extends (req: Request, res: Response, next: NextFunction) => Promise<unknown>>(fn: T) =>
  (req: Request, res: Response, next: NextFunction) => {
    fn(req, res, next).catch(next);
  };
