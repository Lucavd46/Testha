import { Router } from 'express';
import bcrypt from 'bcryptjs';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { ah, HttpError, notFound } from '../../lib/errors';
import { uid, type AuthedRequest } from '../../lib/auth';
import { passwordSchema } from './routes';
import { revokeFamily, revokeOthers } from './sessions';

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
    res.json({ revokedTokens: await revokeOthers(uid(req), current, 'revoked_by_user') });
  }),
);

export const passwordChangeSchema = z.object({ currentPassword: z.string().min(1, 'Mot de passe actuel requis').max(200), newPassword: passwordSchema });

/** Une session ouverte sur un téléphone oublié ne doit pas servir à deviner le mot de passe. */
const passwordLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: 10,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  keyGenerator: (req) => uid(req),
  message: { error: { code: 'rate_limited', message: 'Trop de tentatives, réessayez dans quelques minutes' } },
});

/** Changement de mot de passe : toutes les autres sessions sont révoquées. */
sessionRouter.post(
  '/password',
  passwordLimiter,
  ah(async (req, res) => {
    const { currentPassword, newPassword } = passwordChangeSchema.parse(req.body);
    const user = await prisma.user.findUniqueOrThrow({ where: { id: uid(req) } });
    if (!(await bcrypt.compare(currentPassword, user.passwordHash))) throw new HttpError(403, 'invalid_password', 'Mot de passe actuel incorrect');
    if (currentPassword === newPassword) throw new HttpError(400, 'same_password', 'Choisissez un mot de passe différent de l’actuel');
    const current = (req as AuthedRequest).sessionId!;
    const passwordHash = await bcrypt.hash(newPassword, 12);
    await prisma.$transaction(async (tx) => {
      await tx.user.update({ where: { id: user.id }, data: { passwordHash } });
      await tx.passwordResetCode.deleteMany({ where: { userId: user.id } });
      await revokeOthers(user.id, current, 'password_changed', tx);
    });
    res.status(204).end();
  }),
);
