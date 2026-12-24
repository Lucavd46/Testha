import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { Prisma } from '@prisma/client';
import { z } from 'zod';
import { prisma, type Tx } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import { encryptText } from '../../lib/crypto';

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
    const link = await tx.togetherConnection.findFirst({ where: { id, ...participant(me.id) }, select: { lowId: true, highId: true } });
    if (!link) throw unavailable();
    const other = link.lowId === me.id ? link.highId : link.lowId;
    // Retirer un contact révoque les invitations et appartenances à ses groupes privés.
    await tx.togetherGroupMember.deleteMany({ where: { OR: [
      { profileId: me.id, group: { ownerId: other } },
      { profileId: other, group: { ownerId: me.id } },
    ] } });
    await tx.togetherConnection.delete({ where: { id } });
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
    await separateBlockedGroups(tx, me.id, other.id);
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

// ── Conversations et sorties entre deux amis ──
// Aucun accès avant acceptation ; toutes les lectures et écritures revérifient
// simultanément l'appartenance, l'acceptation et les blocages.
async function acceptedFriend(tx: Tx, userId: string, connectionId: string) {
  const me = await member(tx, userId);
  const link = await tx.togetherConnection.findFirst({
    where: { id: connectionId, acceptedAt: { not: null }, ...participant(me.id) },
    select: { id: true, lowId: true, highId: true },
  });
  if (!link) throw unavailable();
  const other = await target(tx, userId, link.lowId === me.id ? link.highId : link.lowId);
  return { me, other };
}

export const togetherThreadQuery = z.object({ before: z.string().uuid().optional() });
export const togetherMessageSchema = z.object({
  clientId: z.string().uuid(),
  content: z.string().trim().min(1).max(1000),
}).strict();
export const togetherMessageReportSchema = z.object({
  reason: z.enum(['HARASSMENT', 'SPAM', 'OTHER']),
  shareMessage: z.literal(true, { message: 'Confirmez le partage de ce message avec la modération' }),
}).strict();
export const togetherOutingSchema = z.object({
  clientId: z.string().uuid(),
  title: z.string().trim().min(3).max(80),
  location: z.string().trim().min(2).max(120),
  startAt: z.string().datetime({ offset: true }),
}).strict();
export const togetherOutingDecisionSchema = z.object({ decision: z.enum(['accept', 'decline', 'cancel']) }).strict();

type MessageRow = { id: string; senderId: string; content: string; createdAt: Date };
type OutingRow = { id: string; proposerId: string; title: string; location: string; startAt: Date; status: string; createdAt: Date };
const messageDto = (m: MessageRow, me: string) => ({
  id: m.id, mine: m.senderId === me, content: m.content, createdAt: m.createdAt,
});
const outingDto = (o: OutingRow, me: string) => ({
  id: o.id, mine: o.proposerId === me, title: o.title, location: o.location, startAt: o.startAt,
  status: o.status === 'PENDING' && o.startAt <= new Date() ? 'EXPIRED' : o.status,
  createdAt: o.createdAt,
});
const messageSelect = { id: true, senderId: true, content: true, createdAt: true } as const;
const outingSelect = { id: true, proposerId: true, title: true, location: true, startAt: true, status: true, createdAt: true } as const;
const threadOrder = [{ createdAt: 'desc' as const }, { id: 'desc' as const }];
const historyLimit = () => new HttpError(409, 'together_history_limit', 'Historique de bêta rempli. Supprimez certains contenus ou démarrez une nouvelle relation.');
const duplicateConflict = () => new HttpError(409, 'together_duplicate_conflict', 'Cette demande a déjà été enregistrée avec un contenu différent.');

