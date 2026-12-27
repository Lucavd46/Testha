import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { Prisma } from '@prisma/client';
import { prisma, type Tx } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import {
  acceptedFriend, blockedUsers, duplicateConflict, groupAccess, groupAccesses, groupLimit, groupUnavailable, groupWrite, historyLimit, inConversation, later, limitError, member,
  messageDto, messageReportSchema, messageSchema, messageSelect, pair, participant, publicSelect, readSchema, reportWithEvidence, roleOf, serial, snapshot,
  target, threadOrder, threadQuery, unavailable, unreadByConnection, unreadByGroup, type GroupAccess,
} from './core';
import { insightsRouter } from './insights';
import { linksRouter } from './links';
import { meetsRouter } from './meets';
import { consultsRouter } from './consults';
import { costsRouter } from './costs';
import { launchGuard, togetherOpen } from './launch';
import { accessStatus, activeSanction, birthSchema, canMeet, confirmAccess, isLocked, listedUser, lockedError, safetyGuard, safetyRouter, sameAgeGroup, tooYoung } from './safety';
import { canManage, groupLifeExport, groupLifeRouter, groupOutingDto, outingRowSelect, visiblePlace, withdrawFromOuting } from './groupLife';
import { helpAsksRouter } from '../help/routes';
import { notifyConnection, notifyGroup, notifyProfile } from '../push/service';

export const togetherRouter = Router();
// Limites par compte authentifié : jamais par adresse IP partagée dans un foyer.
// Lectures et écritures séparées : relever ses messages ne doit pas empêcher d'en envoyer.
const limiter = (limit: number, reads: boolean) => rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: process.env.NODE_ENV === 'test' ? 5000 : limit,
  skip: (req) => (req.method === 'GET') !== reads,
  keyGenerator: (req) => uid(req),
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  message: { error: { code: 'rate_limited', message: 'Trop de tentatives, réessayez dans quelques minutes' } },
});
togetherRouter.use(limiter(600, true), limiter(120, false));
togetherRouter.use((_req, res, next) => { res.set('Cache-Control', 'no-store'); next(); });
// Interrupteur de lancement, puis âge, règles et sanctions : vérifiés ici pour toutes les routes, y compris celles ajoutées plus tard.
togetherRouter.use(launchGuard, safetyGuard);
togetherRouter.use(safetyRouter);
togetherRouter.use('/help', helpAsksRouter);

export const togetherInterests = ['concerts', 'restaurants', 'cinema', 'culture', 'sport', 'shopping', 'voyage', 'jeux', 'musique'] as const;
export const togetherProfileSchema = z.object({
  alias: z.string().trim().min(3).max(32).regex(/^[\p{L}\p{N} _-]+$/u, 'Utilisez un pseudo sans lien ni e-mail').refine((alias) => /\p{L}/u.test(alias) && (alias.match(/\p{N}/gu)?.length ?? 0) <= 6, 'Ne saisissez pas de numéro de téléphone'),
  interests: z.array(z.enum(togetherInterests)).max(9).default([]),
  discoverable: z.boolean().default(false),
  acceptPublicProfile: z.literal(true, { message: 'Votre accord explicite est requis' }),
  /** Première fois seulement. Utilisé pour vérifier l'âge minimum, jamais enregistré tel quel. */
  birth: birthSchema.optional(),
  /** Version des règles lue (GET /together/rules). */
  acceptRules: z.string().max(20).optional(),
}).strict();
export const togetherDiscoverSchema = z.object({
  q: z.string().trim().max(32).optional(),
  interest: z.enum(togetherInterests).optional(),
  offset: z.coerce.number().int().min(0).max(1000).default(0),
});
export const togetherTargetSchema = z.object({ profileId: z.string().uuid() }).strict();
export const togetherReportSchema = togetherTargetSchema.extend({
  reason: z.enum(['HARASSMENT', 'INAPPROPRIATE_ALIAS', 'SPAM', 'MINOR_SAFETY', 'OTHER']),
}).strict();

