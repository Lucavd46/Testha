// Freedom Together V4 : la vie d'un groupe privé.
// Principes : appartenance revérifiée dans chaque transaction, chacun n'agit que pour soi,
// aucune donnée du profil fonctionnel, du planning ou des routines n'est lue pour être partagée.
import { Router } from 'express';
import type { Request } from 'express';
import { z } from 'zod';
import type { Prisma } from '@prisma/client';
import { type Tx } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import { demoFilter, OPEN_REPORTS_INCLUDE, placeSummary } from '../places/service';
import { accessLevel } from '../places/accessibility';
import { getFullProfile } from '../profile/service';
import {
  blockedUsers, duplicateConflict, groupAccess, groupUnavailable, historyLimit, later, member, messageReportSchema, messageSchema,
  participant, readSchema, reportWithEvidence, serial, snapshot, threadOrder, threadQuery, unreadByConnection, unreadByGroup, type GroupAccess,
} from './core';

export const groupLifeRouter = Router();

const id = (req: Request, name = 'id') => z.string().uuid().parse(req.params[name]);
const lifeLimit = (what: string) => new HttpError(409, 'together_group_limit', `Limite atteinte : ${what}.`);
const aliasOf = (a: GroupAccess, memberId: string | null) => a.group.members.find((m) => m.id === memberId)?.profile.alias ?? null;

// ── Schémas ──
export const groupSettingsSchema = z.object({ membersCanPropose: z.boolean() }).strict();
export const groupPreferencesSchema = z.object({ muted: z.boolean() }).strict();
export const pollSchema = z.object({
  clientId: z.string().uuid(),
  kind: z.enum(['ACTIVITY', 'PLACE', 'DATE']),
  title: z.string().trim().min(3).max(120),
  multiple: z.boolean().default(true),
  options: z.array(z.object({
    label: z.string().trim().max(80).default(''),
    startAt: z.string().datetime({ offset: true }).optional(),
    placeId: z.string().uuid().optional(),
  }).strict()).min(2).max(8),
}).strict().superRefine((p, ctx) => {
  p.options.forEach((o, i) => {
    const bad = (message: string) => ctx.addIssue({ code: 'custom', path: ['options', i], message });
    if (p.kind === 'DATE' ? !o.startAt : !o.label) bad(p.kind === 'DATE' ? 'Choisissez une date' : 'Écrivez une proposition');
    if (p.kind !== 'DATE' && o.startAt) bad('Date réservée aux sondages de date');
    if (p.kind !== 'PLACE' && o.placeId) bad('Lieu réservé aux sondages de lieu');
  });
  const keys = p.options.map((o) => (o.startAt ? new Date(o.startAt).toISOString() : o.label.toLocaleLowerCase('fr')));
  if (new Set(keys).size !== keys.length) ctx.addIssue({ code: 'custom', path: ['options'], message: 'Deux propositions sont identiques' });
});
export const voteSchema = z.object({ optionIds: z.array(z.string().uuid()).max(8) }).strict();
export const outingPlaceSchema = z.object({ placeId: z.string().uuid().nullable() }).strict();
export const taskSchema = z.object({ clientId: z.string().uuid(), label: z.string().trim().min(2).max(100) }).strict();
export const taskActionSchema = z.object({ action: z.enum(['claim', 'release', 'done', 'undone']) }).strict();
export const rideSchema = z.object({
  kind: z.enum(['OFFER', 'NEED', 'TOGETHER']),
  seats: z.number().int().min(1).max(8).default(1),
  location: z.string().trim().min(2).max(120),
  note: z.string().trim().max(300).optional(),
}).strict();
export const rideAnswerSchema = z.object({ accept: z.boolean() }).strict();
export const sharingSchema = z.object({
  items: z.array(z.object({
    key: z.enum(['ABOUT', 'AVAILABILITY', 'TRANSPORT', 'HELPFUL', 'CONTACT']),
    content: z.string().trim().min(1).max(300),
  }).strict()).max(5).refine((v) => new Set(v.map((x) => x.key)).size === v.length, 'Rubrique en double'),
  acceptSharing: z.literal(true, { message: 'Votre accord explicite est requis' }),
}).strict();
const hhmm = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'Heure attendue au format HH:mm').nullable();
export const notificationPrefsSchema = z.object({
  messages: z.boolean(), groupMessages: z.boolean(), invitations: z.boolean(), outings: z.boolean(), polls: z.boolean(),
  showDetails: z.boolean(), quietStart: hhmm, quietEnd: hhmm,
}).strict().refine((p) => (p.quietStart === null) === (p.quietEnd === null), 'Indiquez le début et la fin des heures calmes');

