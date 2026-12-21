import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { Prisma } from '@prisma/client';
import { z } from 'zod';
import { prisma, type Tx } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';

export const togetherRouter = Router();
// Limite par compte authentifié : jamais par adresse IP partagée dans un foyer.
togetherRouter.use(rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: process.env.NODE_ENV === 'test' ? 1000 : 120,
  keyGenerator: (req) => uid(req),
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  message: { error: { code: 'rate_limited', message: 'Trop de tentatives, réessayez dans quelques minutes' } },
}));
togetherRouter.use((_req, res, next) => { res.set('Cache-Control', 'no-store'); next(); });

export const togetherInterests = ['concerts', 'restaurants', 'cinema', 'culture', 'sport', 'shopping', 'voyage', 'jeux', 'musique'] as const;
export const togetherProfileSchema = z.object({
  alias: z.string().trim().min(3).max(32).regex(/^[\p{L}\p{N} _-]+$/u, 'Utilisez un pseudo sans lien ni e-mail').refine((alias) => /\p{L}/u.test(alias) && (alias.match(/\p{N}/gu)?.length ?? 0) <= 6, 'Ne saisissez pas de numéro de téléphone'),
  interests: z.array(z.enum(togetherInterests)).max(9).default([]),
  discoverable: z.boolean().default(false),
  acceptPublicProfile: z.literal(true, { message: 'Votre accord explicite est requis' }),
}).strict();
export const togetherDiscoverSchema = z.object({
  q: z.string().trim().max(32).optional(),
  interest: z.enum(togetherInterests).optional(),
  offset: z.coerce.number().int().min(0).max(1000).default(0),
});
export const togetherTargetSchema = z.object({ profileId: z.string().uuid() }).strict();
export const togetherReportSchema = togetherTargetSchema.extend({
  reason: z.enum(['HARASSMENT', 'INAPPROPRIATE_ALIAS', 'SPAM', 'OTHER']),
}).strict();

// Seules ces propriétés sont autorisées à sortir de l'API sociale. Aucun lien explicite
// avec User, Profile, Freedom Pass, adresse, besoins, planning ou email.
const publicSelect = { id: true, alias: true, interests: true } as const;
const privateSelect = { ...publicSelect, discoverable: true } as const;

const pair = (a: string, b: string) => a < b ? { lowId: a, highId: b } : { lowId: b, highId: a };
const participant = (id: string) => ({ OR: [{ lowId: id }, { highId: id }] });
const unavailable = () => notFound('Profil ou relation');
const limitError = () => new HttpError(409, 'together_limit', 'Limite de contacts ou demandes atteinte. Retirez des demandes avant de réessayer.');
const blockedWhere = (a: string, b: string) => ({ OR: [
  { blockerId: a, blockedId: b }, { blockerId: b, blockedId: a },
] });

// Tous les changements de relation/blocage utilisent des transactions sérialisables.
// Cela empêche les courses (invitation et blocage simultanés, demandes croisées).
async function serial<T>(work: (tx: Tx) => Promise<T>): Promise<T> {
  for (let attempt = 0; ; attempt++) {
    try {
      return await prisma.$transaction((tx) => work(tx), { isolationLevel: Prisma.TransactionIsolationLevel.Serializable });
    } catch (e) {
      if (!(e instanceof Prisma.PrismaClientKnownRequestError) || !['P2034', 'P2002'].includes(e.code)) throw e;
      if (attempt === 3) throw new HttpError(409, 'together_conflict', 'Une action simultanée a modifié la relation. Actualisez puis réessayez.');
    }
  }
}

async function member(tx: Tx, userId: string) {
  const profile = await tx.togetherProfile.findUnique({ where: { userId }, select: { id: true, userId: true } });
  if (!profile) throw new HttpError(403, 'together_opt_in', 'Créez d’abord votre profil Together');
  return profile;
}

async function target(tx: Tx, userId: string, id: string, allowBlocked = false) {
  const profile = await tx.togetherProfile.findUnique({ where: { id }, select: { id: true, userId: true, alias: true } });
  if (!profile || profile.userId === userId) throw unavailable();
  if (!allowBlocked && await tx.togetherBlock.count({ where: blockedWhere(userId, profile.userId) })) throw unavailable();
  return profile;
}

async function blockedUsers(tx: Tx, userId: string) {
  const rows = await tx.togetherBlock.findMany({
    where: { OR: [{ blockerId: userId }, { blockedId: userId }] },
    select: { blockerId: true, blockedId: true },
  });
  return rows.map((r) => r.blockerId === userId ? r.blockedId : r.blockerId);
}

export async function togetherDashboard(userId: string) {
  return serial(async (tx) => {
    const [me, blocks, excluded] = await Promise.all([
      tx.togetherProfile.findUnique({ where: { userId }, select: privateSelect }),
      tx.togetherBlock.findMany({
        where: { blockerId: userId },
        orderBy: { createdAt: 'desc' },
        select: { id: true, blockedAlias: true },
      }),
      blockedUsers(tx, userId),
    ]);
    const links = me ? await tx.togetherConnection.findMany({
      where: participant(me.id),
      orderBy: { createdAt: 'desc' },
      include: { low: { select: { ...publicSelect, userId: true } }, high: { select: { ...publicSelect, userId: true } } },
    }) : [];
    const connections = links.flatMap((link) => {
      const other = link.lowId === me!.id ? link.high : link.low;
      if (excluded.includes(other.userId)) return [];
      // Sélection explicite : aucune fuite de l'identifiant du compte sous-jacent.
      const { id, alias, interests } = other;
      return [{ id: link.id, state: link.acceptedAt ? 'FRIEND' : link.requestedBy === me!.id ? 'OUTGOING' : 'INCOMING',
        profile: { id, alias, interests } }];
    });
    return { me, connections, blocks: blocks.map((b) => ({ id: b.id, alias: b.blockedAlias })) };
  });
}

