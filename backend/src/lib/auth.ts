import type { NextFunction, Request, Response } from 'express';
import jwt from 'jsonwebtoken';
import { config } from '../config';
import { HttpError } from './errors';

export interface AuthedRequest extends Request {
  userId?: string;
}

export function signAccessToken(userId: string) {
  return jwt.sign({ sub: userId }, config.JWT_ACCESS_SECRET, { expiresIn: '15m', algorithm: 'HS256' });
}

export function requireAuth(req: AuthedRequest, _res: Response, next: NextFunction) {
  const header = req.headers.authorization;
  if (!header?.startsWith('Bearer ')) return next(new HttpError(401, 'unauthenticated', 'Connexion requise'));
  try {
    const payload = jwt.verify(header.slice(7), config.JWT_ACCESS_SECRET, { algorithms: ['HS256'] }) as jwt.JwtPayload;
    if (!payload.sub) throw new Error('no sub');
    req.userId = payload.sub;
    next();
  } catch {
    next(new HttpError(401, 'invalid_token', 'Session expirée, reconnectez-vous'));
  }
}

export const uid = (req: Request) => {
  const id = (req as AuthedRequest).userId;
  if (!id) throw new HttpError(401, 'unauthenticated', 'Connexion requise');
  return id;
};