// ── Lieux ──
const placeInclude = { attributes: true, reports: OPEN_REPORTS_INCLUDE } as const;

/** Un lieu lié doit exister et être visible (données fictives exclues selon la configuration). */
export async function visiblePlace(tx: Tx, placeId: string) {
  const place = await tx.place.findFirst({ where: { id: placeId, ...demoFilter() }, select: { id: true } });
  if (!place) throw notFound('Lieu');
}

type LinkedPlace = Prisma.PlaceGetPayload<{ include: typeof placeInclude }>;
/** Informations publiques du lieu ; « inconnu » reste inconnu, jamais supposé accessible. */
const placeBrief = (p: LinkedPlace | null) => p && {
  id: p.id, name: p.name, city: p.city, isDemo: p.isDemo,
  accessLevel: accessLevel(p.attributes, new Date(), p.reports.map((r) => r.type)),
};

// ── Sorties (partagé avec les routes V3) ──
export const outingRowSelect = {
  id: true, title: true, location: true, startAt: true, cancelledAt: true, creatorId: true,
  place: { include: placeInclude },
  rsvps: { where: { member: { joinedAt: { not: null } } }, select: { memberId: true, decision: true } },
} satisfies Prisma.TogetherGroupOutingSelect;
type OutingDetailRow = Prisma.TogetherGroupOutingGetPayload<{ select: typeof outingRowSelect }>;

export const canManage = (a: GroupAccess, o: { creatorId: string | null }) => a.isOwner || o.creatorId === a.own.id;

export function groupOutingDto(o: OutingDetailRow, a: GroupAccess) {
  return {
    id: o.id, title: o.title, location: o.location, startAt: o.startAt,
    status: o.cancelledAt ? 'CANCELLED' : o.startAt <= new Date() ? 'PAST' : 'OPEN',
    myDecision: o.rsvps.find((r) => r.memberId === a.own.id)?.decision ?? null,
    going: o.rsvps.filter((r) => r.decision === 'GOING').length,
    notGoing: o.rsvps.filter((r) => r.decision === 'NOT_GOING').length,
    canManage: canManage(a, o),
    place: placeBrief(o.place),
  };
}

/** Retire les engagements d'une personne sur une sortie (trajets, demandes, tâches prises et non terminées). */
export async function withdrawFromOuting(tx: Tx, memberId: string, outingId: string) {
  await tx.togetherRide.deleteMany({ where: { memberId, outingId } });
  await tx.togetherRideRequest.deleteMany({ where: { memberId, ride: { outingId } } });
  await tx.togetherOutingTask.updateMany({ where: { assigneeId: memberId, outingId, doneAt: null }, data: { assigneeId: null } });
}

async function outingAccess(tx: Tx, req: Request, open = true) {
  const a = await groupAccess(tx, uid(req), id(req));
  const outing = await tx.togetherGroupOuting.findFirst({ where: { id: id(req, 'outingId'), groupId: a.group.id }, select: outingRowSelect });
  if (!outing) throw groupUnavailable();
  if (open && (outing.cancelledAt || outing.startAt <= new Date())) throw new HttpError(409, 'outing_state', 'Cette sortie ne peut plus être modifiée.');
  return { a, outing };
}

// ── Réglages du groupe ──
groupLifeRouter.put('/groups/:id/settings', ah(async (req, res) => {
  const data = groupSettingsSchema.parse(req.body);
  await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    if (!a.isOwner) throw groupUnavailable();
    await tx.togetherGroup.update({ where: { id: a.group.id }, data });
  });
  res.status(204).end();
}));

groupLifeRouter.put('/groups/:id/preferences', ah(async (req, res) => {
  const data = groupPreferencesSchema.parse(req.body);
  await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    await tx.togetherGroupMember.update({ where: { id: a.own.id }, data });
  });
  res.status(204).end();
}));