togetherRouter.get('/connections/:id/thread', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const { before } = togetherThreadQuery.parse(req.query);
  const userId = uid(req);
  const data = await serial(async (tx) => {
    const { me, other } = await acceptedFriend(tx, userId, id);
    if (before && !await tx.togetherMessage.findFirst({ where: { id: before, connectionId: id }, select: { id: true } })) {
      throw notFound('Page de messages');
    }
    const [messages, outings] = await Promise.all([
      tx.togetherMessage.findMany({
        where: { connectionId: id }, orderBy: threadOrder, take: 31,
        ...(before ? { cursor: { id: before }, skip: 1 } : {}), select: messageSelect,
      }),
      tx.togetherOuting.findMany({ where: { connectionId: id }, orderBy: threadOrder, select: outingSelect }),
    ]);
    const page = messages.slice(0, 30);
    return { peer: { id: other.id, alias: other.alias }, messages: page.map(m => messageDto(m, me.id)),
      nextCursor: messages.length > 30 ? page[29].id : null, outings: outings.map(o => outingDto(o, me.id)) };
  });
  res.json(data);
}));

togetherRouter.post('/connections/:id/messages', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const { content, clientId } = togetherMessageSchema.parse(req.body);
  const userId = uid(req);
  const data = await serial(async (tx) => {
    const { me } = await acceptedFriend(tx, userId, id);
    const key = { connectionId: id, senderId: me.id, clientId };
    const previous = await tx.togetherMessage.findUnique({ where: { connectionId_senderId_clientId: key }, select: messageSelect });
    if (previous) {
      if (previous.content !== content) throw duplicateConflict();
      return messageDto(previous, me.id);
    }
    if (await tx.togetherMessage.count({ where: { connectionId: id } }) >= 500) throw historyLimit();
    const row = await tx.togetherMessage.create({ data: { ...key, content }, select: messageSelect });
    return messageDto(row, me.id);
  });
  res.json(data);
}));

togetherRouter.delete('/connections/:id/messages/:messageId', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const messageId = z.string().uuid().parse(req.params.messageId);
  const userId = uid(req);
  await serial(async (tx) => {
    const { me } = await acceptedFriend(tx, userId, id);
    const removed = await tx.togetherMessage.deleteMany({ where: { id: messageId, connectionId: id, senderId: me.id } });
    if (!removed.count) throw notFound('Message');
  });
  res.status(204).end();
}));

togetherRouter.post('/connections/:id/messages/:messageId/report', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const messageId = z.string().uuid().parse(req.params.messageId);
  const { reason } = togetherMessageReportSchema.parse(req.body);
  const userId = uid(req);
  await serial(async (tx) => {
    const { other } = await acceptedFriend(tx, userId, id);
    // Uniquement un message reçu dans la relation courante ; aucun accès libre
    // de la modération aux conversations. L'extrait est chiffré et conservé au signalement.
    const msg = await tx.togetherMessage.findFirst({ where: { id: messageId, connectionId: id, senderId: other.id }, select: { content: true } });
    if (!msg) throw notFound('Message');
    const existing = await tx.togetherReport.findFirst({
      where: { reporterId: userId, reportedId: other.userId, status: 'OPEN' },
      select: { id: true, evidenceEnc: true },
    });
    if (existing?.evidenceEnc) throw new HttpError(409, 'report_already_open', 'Un message a déjà été transmis à la modération pour ce membre.');
    const evidenceEnc = encryptText(msg.content);
    if (existing) await tx.togetherReport.update({ where: { id: existing.id }, data: { reason, evidenceEnc } });
    else await tx.togetherReport.create({ data: { reporterId: userId, reportedId: other.userId, reportedAlias: other.alias, reason, evidenceEnc } });
  });
  res.status(204).end();
}));

togetherRouter.post('/connections/:id/outings', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const body = togetherOutingSchema.parse(req.body);
  const startAt = new Date(body.startAt);
  const userId = uid(req);
  const data = await serial(async (tx) => {
    const { me } = await acceptedFriend(tx, userId, id);
    const key = { connectionId: id, proposerId: me.id, clientId: body.clientId };
    const existing = await tx.togetherOuting.findUnique({ where: { connectionId_proposerId_clientId: key }, select: outingSelect });
    if (existing) {
      if (existing.title !== body.title || existing.location !== body.location || existing.startAt.getTime() !== startAt.getTime()) throw duplicateConflict();
      return outingDto(existing, me.id);
    }
    const now = Date.now();
    if (startAt.getTime() <= now || startAt.getTime() > now + 366 * 86400_000) {
      throw new HttpError(400, 'invalid_outing_date', 'Choisissez une date future dans les douze prochains mois.');
    }
    if (await tx.togetherOuting.count({ where: { connectionId: id } }) >= 100) throw historyLimit();
    const row = await tx.togetherOuting.create({ data: { ...key, title: body.title, location: body.location, startAt }, select: outingSelect });
    return outingDto(row, me.id);
  });
  res.json(data);
}));