const privateSelect = { ...publicSelect, discoverable: true } as const;

export async function togetherDashboard(userId: string, { full = false } = {}) {
  const closed = !await togetherOpen();
  return snapshot(async (tx) => {
    const [me, blocks, excluded] = await Promise.all([
      tx.togetherProfile.findUnique({ where: { userId }, select: privateSelect }),
      tx.togetherBlock.findMany({
        where: { blockerId: userId },
        orderBy: { createdAt: 'desc' },
        select: { id: true, blockedAlias: true },
      }),
      blockedUsers(tx, userId),
    ]);
    const access = await accessStatus(tx, userId, me !== null);
    // Accès suspendu : contacts masqués dans l'application, mais présents dans l'export des données.
    const links = me && (full || !access.locked) ? await tx.togetherConnection.findMany({
      where: participant(me.id),
      orderBy: { createdAt: 'desc' },
      include: { low: { select: { ...publicSelect, userId: true } }, high: { select: { ...publicSelect, userId: true } } },
    }) : [];
    const unread = me ? await unreadByConnection(tx, me.id) : new Map<string, { count: number }>();
    const connections = links.flatMap((link) => {
      const other = link.lowId === me!.id ? link.high : link.low;
      if (excluded.includes(other.userId)) return [];
      // Sélection explicite : aucune fuite de l'identifiant du compte sous-jacent.
      const { id, alias, interests } = other;
      return [{ id: link.id, state: link.acceptedAt ? 'FRIEND' : link.requestedBy === me!.id ? 'OUTGOING' : 'INCOMING',
        profile: { id, alias, interests }, unread: unread.get(link.id)?.count ?? 0 }];
    });
    return { me, connections, blocks: blocks.map((b) => ({ id: b.id, alias: b.blockedAlias })), ...access.fields, ...(closed ? { closed: true } : {}) };
  });
}

togetherRouter.get('/', ah(async (req, res) => res.json(await togetherDashboard(uid(req)))));