// ── Discussion ──
const groupMessageSelect = { id: true, memberId: true, content: true, createdAt: true } as const;
type GroupMessageRow = { id: string; memberId: string; content: string; createdAt: Date };
const groupMessageDto = (m: GroupMessageRow, a: GroupAccess) => ({
  id: m.id, mine: m.memberId === a.own.id, memberId: m.memberId, author: aliasOf(a, m.memberId) ?? '', content: m.content, createdAt: m.createdAt,
  canDelete: a.isOwner || m.memberId === a.own.id,
});
/** Un membre ne voit que les messages envoyés depuis son arrivée. */
const visibleMessages = (a: GroupAccess) => ({ groupId: a.group.id, createdAt: { gte: a.own.joinedAt! } });

groupLifeRouter.get('/groups/:id/messages', ah(async (req, res) => {
  const { before } = threadQuery.parse(req.query);
  res.json(await snapshot(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    const where = visibleMessages(a);
    if (before && !(await tx.togetherGroupMessage.findFirst({ where: { ...where, id: before }, select: { id: true } }))) throw notFound('Page de messages');
    const rows = await tx.togetherGroupMessage.findMany({
      where, orderBy: threadOrder, take: 31, ...(before ? { cursor: { id: before }, skip: 1 } : {}), select: groupMessageSelect,
    });
    const page = rows.slice(0, 30);
    return { messages: page.map((m) => groupMessageDto(m, a)), nextCursor: rows.length > 30 ? page[29].id : null };
  }));
}));

groupLifeRouter.post('/groups/:id/messages', ah(async (req, res) => {
  const { clientId, content } = messageSchema.parse(req.body);
  res.json(await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    const key = { memberId: a.own.id, clientId };
    const previous = await tx.togetherGroupMessage.findUnique({ where: { memberId_clientId: key }, select: groupMessageSelect });
    if (previous) {
      if (previous.content !== content) throw duplicateConflict();
      return groupMessageDto(previous, a);
    }
    if ((await tx.togetherGroupMessage.count({ where: { groupId: a.group.id } })) >= 2000) throw historyLimit();
    return groupMessageDto(await tx.togetherGroupMessage.create({ data: { ...key, groupId: a.group.id, content }, select: groupMessageSelect }), a);
  }));
}));

groupLifeRouter.post('/groups/:id/read', ah(async (req, res) => {
  const { messageId } = readSchema.parse(req.body);
  await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    const msg = await tx.togetherGroupMessage.findFirst({ where: { ...visibleMessages(a), id: messageId }, select: { createdAt: true } });
    if (!msg) throw notFound('Message');
    await tx.togetherGroupMember.update({ where: { id: a.own.id }, data: { lastReadAt: later(a.own.lastReadAt, msg.createdAt) } });
  });
  res.status(204).end();
}));

groupLifeRouter.delete('/groups/:id/messages/:messageId', ah(async (req, res) => {
  await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    const removed = await tx.togetherGroupMessage.deleteMany({
      where: { ...visibleMessages(a), id: id(req, 'messageId'), ...(a.isOwner ? {} : { memberId: a.own.id }) },
    });
    if (!removed.count) throw notFound('Message');
  });
  res.status(204).end();
}));

groupLifeRouter.post('/groups/:id/messages/:messageId/report', ah(async (req, res) => {
  const { reason } = messageReportSchema.parse(req.body);
  await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    const msg = await tx.togetherGroupMessage.findFirst({
      where: { ...visibleMessages(a), id: id(req, 'messageId'), memberId: { not: a.own.id } }, select: { memberId: true, content: true },
    });
    const author = msg && a.group.members.find((m) => m.id === msg.memberId);
    if (!msg || !author) throw notFound('Message');
    await reportWithEvidence(tx, uid(req), author.profile, reason, msg.content);
  });
  res.status(204).end();
}));

// ── Sondages ──
const pollSelect = {
  id: true, kind: true, title: true, multiple: true, closedAt: true, createdAt: true, creatorId: true,
  options: {
    orderBy: { position: 'asc' },
    select: { id: true, label: true, startAt: true, place: { include: placeInclude }, votes: { select: { memberId: true } } },
  },
} satisfies Prisma.TogetherPollSelect;
type PollRow = Prisma.TogetherPollGetPayload<{ select: typeof pollSelect }>;
/** Totaux et votes personnels seulement : personne ne voit qui a choisi quoi. */
const pollDto = (p: PollRow, a: GroupAccess) => ({
  id: p.id, kind: p.kind, title: p.title, multiple: p.multiple, createdAt: p.createdAt, closed: p.closedAt !== null,
  canManage: canManage(a, p), voters: new Set(p.options.flatMap((o) => o.votes.map((v) => v.memberId))).size,
  options: p.options.map((o) => ({
    id: o.id, label: o.label, startAt: o.startAt, place: placeBrief(o.place), votes: o.votes.length, mine: o.votes.some((v) => v.memberId === a.own.id),
  })),
});
async function pollAccess(tx: Tx, req: Request) {
  const a = await groupAccess(tx, uid(req), id(req));
  const poll = await tx.togetherPoll.findFirst({ where: { id: id(req, 'pollId'), groupId: a.group.id }, select: pollSelect });
  if (!poll) throw notFound('Sondage');
  return { a, poll };
}

