import { Router } from 'express';
import bcrypt from 'bcryptjs';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { ah, HttpError } from '../../lib/errors';
import { timingSafeEqual } from 'node:crypto';
import { sha256 } from '../../lib/crypto';
import { config } from '../../config';
import { createSession, revokeFamily, rotate } from './sessions';

export const authRouter = Router();

const limiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: process.env.NODE_ENV === 'test' ? 1000 : 30,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  skip: (req) => req.method === 'GET',
  message: { error: { code: 'rate_limited', message: 'Trop de tentatives, réessayez dans quelques minutes' } },
});
authRouter.use(limiter);

const deviceLabel = (ua?: string) => (ua ? ua.split(/[()]/)[1]?.split(';')[0]?.trim() || ua.slice(0, 40) : undefined);
const issueTokens = async (userId: string, ua?: string) => {
  const { accessToken, refreshToken } = await createSession(userId, deviceLabel(ua));
  return { accessToken, refreshToken };
};

const publicUser = (u: { id: string; email: string; displayName: string }) => ({
  id: u.id,
  email: u.email,
  displayName: u.displayName,
});

export const registerSchema = z.object({
  email: z.string().trim().toLowerCase().email('Adresse e-mail invalide'),
  password: z
    .string()
    .min(10, 'Au moins 10 caractères')
    .max(200)
    .refine((p) => /[A-Za-z]/.test(p) && /\d/.test(p), 'Au moins une lettre et un chiffre'),
  displayName: z.string().trim().min(1).max(60),
  acceptPrivacy: z.literal(true, { message: 'Acceptation de la politique de confidentialité requise' }),
  inviteCode: z.string().trim().max(200).optional(),
});

/** Comparaison en temps constant (empreintes de même longueur). */
const sameSecret = (a: string, b: string) => timingSafeEqual(Buffer.from(sha256(a), 'hex'), Buffer.from(sha256(b), 'hex'));

/** Réglages publics utiles à l'écran d'inscription (aucun secret). */
authRouter.get('/config', (_req, res) => {
  res.json({ inviteRequired: Boolean(config.BETA_INVITE_CODE) });
});

authRouter.post(
  '/register',
  ah(async (req, res) => {
    const body = registerSchema.parse(req.body);
    if (config.BETA_INVITE_CODE) {
      if (!body.inviteCode) throw new HttpError(403, 'invite_required', 'Un code d’invitation est nécessaire pendant la bêta privée');
      if (!sameSecret(body.inviteCode, config.BETA_INVITE_CODE)) throw new HttpError(403, 'invite_invalid', 'Code d’invitation incorrect');
    }
    const taken = () => new HttpError(409, 'email_taken', 'Un compte existe déjà avec cette adresse');
    if (await prisma.user.findUnique({ where: { email: body.email } })) throw taken();
    const user = await prisma.user.create({
      data: {
        email: body.email,
        passwordHash: await bcrypt.hash(body.password, 12),
        displayName: body.displayName,
        privacyAcceptedAt: new Date(),
        profile: { create: {} },
      },
    }).catch((e: unknown) => {
      // Deux envois simultanés (double appui) : le second reçoit la même réponse qu'une adresse déjà prise.
      throw e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002' ? taken() : e;
    });
    res.status(201).json({ user: publicUser(user), ...(await issueTokens(user.id, req.headers['user-agent'])) });
  }),
);

export const loginSchema = z.object({ email: z.string().trim().toLowerCase().email(), password: z.string().min(1) });

// Hash factice pour un temps de réponse constant quand l'e-mail est inconnu.
const DUMMY_HASH = bcrypt.hashSync('dummy-password-unlimited', 12);

authRouter.post(
  '/login',
  ah(async (req, res) => {
    const body = loginSchema.parse(req.body);
    const user = await prisma.user.findUnique({ where: { email: body.email } });
    const ok = await bcrypt.compare(body.password, user?.passwordHash ?? DUMMY_HASH);
    if (!user || !ok) throw new HttpError(401, 'invalid_credentials', 'E-mail ou mot de passe incorrect');
    res.json({ user: publicUser(user), ...(await issueTokens(user.id, req.headers['user-agent'])) });
  }),
);

export const refreshSchema = z.object({ refreshToken: z.string().min(20) });

authRouter.post(
  '/refresh',
  ah(async (req, res) => {
    const { refreshToken } = refreshSchema.parse(req.body);
    res.json(await rotate(refreshToken));
  }),
);

/** Déconnexion : révoque toute la session (famille de jetons), pas seulement le jeton présenté. */
authRouter.post(
  '/logout',
  ah(async (req, res) => {
    const { refreshToken } = refreshSchema.parse(req.body);
    const stored = await prisma.refreshToken.findUnique({ where: { tokenHash: sha256(refreshToken) } });
    if (stored) await revokeFamily(stored.familyId, 'logout');
    res.status(204).end();
  }),
);
