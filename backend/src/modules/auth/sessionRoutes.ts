import { Router } from 'express';
import bcrypt from 'bcryptjs';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { ah, HttpError, notFound } from '../../lib/errors';
import { uid, type AuthedRequest } from '../../lib/auth';
import { revokeFamily } from './sessions';

export const sessionRouter = Router();

/** Liste des sessions actives (une par appareil connecté). */
sessionRouter.get(
  '/sessions',
  ah(async (req, res) => {
    const userId = uid(req);
    const current = (req as AuthedRequest).sessionId;
    const rows = await prisma.refreshToken.findMany({
      where: { userId, revokedAt: null, expiresAt: { gt: new Date() } },
      orderBy: { lastUsedAt: 'desc' },
    });
    res.json({
      items: rows.map((r) => ({ id: r.familyId, device: r.deviceLabel ?? 'Appareil inconnu', lastUsedAt: r.lastUsedAt, current: r.familyId === current })),
    });
  }),
);

sessionRouter.delete(
  '/sessions/:id',
  ah(async (req, res) => {
    const familyId = z.string().uuid().parse(req.params.id);
    const owned = await prisma.refreshToken.findFirst({ where: { familyId, userId: uid(req) } });
    if (!owned) throw notFound('Session');
    await revokeFamily(familyId, 'revoked_by_user');
    res.status(204).end();
  }),
);

/** Déconnecte tous les autres appareils. */
sessionRouter.post(
  '/sessions/revoke-others',
  ah(async (req, res) => {
    const current = (req as AuthedRequest).sessionId!;
    const r = await prisma.refreshToken.updateMany({
      where: { userId: uid(req), revokedAt: null, familyId: { not: current } },
      data: { revokedAt: new Date(), revokeReason: 'revoked_by_user' },
    });
    res.json({ revokedTokens: r.count });
  }),
);

const pwd = z
  .string()
  .min(10, 'Au moins 10 caractères')
  .max(200)
  .refine((p) => /[A-Za-z]/.test(p) && /\d/.test(p), 'Au moins une lettre et un chiffre');

/** Changement de mot de passe : toutes les autres sessions sont révoquées. */
sessionRouter.post(
  '/password',
  ah(async (req, res) => {
    const { currentPassword, newPassword } = z.object({ currentPassword: z.string().min(1), newPassword: pwd }).parse(req.body);
    const user = await prisma.user.findUniqueOrThrow({ where: { id: uid(req) } });
    if (!(await bcrypt.compare(currentPassword, user.passwordHash))) throw new HttpError(403, 'invalid_password', 'Mot de passe actuel incorrect');
    const current = (req as AuthedRequest).sessionId!;
    await prisma.$transaction([
      prisma.user.update({ where: { id: user.id }, data: { passwordHash: await bcrypt.hash(newPassword, 12) } }),
      prisma.refreshToken.updateMany({
        where: { userId: user.id, revokedAt: null, familyId: { not: current } },
        data: { revokedAt: new Date(), revokeReason: 'password_changed' },
      }),
    ]);
    res.status(204).end();
  }),
);