groupLifeRouter.get('/groups/:id/polls', ah(async (req, res) => {
  res.json(await snapshot(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    const rows = await tx.togetherPoll.findMany({ where: { groupId: a.group.id }, orderBy: threadOrder, select: pollSelect });
    return { items: rows.map((p) => pollDto(p, a)) };
  }));
}));

groupLifeRouter.post('/groups/:id/polls', ah(async (req, res) => {
  const body = pollSchema.parse(req.body);
  res.json(await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    const key = { groupId: a.group.id, clientId: body.clientId };
    const previous = await tx.togetherPoll.findUnique({ where: { groupId_clientId: key }, select: { ...pollSelect, creatorId: true } });
    if (previous) {
      const same = previous.creatorId === a.own.id && previous.title === body.title && previous.kind === body.kind && previous.options.length === body.options.length
        && previous.options.every((o, i) => o.label === body.options[i].label && (o.startAt?.getTime() ?? 0) === (body.options[i].startAt ? new Date(body.options[i].startAt!).getTime() : 0));
      if (!same) throw duplicateConflict();
      return { id: previous.id };
    }
    const now = Date.now();
    for (const o of body.options) {
      if (o.placeId) await visiblePlace(tx, o.placeId);
      const t = o.startAt ? new Date(o.startAt).getTime() : null;
      if (t !== null && (t <= now || t > now + 366 * 86400_000)) throw new HttpError(400, 'invalid_outing_date', 'Choisissez des dates futures dans les douze prochains mois.');
    }
    if ((await tx.togetherPoll.count({ where: { groupId: a.group.id } })) >= 50) throw lifeLimit('50 sondages par groupe');
    const poll = await tx.togetherPoll.create({ data: { ...key, creatorId: a.own.id, kind: body.kind, title: body.title, multiple: body.multiple }, select: { id: true } });
    // createMany direct (et non imbriqué) : le chiffrement des libellés s'applique par modèle.
    await tx.togetherPollOption.createMany({ data: body.options.map((o, position) => ({
      pollId: poll.id, position, label: o.label, startAt: o.startAt ? new Date(o.startAt) : null, placeId: o.placeId ?? null,
    })) });
    return poll;
  }));
}));

groupLifeRouter.put('/groups/:id/polls/:pollId/vote', ah(async (req, res) => {
  const optionIds = [...new Set(voteSchema.parse(req.body).optionIds)];
  await serial(async (tx) => {
    const { a, poll } = await pollAccess(tx, req);
    if (poll.closedAt) throw new HttpError(409, 'poll_closed', 'Ce sondage est terminé.');
    if (optionIds.some((o) => !poll.options.some((x) => x.id === o))) throw notFound('Proposition');
    if (!poll.multiple && optionIds.length > 1) throw new HttpError(400, 'poll_single', 'Un seul choix est possible.');
    await tx.togetherPollVote.deleteMany({ where: { memberId: a.own.id, option: { pollId: poll.id } } });
    await tx.togetherPollVote.createMany({ data: optionIds.map((optionId) => ({ optionId, memberId: a.own.id })) });
  });
  res.status(204).end();
}));

groupLifeRouter.post('/groups/:id/polls/:pollId/close', ah(async (req, res) => {
  await serial(async (tx) => {
    const { a, poll } = await pollAccess(tx, req);
    if (!canManage(a, poll)) throw notFound('Sondage');
    if (!poll.closedAt) await tx.togetherPoll.update({ where: { id: poll.id }, data: { closedAt: new Date() } });
  });
  res.status(204).end();
}));

groupLifeRouter.delete('/groups/:id/polls/:pollId', ah(async (req, res) => {
  await serial(async (tx) => {
    const { a, poll } = await pollAccess(tx, req);
    if (!canManage(a, poll)) throw notFound('Sondage');
    await tx.togetherPoll.delete({ where: { id: poll.id } });
  });
  res.status(204).end();
}));

