// Interrupteur de lancement : les fonctions sociales n'ouvrent que si elles sont activées et, en production,
// si au moins deux personnes assurent la modération (sinon aucun réexamen ne serait indépendant).
import type { NextFunction, Request, Response } from 'express';
import { config } from '../../config';
import { HttpError } from '../../lib/errors';
import { prisma } from '../../lib/prisma';

export const MIN_MODERATORS = 2;
/** Modifiable par les tests seulement ; en service, tout vient de la configuration. */
export const launch = { enabled: config.TOGETHER_ENABLED, needsTeam: config.NODE_ENV === 'production' };

export const launchState = (team: number) => ({
  enabled: launch.enabled, needsTeam: launch.needsTeam, open: launch.enabled && (!launch.needsTeam || team >= MIN_MODERATORS),
});
/** Relu à chaque demande : retirer un rôle ou l'interrupteur ferme aussitôt. */
export async function togetherOpen() {
  if (!launch.enabled) return false;
  return !launch.needsTeam || launchState(await prisma.user.count({ where: { role: 'MODERATOR' } })).open;
}

const uuid = '[0-9a-fA-F-]{36}';
const re = (s: string) => new RegExp(`^${s}/?$`);
/** Hors service : comprendre, se protéger, contester et tout effacer restent possibles. */
const CLOSED: [string, RegExp][] = [
  ['GET', re('')], ['GET', re('/rules')], ['GET', re('/sanctions')], ['GET', re('/reports')],
  ['POST', re(`/sanctions/${uuid}/(acknowledge|appeal)`)], ['PUT', re('/blocks')], ['POST', re('/reports')], ['DELETE', re('/.+')],
];
export async function launchGuard(req: Request, _res: Response, next: NextFunction) {
  try {
    const path = req.path === '/' ? '' : req.path;
    if (CLOSED.some(([m, r]) => m === req.method && r.test(path)) || await togetherOpen()) return next();
    throw new HttpError(403, 'together_closed', 'Together n’est pas encore ouvert. Le reste d’UNLIMITED fonctionne normalement.');
  } catch (e) {
    next(e);
  }
}