togetherRouter.post('/connections/:id/outings/:outingId/decision', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const outingId = z.string().uuid().parse(req.params.outingId);
  const { decision } = togetherOutingDecisionSchema.parse(req.body);
  const userId = uid(req);
  const data = await serial(async (tx) => {
    const { me } = await acceptedFriend(tx, userId, id);
    const row = await tx.togetherOuting.findFirst({ where: { id: outingId, connectionId: id }, select: outingSelect });
    if (!row) throw notFound('Sortie');
    const mine = row.proposerId === me.id;
    const status = decision === 'accept' ? 'ACCEPTED' : decision === 'decline' ? 'DECLINED' : 'CANCELLED';
    if (decision !== 'cancel' && mine) throw new HttpError(403, 'outing_recipient_only', 'Seul le destinataire peut répondre à la proposition.');
    if (row.status === status) return outingDto(row, me.id);
    const allowed = row.startAt > new Date() && (
      decision === 'cancel' ? row.status === 'ACCEPTED' || (mine && row.status === 'PENDING') : row.status === 'PENDING'
    );
    if (!allowed) throw new HttpError(409, 'outing_state', 'Cette proposition ne peut plus être modifiée.');
    const updated = await tx.togetherOuting.update({ where: { id: outingId }, data: { status }, select: outingSelect });
    return outingDto(updated, me.id);
  });
  res.json(data);
}));

togetherRouter.delete('/connections/:id/outings/:outingId', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const outingId = z.string().uuid().parse(req.params.outingId);
  const userId = uid(req);
  await serial(async (tx) => {
    const { me } = await acceptedFriend(tx, userId, id);
    const removed = await tx.togetherOuting.deleteMany({ where: {
      id: outingId, connectionId: id, proposerId: me.id,
      OR: [{ status: { in: ['DECLINED', 'CANCELLED'] } }, { startAt: { lte: new Date() } }],
    } });
    if (!removed.count) throw notFound('Proposition terminée ou annulée');
  });
  res.status(204).end();
}));

// Export des conversations encore accessibles au titulaire. Pas de clientId ni
// d'identifiant de compte, et aucune conversation supprimée ou bloquée.
export async function togetherHistory(userId: string) {
  return serial(async (tx) => {
    const me = await tx.togetherProfile.findUnique({ where: { userId }, select: { id: true } });
    if (!me) return [];
    const excluded = await blockedUsers(tx, userId);
    const links = await tx.togetherConnection.findMany({
      where: { acceptedAt: { not: null }, ...participant(me.id),
        low: { userId: { notIn: excluded } }, high: { userId: { notIn: excluded } } },
      select: { id: true, lowId: true, low: { select: { id: true, alias: true } }, high: { select: { id: true, alias: true } },
        messages: { select: messageSelect, orderBy: threadOrder }, outings: { select: outingSelect, orderBy: threadOrder } },
    });
    return links.map(link => ({
      connectionId: link.id, peer: link.lowId === me.id ? link.high : link.low,
      messages: link.messages.map(m => messageDto(m, me.id)), outings: link.outings.map(o => outingDto(o, me.id)),
    }));
  });
}


// ── Together V3 : groupes privés, invitations et réponses individuelles ──
export const togetherGroupSchema = z.object({
  clientId: z.string().uuid(),
  name: z.string().trim().min(3).max(60),
}).strict();
export const togetherRsvpSchema = z.object({ decision: z.enum(['GOING', 'NOT_GOING', 'CLEAR']) }).strict();
const groupUnavailable = () => notFound('Groupe ou invitation');
const groupLimit = () => new HttpError(409, 'together_group_limit', 'Limite de groupes, membres ou sorties atteinte.');

