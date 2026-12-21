import type { NextFunction, Request, Response } from 'express';
import jwt from 'jsonwebtoken';
import { config } from '../config';
import { HttpError } from './errors';
import { prisma } from './prisma';

export interface AuthedRequest extends Request {
  userId?: string;
  sessionId?: string;
}

/** Jeton d'accès court (15 min) lié à une session (sid) : révoquer la session le rend inutilisable immédiatement. */
export function signAccessToken(userId: string, sessionId: string) {
  return jwt.sign({ sub: userId, sid: sessionId }, config.JWT_ACCESS_SECRET, { expiresIn: '15m', algorithm: 'HS256' });
}

export function requireAuth(req: AuthedRequest, _res: Response, next: NextFunction) {
  const header = req.headers.authorization;
  if (!header?.startsWith('Bearer ')) return next(new HttpError(401, 'unauthenticated', 'Connexion requise'));
  let payload: jwt.JwtPayload;
  try {
    payload = jwt.verify(header.slice(7), config.JWT_ACCESS_SECRET, { algorithms: ['HS256'] }) as jwt.JwtPayload;
    if (!payload.sub || !payload.sid) throw new Error('claims');
  } catch {
    return next(new HttpError(401, 'invalid_token', 'Session expirée, reconnectez-vous'));
  }
  prisma.refreshToken
    .count({ where: { familyId: payload.sid as string, userId: payload.sub, revokedAt: null, expiresAt: { gt: new Date() } } })
    .then((n) => {
      if (n === 0) return next(new HttpError(401, 'session_revoked', 'Session terminée, reconnectez-vous'));
      req.userId = payload.sub;
      req.sessionId = payload.sid as string;
      next();
    })
    .catch(next);
}

export const uid = (req: Request) => {
  const id = (req as AuthedRequest).userId;
  if (!id) throw new HttpError(401, 'unauthenticated', 'Connexion requise');
  return id;
};