// ── Organisation d'une sortie : lieu, tâches, trajets ──
async function organisation(tx: Tx, a: GroupAccess, outingId: string) {
  const [tasks, rides] = await Promise.all([
    tx.togetherOutingTask.findMany({ where: { outingId }, orderBy: [{ createdAt: 'asc' }, { id: 'asc' }] }),
    tx.togetherRide.findMany({ where: { outingId }, orderBy: [{ createdAt: 'asc' }, { id: 'asc' }], include: { requests: { orderBy: { createdAt: 'asc' } } } }),
  ]);
  return {
    tasks: tasks.map((t) => ({
      id: t.id, label: t.label, done: t.doneAt !== null, assignee: aliasOf(a, t.assigneeId), mine: t.assigneeId === a.own.id, canDelete: canManage(a, t),
    })),
    rides: rides.map((r) => {
      const mine = r.memberId === a.own.id;
      const own = r.requests.find((x) => x.memberId === a.own.id);
      const accepted = r.requests.filter((x) => x.state === 'ACCEPTED').length;
      return {
        id: r.id, kind: r.kind, alias: aliasOf(a, r.memberId), mine, location: r.location, seats: r.seats, seatsLeft: Math.max(0, r.seats - accepted),
        // Les précisions ne sont montrées qu'à l'auteur et aux personnes qu'il a acceptées.
        note: mine || own?.state === 'ACCEPTED' ? r.note : null,
        myRequest: own?.state ?? null,
        requests: mine ? r.requests.map((x) => ({ id: x.id, alias: aliasOf(a, x.memberId), state: x.state })) : [],
      };
    }),
  };
}

groupLifeRouter.get('/groups/:id/outings/:outingId', ah(async (req, res) => {
  const { sensitive } = await getFullProfile(uid(req));
  res.json(await snapshot(async (tx) => {
    const { a, outing } = await outingAccess(tx, req, false);
    const place = outing.place && placeSummary(outing.place, sensitive);
    return {
      ...groupOutingDto(outing, a),
      groupName: a.group.name,
      // Comparaison avec mes propres besoins : calculée pour moi seul, jamais transmise au groupe.
      access: place && { address: place.address, provenance: place.provenance, needs: place.needs, compatible: place.compatible, openReports: outing.place!.reports.length },
      ...(await organisation(tx, a, outing.id)),
    };
  }));
}));

groupLifeRouter.put('/groups/:id/outings/:outingId/place', ah(async (req, res) => {
  const { placeId } = outingPlaceSchema.parse(req.body);
  await serial(async (tx) => {
    const { a, outing } = await outingAccess(tx, req);
    if (!canManage(a, outing)) throw groupUnavailable();
    if (placeId) await visiblePlace(tx, placeId);
    const name = placeId && (await tx.place.findUniqueOrThrow({ where: { id: placeId }, select: { name: true } })).name;
    // Le lieu affiché reste celui dont on montre l'accessibilité.
    await tx.togetherGroupOuting.update({ where: { id: outing.id }, data: { placeId, ...(name ? { location: name } : {}) } });
  });
  res.status(204).end();
}));

groupLifeRouter.post('/groups/:id/outings/:outingId/tasks', ah(async (req, res) => {
  const { clientId, label } = taskSchema.parse(req.body);
  res.json(await serial(async (tx) => {
    const { a, outing } = await outingAccess(tx, req);
    const key = { outingId: outing.id, clientId };
    const previous = await tx.togetherOutingTask.findUnique({ where: { outingId_clientId: key }, select: { id: true, label: true, creatorId: true } });
    if (previous) {
      if (previous.label !== label || previous.creatorId !== a.own.id) throw duplicateConflict();
      return { id: previous.id };
    }
    if ((await tx.togetherOutingTask.count({ where: { outingId: outing.id } })) >= 30) throw lifeLimit('30 tâches par sortie');
    return tx.togetherOutingTask.create({ data: { ...key, groupId: a.group.id, creatorId: a.own.id, label }, select: { id: true } });
  }));
}));