async function separateBlockedGroups(tx: Tx, blocker: string, blocked: string) {
  const shared = await tx.togetherGroup.findMany({
    where: { AND: [{ members: { some: { profileId: blocker } } }, { members: { some: { profileId: blocked } } }] },
    select: { id: true, ownerId: true, members: { where: { profileId: { in: [blocker, blocked] } }, select: { id: true, profileId: true, joinedAt: true } } },
  });
  for (const g of shared) {
    // Révoquer d'abord une invitation non acceptée. Entre membres actifs, le
    // bloqueur quitte le groupe, sauf s'il en est propriétaire.
    const pending = g.members.find(m => !m.joinedAt && m.profileId !== g.ownerId);
    const remove = pending ?? g.members.find(m => m.profileId === (g.ownerId === blocker ? blocked : blocker));
    if (remove) await tx.togetherGroupMember.delete({ where: { id: remove.id } });
  }
}

async function groupAccess(tx: Tx, userId: string, id: string, active = true) {
  const me = await member(tx, userId);
  const own = await tx.togetherGroupMember.findUnique({
    where: { groupId_profileId: { groupId: id, profileId: me.id } },
    include: { group: { include: {
      owner: { select: { id: true, alias: true } },
      members: { select: { id: true, profileId: true, joinedAt: true, profile: { select: { id: true, alias: true, userId: true } } } },
    } } },
  });
  if (!own || (active && !own.joinedAt)) throw groupUnavailable();
  // Défense en profondeur : même si une ancienne invitation survit, aucun
  // accès partagé après blocage. Aucune information sur le motif du refus.
  const excluded = await blockedUsers(tx, userId);
  if (own.group.members.some(m => (m.joinedAt || own.group.ownerId === me.id) && excluded.includes(m.profile.userId))) throw groupUnavailable();
  return { me, own, group: own.group, isOwner: own.group.ownerId === me.id };
}

type GroupAccess = Awaited<ReturnType<typeof groupAccess>>;
function groupSummary(a: GroupAccess) {
  return { id: a.group.id, name: a.group.name, owner: a.group.owner, isOwner: a.isOwner, state: a.own.joinedAt ? 'ACTIVE' : 'INVITED' };
}

async function groupDetail(tx: Tx, a: GroupAccess) {
  const summary = groupSummary(a);
  // Une invitation ne dévoile ni les participants ni les lieux des sorties.
  if (!a.own.joinedAt) return { ...summary, members: [], outings: [] };
  const members = a.group.members.filter(m => m.joinedAt || a.isOwner).map(m => ({
    id: m.id, profile: { id: m.profile.id, alias: m.profile.alias },
    mine: m.profileId === a.me.id, isOwner: m.profileId === a.group.ownerId, state: m.joinedAt ? 'ACTIVE' : 'INVITED',
  }));
  const rows = await tx.togetherGroupOuting.findMany({
    where: { groupId: a.group.id }, orderBy: [{ startAt: 'asc' }, { id: 'asc' }],
    select: { id: true, title: true, location: true, startAt: true, cancelledAt: true,
      rsvps: { where: { member: { joinedAt: { not: null } } }, select: { memberId: true, decision: true } } },
  });
  const outings = rows.map(o => ({
    id: o.id, title: o.title, location: o.location, startAt: o.startAt,
    status: o.cancelledAt ? 'CANCELLED' : o.startAt <= new Date() ? 'PAST' : 'OPEN',
    myDecision: o.rsvps.find(r => r.memberId === a.own.id)?.decision ?? null,
    going: o.rsvps.filter(r => r.decision === 'GOING').length,
    notGoing: o.rsvps.filter(r => r.decision === 'NOT_GOING').length,
  }));
  return { ...summary, members, outings };
}