togetherRouter.get('/', ah(async (req, res) => res.json(await togetherDashboard(uid(req)))));

togetherRouter.put('/me', ah(async (req, res) => {
  const { alias, interests, discoverable } = togetherProfileSchema.parse(req.body);
  const userId = uid(req);
  const data = { alias, interests: [...new Set(interests)], discoverable };
  const me = await serial((tx) => tx.togetherProfile.upsert({
    where: { userId }, create: { userId, ...data }, update: data, select: privateSelect,
  }));
  res.json(me);
}));

togetherRouter.delete('/me', ah(async (req, res) => {
  await serial((tx) => tx.togetherProfile.deleteMany({ where: { userId: uid(req) } }));
  // Relations en cascade. Les blocages restent actifs si le compte recrée un profil.
  res.status(204).end();
}));

togetherRouter.get('/discover', ah(async (req, res) => {
  const { q, interest, offset } = togetherDiscoverSchema.parse(req.query);
  const userId = uid(req);
  const result = await serial(async (tx) => {
    const me = await member(tx, userId);
    const [excluded, links] = await Promise.all([
      blockedUsers(tx, userId),
      tx.togetherConnection.findMany({ where: participant(me.id), select: { lowId: true, highId: true } }),
    ]);
    const omit = [me.id, ...links.map((c) => c.lowId === me.id ? c.highId : c.lowId)];
    const items = await tx.togetherProfile.findMany({
      where: {
        discoverable: true,
        id: { notIn: omit },
        userId: { notIn: excluded },
        ...(q ? { alias: { contains: q, mode: 'insensitive' as const } } : {}),
        ...(interest ? { interests: { has: interest } } : {}),
      },
      select: publicSelect,
      orderBy: [{ alias: 'asc' }, { id: 'asc' }],
      skip: offset, take: 31,
    });
    return { items: items.slice(0, 30), nextOffset: items.length > 30 && offset + 30 <= 1000 ? offset + 30 : null };
  });
  res.json(result);
}));

togetherRouter.post('/invitations', ah(async (req, res) => {
  const { profileId } = togetherTargetSchema.parse(req.body);
  const userId = uid(req);
  await serial(async (tx) => {
    const me = await member(tx, userId);
    // Le code UUID n'est connu que si le membre le partage ou apparaît dans l'annuaire.
    const other = await target(tx, userId, profileId);
    const key = pair(me.id, other.id);
    const existing = await tx.togetherConnection.findUnique({ where: { lowId_highId: key } });
    if (existing) return; // Demande croisée : jamais d'acceptation implicite.
    const [mine, theirs, pending] = await Promise.all([
      tx.togetherConnection.count({ where: participant(me.id) }),
      tx.togetherConnection.count({ where: participant(other.id) }),
      tx.togetherConnection.count({ where: { requestedBy: me.id, acceptedAt: null } }),
    ]);
    if (mine >= 200 || theirs >= 200 || pending >= 25) throw limitError();
    await tx.togetherConnection.create({ data: { ...key, requestedBy: me.id } });
  });
  res.status(204).end();
}));

togetherRouter.post('/connections/:id/accept', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const userId = uid(req);
  await serial(async (tx) => {
    const me = await member(tx, userId);
    const link = await tx.togetherConnection.findFirst({
      where: { id, ...participant(me.id) },
      select: { lowId: true, highId: true, requestedBy: true, acceptedAt: true },
    });
    if (!link || link.requestedBy === me.id) throw unavailable();
    const other = link.lowId === me.id ? link.highId : link.lowId;
    await target(tx, userId, other);
    if (!link.acceptedAt) await tx.togetherConnection.update({ where: { id }, data: { acceptedAt: new Date() } });
  });
  res.status(204).end();
}));

togetherRouter.delete('/connections/:id', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const userId = uid(req);
  await serial(async (tx) => {
    const me = await member(tx, userId);
    const result = await tx.togetherConnection.deleteMany({ where: { id, ...participant(me.id) } });
    if (!result.count) throw unavailable();
  });
  res.status(204).end();
}));

togetherRouter.put('/blocks', ah(async (req, res) => {
  const { profileId } = togetherTargetSchema.parse(req.body);
  const userId = uid(req);
  await serial(async (tx) => {
    const me = await member(tx, userId);
    const other = await target(tx, userId, profileId, true);
    await tx.togetherBlock.upsert({
      where: { blockerId_blockedId: { blockerId: userId, blockedId: other.userId } },
      create: { blockerId: userId, blockedId: other.userId, blockedAlias: other.alias }, update: {},
    });
    await tx.togetherConnection.deleteMany({ where: pair(me.id, other.id) });
  });
  res.status(204).end();
}));

togetherRouter.delete('/blocks/:id', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const result = await prisma.togetherBlock.deleteMany({ where: { id, blockerId: uid(req) } });
  if (!result.count) throw unavailable();
  res.status(204).end();
}));

togetherRouter.post('/reports', ah(async (req, res) => {
  const { profileId, reason } = togetherReportSchema.parse(req.body);
  const userId = uid(req);
  await serial(async (tx) => {
    await member(tx, userId);
    const other = await target(tx, userId, profileId, true);
    const open = await tx.togetherReport.findFirst({ where: { reporterId: userId, reportedId: other.userId, status: 'OPEN' }, select: { id: true } });
    if (!open) await tx.togetherReport.create({ data: {
      reporterId: userId, reportedId: other.userId, reportedAlias: other.alias, reason,
    } });
  });
  res.status(204).end();
}));