togetherRouter.put('/me', ah(async (req, res) => {
  const { alias, interests, discoverable, birth, acceptRules } = togetherProfileSchema.parse(req.body);
  const userId = uid(req);
  const data = { alias, interests: [...new Set(interests)], discoverable };
  const me = await serial(async (tx) => {
    // Relu ici : une suspension décidée au même instant ne laisse pas recréer un profil.
    if (await isLocked(tx, userId)) throw lockedError((await activeSanction(tx, userId))!.kind);
    const access = await confirmAccess(tx, userId, { birth, acceptRules });
    if (access.refused) return null; // Refus enregistré : l'erreur part après la transaction.
    if (access.minor && discoverable) throw new HttpError(403, 'together_minor_directory', 'L’annuaire est réservé aux adultes. Invitez vos amis avec votre code.');
    return tx.togetherProfile.upsert({ where: { userId }, create: { userId, ...data }, update: data, select: privateSelect });
  });
  if (!me) throw tooYoung();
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
  const result = await snapshot(async (tx) => {
    const me = await member(tx, userId);
    if ((await accessStatus(tx, userId, true)).fields.minor) throw new HttpError(403, 'together_minor_directory', 'L’annuaire est réservé aux adultes. Invitez vos amis avec votre code.');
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
        user: { is: listedUser() },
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
    // Même réponse qu'un code inconnu : rien n'indique un âge ou une suspension.
    if (!await canMeet(tx, userId, other.userId)) throw unavailable();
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
  notifyProfile(userId, profileId);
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
    const peer = await target(tx, userId, other);
    if (!await canMeet(tx, userId, peer.userId)) throw unavailable();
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
export const togetherOutingSchema = z.object({
  clientId: z.string().uuid(),
  title: z.string().trim().min(3).max(80),
  location: z.string().trim().min(2).max(120),
  startAt: z.string().datetime({ offset: true }),
}).strict();
export const togetherOutingDecisionSchema = z.object({ decision: z.enum(['accept', 'decline', 'cancel']) }).strict();

type OutingRow = { id: string; proposerId: string; title: string; location: string; startAt: Date; status: string; createdAt: Date };
const outingDto = (o: OutingRow, me: string) => ({
  id: o.id, mine: o.proposerId === me, title: o.title, location: o.location, startAt: o.startAt,
  status: o.status === 'PENDING' && o.startAt <= new Date() ? 'EXPIRED' : o.status,
  createdAt: o.createdAt,
});
const outingSelect = { id: true, proposerId: true, title: true, location: true, startAt: true, status: true, createdAt: true } as const;
togetherRouter.get('/connections/:id/thread', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const { before } = threadQuery.parse(req.query);
  const userId = uid(req);
  const data = await snapshot(async (tx) => {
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
  const { content, clientId } = messageSchema.parse(req.body);
  const userId = uid(req);
  const data = await inConversation(Prisma.sql`SELECT 1 FROM "TogetherConnection" WHERE "id" = ${id} FOR NO KEY UPDATE`, async (tx) => {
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
  notifyConnection(userId, id);
}));

togetherRouter.post('/connections/:id/read', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const { messageId } = readSchema.parse(req.body);
  await serial(async (tx) => {
    const { me } = await acceptedFriend(tx, uid(req), id);
    const msg = await tx.togetherMessage.findFirst({ where: { id: messageId, connectionId: id }, select: { createdAt: true } });
    if (!msg) throw notFound('Message');
    const link = await tx.togetherConnection.findUniqueOrThrow({ where: { id }, select: { lowId: true, lowReadAt: true, highReadAt: true } });
    await tx.togetherConnection.update({ where: { id }, data: link.lowId === me.id
      ? { lowReadAt: later(link.lowReadAt, msg.createdAt) } : { highReadAt: later(link.highReadAt, msg.createdAt) } });
  });
  res.status(204).end();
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
  const { reason } = messageReportSchema.parse(req.body);
  const userId = uid(req);
  await serial(async (tx) => {
    const { other } = await acceptedFriend(tx, userId, id);
    // Uniquement un message reçu dans la relation courante ; aucun accès libre
    // de la modération aux conversations. L'extrait est chiffré et conservé au signalement.
    const msg = await tx.togetherMessage.findFirst({ where: { id: messageId, connectionId: id, senderId: other.id }, select: { content: true } });
    if (!msg) throw notFound('Message');
    await reportWithEvidence(tx, userId, other, reason, msg.content);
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
  return snapshot(async (tx) => {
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
export const togetherGroupOutingSchema = togetherOutingSchema.extend({ placeId: z.string().uuid().optional() }).strict();
export const togetherRsvpSchema = z.object({ decision: z.enum(['GOING', 'NOT_GOING', 'CLEAR']) }).strict();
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

/** Prochaine sortie et sondages ouverts de plusieurs groupes à la fois. */
async function groupExtras(tx: Tx, groupIds: string[]) {
  const next = await tx.togetherGroup.findMany({ where: { id: { in: groupIds } }, select: { id: true, outings: {
    where: { cancelledAt: null, startAt: { gt: new Date() } }, orderBy: [{ startAt: 'asc' }, { id: 'asc' }], take: 1, select: { id: true, title: true, startAt: true },
  } } });
  const polls = await tx.togetherPoll.groupBy({ by: ['groupId'], where: { groupId: { in: groupIds }, closedAt: null }, _count: true });
  return new Map(next.map((g) => [g.id, { nextOuting: g.outings[0] ?? null, openPolls: polls.find((p) => p.groupId === g.id)?._count ?? 0 }]));
}

function groupSummary(a: GroupAccess, unread: number, extras: Awaited<ReturnType<typeof groupExtras>>) {
  const base = { id: a.group.id, name: a.group.name, owner: a.group.owner, isOwner: a.isOwner, state: a.own.joinedAt ? 'ACTIVE' : 'INVITED', myRole: roleOf(a.group, a.own) };
  if (!a.own.joinedAt) return base; // Aperçu minimal avant accord.
  return { ...base, unread, muted: a.own.muted, showRsvp: a.own.showRsvp, membersCanPropose: a.group.membersCanPropose, ...extras.get(a.group.id)!,
    memberCount: a.group.members.filter(m => m.joinedAt).length };
}

async function groupDetail(tx: Tx, a: GroupAccess, unread: number) {
  const summary = groupSummary(a, unread, await groupExtras(tx, [a.group.id]));
  // Une invitation ne dévoile ni les participants ni les lieux des sorties.
  if (!a.own.joinedAt) return { ...summary, members: [], outings: [] };
  const shares = await tx.togetherShareItem.findMany({
    where: { member: { groupId: a.group.id, joinedAt: { not: null } } }, orderBy: { key: 'asc' }, select: { memberId: true, key: true, content: true },
  });
  const members = a.group.members.filter(m => m.joinedAt || a.isOwner).map(m => ({
    id: m.id, profile: { id: m.profile.id, alias: m.profile.alias },
    mine: m.profileId === a.me.id, isOwner: m.profileId === a.group.ownerId, state: m.joinedAt ? 'ACTIVE' : 'INVITED', role: roleOf(a.group, m),
    // Uniquement ce que la personne a écrit et choisi pour ce groupe.
    shared: shares.filter(x => x.memberId === m.id).map(({ key, content }) => ({ key, content })),
  }));
  const rows = await tx.togetherGroupOuting.findMany({
    where: { groupId: a.group.id }, orderBy: [{ startAt: 'asc' }, { id: 'asc' }], select: outingRowSelect,
  });
  return { ...summary, members, outings: rows.map(o => groupOutingDto(o, a)) };
}

async function groupList(tx: Tx, userId: string) {
  const me = await tx.togetherProfile.findUnique({ where: { userId }, select: { id: true, userId: true } });
  if (!me) return [];
  const unread = await unreadByGroup(tx, me.id);
  return (await groupAccesses(tx, me)).map((access) => ({ access, unread: unread.get(access.group.id)?.count ?? 0 }));
}

/** Export : groupes encore accessibles, avec les contenus que la personne peut lire. */
export async function togetherGroupsExport(userId: string) {
  return snapshot(async tx => {
    const out = [];
    for (const { access, unread } of await groupList(tx, userId)) {
      out.push({ ...await groupDetail(tx, access, unread), ...(access.own.joinedAt ? await groupLifeExport(tx, access) : {}) });
    }
    return out;
  });
}

togetherRouter.get('/groups', ah(async (req, res) => {
  const userId = uid(req);
  res.json(await snapshot(async tx => {
    await member(tx, userId);
    const groups = await groupList(tx, userId);
    const extras = await groupExtras(tx, groups.filter((g) => g.access.own.joinedAt).map((g) => g.access.group.id));
    return { items: groups.map((g) => groupSummary(g.access, g.unread, extras)) };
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
  res.json(await snapshot(async tx => {
    const a = await groupAccess(tx, uid(req), id, false);
    return groupDetail(tx, a, (await unreadByGroup(tx, a.me.id)).get(id)?.count ?? 0);
  }));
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
    if (!await canMeet(tx, uid(req), other.userId) || !await sameAgeGroup(tx, [other.userId, ...a.group.members.filter(m => m.joinedAt).map(m => m.profile.userId)])) throw groupUnavailable();
    if (a.group.members.length >= 20 || await tx.togetherGroupMember.count({ where: { profileId } }) >= 20) throw groupLimit();
    await tx.togetherGroupMember.create({ data: { groupId: id, profileId } });
  });
  res.status(204).end();
  notifyProfile(uid(req), profileId);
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
    if (!await sameAgeGroup(tx, [uid(req), ...a.group.members.filter(m => m.joinedAt).map(m => m.profile.userId)])) throw groupUnavailable();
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
    // Sans cela, la personne retirée reviendrait avec le même lien.
    await tx.togetherGroupLink.updateMany({ where: { groupId: id, revokedAt: null }, data: { revokedAt: new Date() } });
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
  const body = togetherGroupOutingSchema.parse(req.body);
  const startAt = new Date(body.startAt);
  const data = await serial(async tx => {
    const a = await groupWrite(tx, uid(req), id);
    if (!a.isOwner && !a.group.membersCanPropose) throw groupUnavailable();
    const key = { groupId: id, clientId: body.clientId };
    const previous = await tx.togetherGroupOuting.findUnique({ where: { groupId_clientId: key } });
    if (previous) {
      if (previous.title !== body.title || previous.location !== body.location || previous.startAt.getTime() !== startAt.getTime() || previous.placeId !== (body.placeId ?? null)) throw duplicateConflict();
      return { id: previous.id };
    }
    const now = Date.now();
    if (startAt.getTime() <= now || startAt.getTime() > now + 366 * 86400_000) throw new HttpError(400, 'invalid_outing_date', 'Choisissez une date future dans les douze prochains mois.');
    if (await tx.togetherGroupOuting.count({ where: { groupId: id } }) >= 100) throw groupLimit();
    if (body.placeId) await visiblePlace(tx, body.placeId);
    return tx.togetherGroupOuting.create({ data: { ...key, creatorId: a.own.id, placeId: body.placeId ?? null, title: body.title, location: body.location, startAt }, select: { id: true } });
  });
  res.json(data);
  notifyGroup(uid(req), id);
}));

togetherRouter.put('/groups/:id/outings/:outingId/rsvp', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const outingId = z.string().uuid().parse(req.params.outingId);
  const { decision } = togetherRsvpSchema.parse(req.body);
  await serial(async tx => {
    const a = await groupWrite(tx, uid(req), id);
    const outing = await tx.togetherGroupOuting.findFirst({ where: { id: outingId, groupId: id } });
    if (!outing) throw groupUnavailable();
    if (outing.cancelledAt || outing.startAt <= new Date()) throw new HttpError(409, 'outing_state', 'Cette sortie ne peut plus être modifiée.');
    const key = { outingId, memberId: a.own.id };
    if (decision === 'CLEAR') await tx.togetherGroupRsvp.deleteMany({ where: key });
    // Se retirer d'une sortie retire aussi ses trajets et libère ses tâches.
    if (decision !== 'GOING') await withdrawFromOuting(tx, a.own.id, outingId);
    if (decision !== 'CLEAR') await tx.togetherGroupRsvp.upsert({ where: { outingId_memberId: key }, create: { ...key, groupId: id, decision }, update: { decision } });
  });
  res.status(204).end();
}));

togetherRouter.post('/groups/:id/outings/:outingId/cancel', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const outingId = z.string().uuid().parse(req.params.outingId);
  await serial(async tx => {
    const a = await groupAccess(tx, uid(req), id);
    const outing = await tx.togetherGroupOuting.findFirst({ where: { id: outingId, groupId: id } });
    if (!outing || !canManage(a, outing)) throw groupUnavailable();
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
    const removed = await tx.togetherGroupOuting.deleteMany({ where: { id: outingId, groupId: id,
      ...(a.isOwner ? {} : { creatorId: a.own.id }),
      OR: [{ cancelledAt: { not: null } }, { startAt: { lte: new Date() } }],
    } });
    if (!removed.count) throw groupUnavailable();
  });
  res.status(204).end();
}));

// ── Together V4 : discussion, sondages, organisation, trajets, partage choisi et notifications ──
togetherRouter.use(groupLifeRouter);
// ── Vague 8 : invitations, « Qui voit quoi », suggestions, récapitulatif et suivi des signalements ──
togetherRouter.use(insightsRouter);
// ── F11 : créneaux à plusieurs, rôles et liens d'invitation ──
togetherRouter.use(meetsRouter);
togetherRouter.use(consultsRouter);
togetherRouter.use(costsRouter);
togetherRouter.use(linksRouter);
