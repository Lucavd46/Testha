import { Router } from 'express';
import bcrypt from 'bcryptjs';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { ah, HttpError } from '../../lib/errors';
import { sha256 } from '../../lib/crypto';
import { config } from '../../config';
import { createSession, revokeFamily, rotate } from './sessions';
import { checkInvite, consumeInvite, inviteRequired } from './invites';
import { AGE_DECLARATION_VERSION, PRIVACY_VERSION, privacyText } from './privacyText';
import { resetPassword } from './reset';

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

export const passwordSchema = z
  .string()
  .min(10, 'Au moins 10 caractères')
  .max(200)
  .refine((p) => /[A-Za-z]/.test(p) && /\d/.test(p), 'Au moins une lettre et un chiffre');

export const registerSchema = z.object({
  email: z.string().trim().toLowerCase().email('Adresse e-mail invalide'),
  password: passwordSchema,
  displayName: z.string().trim().min(1).max(60),
  acceptPrivacy: z.literal(true, { message: 'Merci de lire l’information « Vos données » avant de continuer' }),
  /** Version du texte affiché ; absente, c'est la version en cours (GET /auth/privacy) qui est enregistrée. */
  privacyVersion: z.string().max(40).optional(),
  /** Âge minimal que la personne déclare avoir : celui de GET /auth/config (minAge). Jamais une date de naissance. */
  confirmMinAge: z.number({ message: 'Déclaration d’âge requise' }).int(),
  inviteCode: z.string().trim().max(200).optional(),
});

/** Réglages publics utiles à l'écran d'inscription (aucun secret). */
authRouter.get('/config', (_req, res) => {
  res.json({ inviteRequired: inviteRequired(), minAge: config.BETA_MIN_AGE });
});

/** Information « Vos données » : lisible avant toute inscription, et depuis Profil. */
authRouter.get('/privacy', (_req, res) => {
  res.json(privacyText());
});

authRouter.post(
  '/register',
  ah(async (req, res) => {
    const body = registerSchema.parse(req.body);
    await checkInvite(body.inviteCode);
    if (body.confirmMinAge !== config.BETA_MIN_AGE) {
      throw new HttpError(403, 'min_age_required', `Il faut avoir au moins ${config.BETA_MIN_AGE} ans pour créer un compte, et le déclarer.`);
    }
    if (body.privacyVersion && body.privacyVersion !== PRIVACY_VERSION) {
      throw new HttpError(409, 'privacy_changed', 'Le texte « Vos données » a changé : relisez-le avant de continuer.');
    }
    const taken = () => new HttpError(409, 'email_taken', 'Un compte existe déjà avec cette adresse');
    if (await prisma.user.findUnique({ where: { email: body.email } })) throw taken();
    const passwordHash = await bcrypt.hash(body.password, 12);
    const now = new Date();
    // Invitation et compte dans la même transaction : un échec de l'un annule l'autre.
    const user = await prisma.$transaction(async (tx) => {
      await consumeInvite(tx, body.inviteCode);
      return tx.user.create({
        data: {
          email: body.email,
          passwordHash,
          displayName: body.displayName,
          privacyAcceptedAt: now,
          privacyVersion: PRIVACY_VERSION,
          ageVersion: AGE_DECLARATION_VERSION,
          ageDeclaredAt: now,
          ageThreshold: config.BETA_MIN_AGE,
          profile: { create: {} },
          consentRecords: { create: { type: 'PRIVACY', version: PRIVACY_VERSION, granted: true, createdAt: now } },
        },
      });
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

export const resetSchema = z.object({
  email: z.string().trim().toLowerCase().email('Adresse e-mail invalide'),
  code: z.string().trim().min(1, 'Code requis').max(100),
  newPassword: passwordSchema,
});

/** En plus de la limite par adresse réseau : dix demandes par compte visé et par quart d'heure, que ce compte existe ou non. */
const resetLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: 10,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  keyGenerator: (req) => sha256(String((req.body as { email?: unknown } | undefined)?.email ?? '').trim().toLowerCase()),
  message: { error: { code: 'rate_limited', message: 'Trop de tentatives, réessayez dans quelques minutes' } },
});

/** Mot de passe oublié : code à usage unique remis par l'équipe. Toutes les sessions sont coupées. */
authRouter.post(
  '/password-reset',
  resetLimiter,
  ah(async (req, res) => {
    const { email, code, newPassword } = resetSchema.parse(req.body);
    await resetPassword(email, code, newPassword);
    res.status(204).end();
  }),
);