async function groupList(tx: Tx, userId: string, includeDetails = false) {
  const me = await tx.togetherProfile.findUnique({ where: { userId }, select: { id: true } });
  if (!me) return [];
  const memberships = await tx.togetherGroupMember.findMany({ where: { profileId: me.id }, orderBy: { createdAt: 'desc' }, select: { groupId: true } });
  const result = [];
  for (const m of memberships) {
    try {
      const a = await groupAccess(tx, userId, m.groupId, false);
      result.push(includeDetails ? await groupDetail(tx, a) : groupSummary(a));
    } catch (e) {
      // Ne pas masquer les véritables erreurs de base de données.
      if (!(e instanceof HttpError) || e.status !== 404) throw e;
    }
  }
  return result;
}

export async function togetherGroupsExport(userId: string) {
  return serial(tx => groupList(tx, userId, true));
}

togetherRouter.get('/groups', ah(async (req, res) => {
  const userId = uid(req);
  res.json(await serial(async tx => {
    await member(tx, userId);
    return { items: await groupList(tx, userId) };
  }));
}));

togetherRouter.post('/groups', ah(async (req, res) => {
  const body = togetherGroupSchema.parse(req.body);
  const data = await serial(async tx => {
    const me = await member(tx, uid(req));
    const key = { ownerId: me.id, clientId: body.clientId };
    const previous = await tx.togetherGroup.findUnique({ where: { ownerId_clientId: key }, select: { id: true, name: true } });
    if (previous) {
      if (previous.name !== body.name) throw duplicateConflict();
      return { id: previous.id };
    }
    if (await tx.togetherGroupMember.count({ where: { profileId: me.id } }) >= 20) throw groupLimit();
    const group = await tx.togetherGroup.create({ data: { ...key, name: body.name }, select: { id: true } });
    await tx.togetherGroupMember.create({ data: { groupId: group.id, profileId: me.id, joinedAt: new Date() } });
    return group;
  });
  res.json(data);
}));

togetherRouter.get('/groups/:id', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  res.json(await serial(async tx => groupDetail(tx, await groupAccess(tx, uid(req), id, false))));
}));

togetherRouter.post('/groups/:id/invitations', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const { profileId } = togetherTargetSchema.parse(req.body);
  await serial(async tx => {
    const a = await groupAccess(tx, uid(req), id);
    if (!a.isOwner) throw groupUnavailable();
    const other = await target(tx, uid(req), profileId);
    const link = await tx.togetherConnection.findUnique({ where: { lowId_highId: pair(a.me.id, other.id) } });
    if (!link?.acceptedAt) throw groupUnavailable();
    const excluded = await blockedUsers(tx, other.userId);
    if (a.group.members.some(m => excluded.includes(m.profile.userId))) throw groupUnavailable();
    if (a.group.members.some(m => m.profileId === profileId)) return;
    if (a.group.members.length >= 20 || await tx.togetherGroupMember.count({ where: { profileId } }) >= 20) throw groupLimit();
    await tx.togetherGroupMember.create({ data: { groupId: id, profileId } });
  });
  res.status(204).end();
}));

togetherRouter.post('/groups/:id/accept', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  await serial(async tx => {
    const a = await groupAccess(tx, uid(req), id, false);
    if (a.own.joinedAt) return;
    const link = await tx.togetherConnection.findUnique({ where: { lowId_highId: pair(a.me.id, a.group.ownerId) } });
    if (!link?.acceptedAt) throw groupUnavailable();
    const excluded = await blockedUsers(tx, uid(req));
    if (a.group.members.some(m => excluded.includes(m.profile.userId))) throw groupUnavailable();
    await tx.togetherGroupMember.update({ where: { id: a.own.id }, data: { joinedAt: new Date() } });
  });
  res.status(204).end();
}));

// Sortie/refus par soi-même, même si une ancienne invitation n'est plus lisible.
togetherRouter.delete('/groups/:id/membership', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  await serial(async tx => {
    const me = await member(tx, uid(req));
    const removed = await tx.togetherGroupMember.deleteMany({ where: { groupId: id, profileId: me.id, group: { ownerId: { not: me.id } } } });
    if (!removed.count) throw groupUnavailable();
  });
  res.status(204).end();
}));

