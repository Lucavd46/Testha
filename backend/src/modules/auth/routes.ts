import { Router } from 'express';
import bcrypt from 'bcryptjs';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { ah, HttpError } from '../../lib/errors';
import { signAccessToken } from '../../lib/auth';
import { randomToken, sha256 } from '../../lib/crypto';

export const authRouter = Router();

const limiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: process.env.NODE_ENV === 'test' ? 1000 : 30,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  message: { error: { code: 'rate_limited', message: 'Trop de tentatives, réessayez dans quelques minutes' } },
});
authRouter.use(limiter);

const REFRESH_TTL_DAYS = 30;

async function issueTokens(userId: string) {
  const refreshToken = randomToken();
  await prisma.refreshToken.create({
    data: {
      userId,
      tokenHash: sha256(refreshToken),
      expiresAt: new Date(Date.now() + REFRESH_TTL_DAYS * 86400_000),
    },
  });
  return { accessToken: signAccessToken(userId), refreshToken };
}

const publicUser = (u: { id: string; email: string; displayName: string }) => ({
  id: u.id,
  email: u.email,
  displayName: u.displayName,
});

const registerSchema = z.object({
  email: z.string().trim().toLowerCase().email('Adresse e-mail invalide'),
  password: z
    .string()
    .min(10, 'Au moins 10 caractères')
    .max(200)
    .refine((p) => /[A-Za-z]/.test(p) && /\d/.test(p), 'Au moins une lettre et un chiffre'),
  displayName: z.string().trim().min(1).max(60),
  acceptPrivacy: z.literal(true, { message: 'Acceptation de la politique de confidentialité requise' }),
});

authRouter.post(
  '/register',
  ah(async (req, res) => {
    const body = registerSchema.parse(req.body);
    const exists = await prisma.user.findUnique({ where: { email: body.email } });
    if (exists) throw new HttpError(409, 'email_taken', 'Un compte existe déjà avec cette adresse');
    const user = await prisma.user.create({
      data: {
        email: body.email,
        passwordHash: await bcrypt.hash(body.password, 12),
        displayName: body.displayName,
        privacyAcceptedAt: new Date(),
        profile: { create: {} },
      },
    });
    res.status(201).json({ user: publicUser(user), ...(await issueTokens(user.id)) });
  }),
);

const loginSchema = z.object({ email: z.string().trim().toLowerCase().email(), password: z.string().min(1) });

// Hash factice pour un temps de réponse constant quand l'e-mail est inconnu.
const DUMMY_HASH = bcrypt.hashSync('dummy-password-unlimited', 12);

authRouter.post(
  '/login',
  ah(async (req, res) => {
    const body = loginSchema.parse(req.body);
    const user = await prisma.user.findUnique({ where: { email: body.email } });
    const ok = await bcrypt.compare(body.password, user?.passwordHash ?? DUMMY_HASH);
    if (!user || !ok) throw new HttpError(401, 'invalid_credentials', 'E-mail ou mot de passe incorrect');
    res.json({ user: publicUser(user), ...(await issueTokens(user.id)) });
  }),
);

const refreshSchema = z.object({ refreshToken: z.string().min(20) });

authRouter.post(
  '/refresh',
  ah(async (req, res) => {
    const { refreshToken } = refreshSchema.parse(req.body);
    const stored = await prisma.refreshToken.findUnique({ where: { tokenHash: sha256(refreshToken) } });
    if (!stored || stored.expiresAt < new Date()) {
      throw new HttpError(401, 'invalid_refresh', 'Session expirée, reconnectez-vous');
    }
    if (stored.revokedAt) {
      // Réutilisation d'un jeton déjà tourné : on révoque toutes les sessions par précaution.
      await prisma.refreshToken.updateMany({ where: { userId: stored.userId, revokedAt: null }, data: { revokedAt: new Date() } });
      throw new HttpError(401, 'invalid_refresh', 'Session expirée, reconnectez-vous');
    }
    await prisma.refreshToken.update({ where: { id: stored.id }, data: { revokedAt: new Date() } });
    res.json(await issueTokens(stored.userId));
  }),
);

authRouter.post(
  '/logout',
  ah(async (req, res) => {
    const { refreshToken } = refreshSchema.parse(req.body);
    await prisma.refreshToken.updateMany({
      where: { tokenHash: sha256(refreshToken), revokedAt: null },
      data: { revokedAt: new Date() },
    });
    res.status(204).end();
  }),
);