groupLifeRouter.put('/groups/:id/outings/:outingId/tasks/:taskId', ah(async (req, res) => {
  const { action } = taskActionSchema.parse(req.body);
  await serial(async (tx) => {
    const { a, outing } = await outingAccess(tx, req);
    const task = await tx.togetherOutingTask.findFirst({ where: { id: id(req, 'taskId'), outingId: outing.id } });
    if (!task) throw notFound('Tâche');
    const mine = task.assigneeId === a.own.id;
    if (task.assigneeId && !mine) throw new HttpError(409, 'task_taken', 'Quelqu’un s’en occupe déjà.');
    if (action === 'release' && !mine) throw new HttpError(409, 'task_state', 'Vous ne vous occupez pas de cette tâche.');
    // Chacun ne s'engage que pour soi : aucune route ne permet de désigner quelqu'un d'autre.
    const data = action === 'claim' ? { assigneeId: a.own.id }
      : action === 'release' ? { assigneeId: null, doneAt: null }
        : action === 'done' ? { assigneeId: a.own.id, doneAt: task.doneAt ?? new Date() } : { doneAt: null };
    await tx.togetherOutingTask.update({ where: { id: task.id }, data });
  });
  res.status(204).end();
}));

groupLifeRouter.delete('/groups/:id/outings/:outingId/tasks/:taskId', ah(async (req, res) => {
  await serial(async (tx) => {
    const { a, outing } = await outingAccess(tx, req, false);
    const removed = await tx.togetherOutingTask.deleteMany({ where: { id: id(req, 'taskId'), outingId: outing.id, ...(a.isOwner ? {} : { creatorId: a.own.id }) } });
    if (!removed.count) throw notFound('Tâche');
  });
  res.status(204).end();
}));

groupLifeRouter.put('/groups/:id/outings/:outingId/ride', ah(async (req, res) => {
  const { note, ...body } = rideSchema.parse(req.body);
  await serial(async (tx) => {
    const { a, outing } = await outingAccess(tx, req);
    const key = { outingId: outing.id, memberId: a.own.id };
    const previous = await tx.togetherRide.findUnique({ where: { outingId_memberId: key }, include: { requests: { where: { state: { not: 'DECLINED' } } } } });
    // Les personnes déjà engagées ont donné leur accord sur le trajet d'origine.
    if (previous?.requests.length && (previous.kind !== body.kind || previous.location !== body.location)) {
      throw new HttpError(409, 'ride_in_use', 'Des personnes ont déjà répondu à ce trajet. Retirez-le avant d’en proposer un autre.');
    }
    if (previous && previous.requests.filter((r) => r.state === 'ACCEPTED').length > body.seats) {
      throw new HttpError(409, 'ride_full', 'Vous avez déjà accepté davantage de personnes.');
    }
    const data = { ...body, note: note || null };
    await tx.togetherRide.upsert({ where: { outingId_memberId: key }, create: { ...key, groupId: a.group.id, ...data }, update: data });
  });
  res.status(204).end();
}));

groupLifeRouter.delete('/groups/:id/outings/:outingId/ride', ah(async (req, res) => {
  await serial(async (tx) => {
    const { a, outing } = await outingAccess(tx, req, false);
    const removed = await tx.togetherRide.deleteMany({ where: { outingId: outing.id, memberId: a.own.id } });
    if (!removed.count) throw notFound('Trajet');
  });
  res.status(204).end();
}));

async function rideAccess(tx: Tx, req: Request) {
  const { a, outing } = await outingAccess(tx, req);
  const ride = await tx.togetherRide.findFirst({ where: { id: id(req, 'rideId'), outingId: outing.id }, include: { requests: true } });
  if (!ride) throw notFound('Trajet');
  return { a, ride, accepted: ride.requests.filter((r) => r.state === 'ACCEPTED').length };
}

groupLifeRouter.post('/groups/:id/outings/:outingId/rides/:rideId/request', ah(async (req, res) => {
  await serial(async (tx) => {
    const { a, ride, accepted } = await rideAccess(tx, req);
    if (ride.memberId === a.own.id) throw new HttpError(409, 'ride_own', 'C’est votre propre trajet.');
    if (ride.requests.some((r) => r.memberId === a.own.id)) return; // Une réponse existe déjà (y compris un refus).
    if (accepted >= ride.seats) throw new HttpError(409, 'ride_full', 'Il n’y a plus de place sur ce trajet.');
    await tx.togetherRideRequest.create({ data: { rideId: ride.id, memberId: a.own.id } });
  });
  res.status(204).end();
}));

