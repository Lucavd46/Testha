import { Prisma } from '@prisma/client';
import { prisma, type Tx } from '../../lib/prisma';
import { randomToken, sha256 } from '../../lib/crypto';
import { HttpError } from '../../lib/errors';
import { signAccessToken } from '../../lib/auth';
import crypto from 'node:crypto';

export const REFRESH_TTL_DAYS = 30;
/**
 * Fenêtre de tolérance : deux requêtes de rafraîchissement simultanées avec le même jeton
 * (ex. deux onglets, réseau instable) ne doivent pas être prises pour un vol de jeton.
 * Le perdant reçoit 409 « refresh_in_progress » et réessaie avec le jeton déjà stocké.
 */
export const RACE_GRACE_MS = 10_000;

export async function createSession(userId: string, deviceLabel?: string, familyId: string = crypto.randomUUID(), tx: Tx = prisma) {
  const refreshToken = randomToken();
  const row = await tx.refreshToken.create({
    data: {
      userId,
      familyId,
      deviceLabel: deviceLabel?.slice(0, 80),
      tokenHash: sha256(refreshToken),
      expiresAt: new Date(Date.now() + REFRESH_TTL_DAYS * 86400_000),
    },
  });
  return { accessToken: signAccessToken(userId, familyId), refreshToken, row };
}

export async function revokeFamily(familyId: string, reason: string, tx: Tx = prisma) {
  await tx.refreshToken.updateMany({ where: { familyId, revokedAt: null }, data: { revokedAt: new Date(), revokeReason: reason } });
  await tx.pushDevice.deleteMany({ where: { sessionId: familyId } });
}

export async function revokeAllForUser(userId: string, reason: string, tx: Tx = prisma) {
  await tx.refreshToken.updateMany({ where: { userId, revokedAt: null }, data: { revokedAt: new Date(), revokeReason: reason } });
  await tx.pushDevice.deleteMany({ where: { userId } });
}

/** Coupe toutes les sessions sauf celle qui fait la demande, notifications push comprises. */
export async function revokeOthers(userId: string, current: string, reason: string, tx: Tx = prisma) {
  const r = await tx.refreshToken.updateMany({ where: { userId, revokedAt: null, familyId: { not: current } }, data: { revokedAt: new Date(), revokeReason: reason } });
  await tx.pushDevice.deleteMany({ where: { userId, sessionId: { not: current } } });
  return r.count;
}

/**
 * Rotation atomique : le jeton n'est consommé que si `revokedAt IS NULL` au moment de l'UPDATE
 * (une seule requête concurrente peut gagner). Le tout dans une transaction sérialisable.
 */
export async function rotate(refreshToken: string) {
  const hash = sha256(refreshToken);
  const result = await prisma.$transaction(
    async (tx) => {
      const stored = await tx.refreshToken.findUnique({ where: { tokenHash: hash } });
      if (!stored || stored.expiresAt < new Date()) return { kind: 'invalid' as const };
      const claimed = await tx.refreshToken.updateMany({
        where: { id: stored.id, revokedAt: null },
        data: { revokedAt: new Date(), revokeReason: 'rotated', lastUsedAt: new Date() },
      });
      if (claimed.count === 0) {
        const fresh = await tx.refreshToken.findUniqueOrThrow({ where: { id: stored.id } });
        const recentRotation = fresh.revokeReason === 'rotated' && fresh.revokedAt && Date.now() - fresh.revokedAt.getTime() < RACE_GRACE_MS;
        if (recentRotation) return { kind: 'race' as const };
        // Réutilisation d'un jeton déjà consommé : vol probable → toute la session est révoquée.
        if (fresh.revokeReason === 'rotated') await revokeFamily(fresh.familyId, 'reuse_detected', tx);
        return { kind: 'invalid' as const };
      }
      const next = await createSession(stored.userId, stored.deviceLabel ?? undefined, stored.familyId, tx);
      await tx.refreshToken.update({ where: { id: stored.id }, data: { replacedById: next.row.id } });
      return { kind: 'ok' as const, accessToken: next.accessToken, refreshToken: next.refreshToken };
    },
    { isolationLevel: Prisma.TransactionIsolationLevel.Serializable },
  ).catch((e: unknown) => {
    // Conflit de sérialisation PostgreSQL = requête concurrente : traité comme une course.
    if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2034') return { kind: 'race' as const };
    throw e;
  });
  if (result.kind === 'race') throw new HttpError(409, 'refresh_in_progress', 'Session en cours de renouvellement, réessayez');
  if (result.kind === 'invalid') throw new HttpError(401, 'invalid_refresh', 'Session expirée, reconnectez-vous');
  return { accessToken: result.accessToken, refreshToken: result.refreshToken };
}

/** Une session est active si au moins un jeton non révoqué et non expiré existe dans sa famille. */
export async function isSessionActive(familyId: string) {
  const n = await prisma.refreshToken.count({ where: { familyId, revokedAt: null, expiresAt: { gt: new Date() } } });
  return n > 0;
}