togetherRouter.delete('/groups/:id/members/:memberId', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const memberId = z.string().uuid().parse(req.params.memberId);
  await serial(async tx => {
    const a = await groupAccess(tx, uid(req), id);
    if (!a.isOwner) throw groupUnavailable();
    const removed = await tx.togetherGroupMember.deleteMany({ where: { id: memberId, groupId: id, profileId: { not: a.me.id } } });
    if (!removed.count) throw groupUnavailable();
  });
  res.status(204).end();
}));

togetherRouter.delete('/groups/:id', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  await serial(async tx => {
    const me = await member(tx, uid(req));
    const removed = await tx.togetherGroup.deleteMany({ where: { id, ownerId: me.id } });
    if (!removed.count) throw groupUnavailable();
  });
  res.status(204).end();
}));

togetherRouter.post('/groups/:id/outings', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const body = togetherOutingSchema.parse(req.body);
  const startAt = new Date(body.startAt);
  const data = await serial(async tx => {
    const a = await groupAccess(tx, uid(req), id);
    if (!a.isOwner) throw groupUnavailable();
    const key = { groupId: id, clientId: body.clientId };
    const previous = await tx.togetherGroupOuting.findUnique({ where: { groupId_clientId: key } });
    if (previous) {
      if (previous.title !== body.title || previous.location !== body.location || previous.startAt.getTime() !== startAt.getTime()) throw duplicateConflict();
      return { id: previous.id };
    }
    const now = Date.now();
    if (startAt.getTime() <= now || startAt.getTime() > now + 366 * 86400_000) throw new HttpError(400, 'invalid_outing_date', 'Choisissez une date future dans les douze prochains mois.');
    if (await tx.togetherGroupOuting.count({ where: { groupId: id } }) >= 100) throw groupLimit();
    return tx.togetherGroupOuting.create({ data: { ...key, title: body.title, location: body.location, startAt }, select: { id: true } });
  });
  res.json(data);
}));

togetherRouter.put('/groups/:id/outings/:outingId/rsvp', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const outingId = z.string().uuid().parse(req.params.outingId);
  const { decision } = togetherRsvpSchema.parse(req.body);
  await serial(async tx => {
    const a = await groupAccess(tx, uid(req), id);
    const outing = await tx.togetherGroupOuting.findFirst({ where: { id: outingId, groupId: id } });
    if (!outing) throw groupUnavailable();
    if (outing.cancelledAt || outing.startAt <= new Date()) throw new HttpError(409, 'outing_state', 'Cette sortie ne peut plus être modifiée.');
    const key = { outingId, memberId: a.own.id };
    if (decision === 'CLEAR') await tx.togetherGroupRsvp.deleteMany({ where: key });
    else await tx.togetherGroupRsvp.upsert({ where: { outingId_memberId: key }, create: { ...key, groupId: id, decision }, update: { decision } });
  });
  res.status(204).end();
}));

togetherRouter.post('/groups/:id/outings/:outingId/cancel', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const outingId = z.string().uuid().parse(req.params.outingId);
  await serial(async tx => {
    const a = await groupAccess(tx, uid(req), id);
    if (!a.isOwner) throw groupUnavailable();
    const outing = await tx.togetherGroupOuting.findFirst({ where: { id: outingId, groupId: id } });
    if (!outing) throw groupUnavailable();
    if (outing.cancelledAt) return;
    if (outing.startAt <= new Date()) throw new HttpError(409, 'outing_state', 'Cette sortie est passée.');
    await tx.togetherGroupOuting.update({ where: { id: outingId }, data: { cancelledAt: new Date() } });
  });
  res.status(204).end();
}));

togetherRouter.delete('/groups/:id/outings/:outingId', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const outingId = z.string().uuid().parse(req.params.outingId);
  await serial(async tx => {
    const a = await groupAccess(tx, uid(req), id);
    if (!a.isOwner) throw groupUnavailable();
    const removed = await tx.togetherGroupOuting.deleteMany({ where: { id: outingId, groupId: id,
      OR: [{ cancelledAt: { not: null } }, { startAt: { lte: new Date() } }],
    } });
    if (!removed.count) throw groupUnavailable();
  });
  res.status(204).end();
}));