groupLifeRouter.delete('/groups/:id/outings/:outingId/rides/:rideId/request', ah(async (req, res) => {
  await serial(async (tx) => {
    const { a, ride } = await rideAccess(tx, req);
    // Un refus reste enregistré : il ne peut pas être contourné par des demandes répétées.
    const removed = await tx.togetherRideRequest.deleteMany({ where: { rideId: ride.id, memberId: a.own.id, state: { not: 'DECLINED' } } });
    if (!removed.count) throw notFound('Demande');
  });
  res.status(204).end();
}));

groupLifeRouter.put('/groups/:id/outings/:outingId/rides/:rideId/requests/:requestId', ah(async (req, res) => {
  const { accept } = rideAnswerSchema.parse(req.body);
  await serial(async (tx) => {
    const { a, ride, accepted } = await rideAccess(tx, req);
    const request = ride.requests.find((r) => r.id === id(req, 'requestId'));
    if (ride.memberId !== a.own.id || !request) throw notFound('Demande');
    const state = accept ? 'ACCEPTED' as const : 'DECLINED' as const;
    if (request.state === state) return;
    if (accept && accepted >= ride.seats) throw new HttpError(409, 'ride_full', 'Il n’y a plus de place sur ce trajet.');
    await tx.togetherRideRequest.update({ where: { id: request.id }, data: { state } });
  });
  res.status(204).end();
}));

// ── Partage choisi, pour un seul groupe ──
groupLifeRouter.put('/groups/:id/sharing', ah(async (req, res) => {
  const { items } = sharingSchema.parse(req.body);
  await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    await tx.togetherShareItem.deleteMany({ where: { memberId: a.own.id } });
    await tx.togetherShareItem.createMany({ data: items.map((i) => ({ ...i, memberId: a.own.id })) });
  });
  res.status(204).end();
}));

groupLifeRouter.delete('/groups/:id/sharing', ah(async (req, res) => {
  await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    await tx.togetherShareItem.deleteMany({ where: { memberId: a.own.id } });
  });
  res.status(204).end();
}));

// ── Notifications : préférences et activité ──
const DEFAULT_PREFS = {
  messages: true, groupMessages: true, invitations: true, outings: true, polls: true, showDetails: false, quietStart: null as string | null, quietEnd: null as string | null,
};
export async function notificationPrefs(tx: Tx, profileId: string) {
  const row = await tx.togetherNotificationPrefs.findUnique({ where: { profileId } });
  if (!row) return DEFAULT_PREFS;
  const { profileId: _omit, ...prefs } = row;
  return prefs;
}

groupLifeRouter.get('/notifications', ah(async (req, res) => {
  res.json(await snapshot(async (tx) => notificationPrefs(tx, (await member(tx, uid(req))).id)));
}));

groupLifeRouter.put('/notifications', ah(async (req, res) => {
  const data = notificationPrefsSchema.parse(req.body);
  res.json(await serial(async (tx) => {
    const { id: profileId } = await member(tx, uid(req));
    await tx.togetherNotificationPrefs.upsert({ where: { profileId }, create: { profileId, ...data }, update: data });
    return notificationPrefs(tx, profileId);
  }));
}));

export async function togetherPrefsExport(userId: string) {
  return snapshot(async (tx) => {
    const me = await tx.togetherProfile.findUnique({ where: { userId }, select: { id: true } });
    return me ? notificationPrefs(tx, me.id) : null;
  });
}

type Activity = { key: string; kind: string; title: string; count: number; at: Date; connectionId?: string; groupId?: string; outingId?: string };

/** Ce qui attend la personne, selon ses préférences. Aucun extrait de message n'est renvoyé. */
groupLifeRouter.get('/activity', ah(async (req, res) => {
  res.json(await snapshot(async (tx) => {
    const me = await member(tx, uid(req));
    const [prefs, excluded] = [await notificationPrefs(tx, me.id), await blockedUsers(tx, me.userId)];
    const items: Activity[] = [];
    const links = await tx.togetherConnection.findMany({
      where: participant(me.id),
      select: { id: true, lowId: true, requestedBy: true, acceptedAt: true, createdAt: true, low: { select: { alias: true, userId: true } }, high: { select: { alias: true, userId: true } } },
    });
    const unread = await unreadByConnection(tx, me.id);
    for (const l of links) {
      const other = l.lowId === me.id ? l.high : l.low;
      if (excluded.includes(other.userId)) continue;
      const u = unread.get(l.id);
      if (prefs.messages && u) items.push({ key: `message:${l.id}`, kind: 'MESSAGE', title: other.alias, count: u.count, at: u.at, connectionId: l.id });
      if (prefs.invitations && !l.acceptedAt && l.requestedBy !== me.id) items.push({ key: `contact:${l.id}`, kind: 'CONTACT_INVITE', title: other.alias, count: 1, at: l.createdAt, connectionId: l.id });
    }
    const memberships = await tx.togetherGroupMember.findMany({
      where: { profileId: me.id, group: { members: { none: { joinedAt: { not: null }, profile: { userId: { in: excluded } } } } } },
      select: { id: true, joinedAt: true, muted: true, createdAt: true, group: { select: { id: true, name: true } } },
    });
    const groupUnread = await unreadByGroup(tx, me.id);
    for (const m of memberships) {
      const base = { groupId: m.group.id, title: m.group.name };
      if (!m.joinedAt) {
        if (prefs.invitations) items.push({ ...base, key: `group:${m.id}`, kind: 'GROUP_INVITE', count: 1, at: m.createdAt });
        continue;
      }
      if (m.muted) continue;
      const u = groupUnread.get(m.group.id);
      if (prefs.groupMessages && u) items.push({ ...base, key: `group-message:${m.group.id}`, kind: 'GROUP_MESSAGE', count: u.count, at: u.at });
    }
    const active = memberships.filter((m) => m.joinedAt && !m.muted);
    const memberIds = active.map((m) => m.id);
    const groupIds = active.map((m) => m.group.id);
    const groupName = (g: string) => active.find((m) => m.group.id === g)!.group.name;
    const upcoming = { cancelledAt: null, startAt: { gt: new Date() } };
    if (prefs.outings && groupIds.length) {
      const [outings, requests] = await Promise.all([
        tx.togetherGroupOuting.findMany({
          where: { groupId: { in: groupIds }, ...upcoming, rsvps: { none: { memberId: { in: memberIds } } } }, select: { id: true, groupId: true, title: true, createdAt: true },
        }),
        tx.togetherRideRequest.findMany({
          where: { state: 'PENDING', ride: { memberId: { in: memberIds }, outing: upcoming } }, select: { id: true, createdAt: true, ride: { select: { groupId: true, outingId: true } } },
        }),
      ]);
      for (const o of outings) items.push({ key: `outing:${o.id}`, kind: 'OUTING', title: o.title, count: 1, at: o.createdAt, groupId: o.groupId, outingId: o.id });
      for (const r of requests) items.push({ key: `ride:${r.id}`, kind: 'RIDE_REQUEST', title: groupName(r.ride.groupId), count: 1, at: r.createdAt, groupId: r.ride.groupId, outingId: r.ride.outingId });
    }
    if (prefs.polls && groupIds.length) {
      const polls = await tx.togetherPoll.findMany({
        where: { groupId: { in: groupIds }, closedAt: null, options: { none: { votes: { some: { memberId: { in: memberIds } } } } } },
        select: { id: true, groupId: true, title: true, createdAt: true },
      });
      for (const p of polls) items.push({ key: `poll:${p.id}`, kind: 'POLL', title: p.title, count: 1, at: p.createdAt, groupId: p.groupId });
    }
    items.sort((a, b) => b.at.getTime() - a.at.getTime() || a.key.localeCompare(b.key));
    const unreadMessages = items.filter((i) => i.kind === 'MESSAGE' || i.kind === 'GROUP_MESSAGE').reduce((n, i) => n + i.count, 0);
    return { items, unreadMessages, prefs };
  }));
}));

/** Contenus V4 d'un groupe pour l'export : ce que la personne peut lire, sans identifiant de compte. */
export async function groupLifeExport(tx: Tx, a: GroupAccess) {
  const messages = await tx.togetherGroupMessage.findMany({ where: visibleMessages(a), orderBy: threadOrder, select: groupMessageSelect });
  const polls = await tx.togetherPoll.findMany({ where: { groupId: a.group.id }, orderBy: threadOrder, select: pollSelect });
  const outings = await tx.togetherGroupOuting.findMany({ where: { groupId: a.group.id }, select: { id: true } });
  const organisations = [];
  for (const o of outings) organisations.push({ outingId: o.id, ...(await organisation(tx, a, o.id)) });
  return { messages: messages.map((m) => groupMessageDto(m, a)), polls: polls.map((p) => pollDto(p, a)), organisation: organisations };
}
