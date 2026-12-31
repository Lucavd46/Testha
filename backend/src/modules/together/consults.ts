// F17 : « Quand est-ce qu'on peut tous sortir ? ». Chacun donne ses plages libres ; le groupe ne lit que les créneaux communs.
// Aucun nom d'événement, aucun domicile, aucune raison : le schéma strict les refuse, et les plages ne sont relues que par leur auteur.
import { Router, type Request } from 'express';
import { z } from 'zod';
import { Prisma } from '@prisma/client';
import { type Tx } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import { addLocalDays, DEFAULT_TZ, daysBetween, fromLocalDateStr, isoInZone, LOCAL_DATE_RE, localDateStr } from '../../lib/tz';
import { notifyGroup } from '../push/service';
import { duplicateConflict, groupAccess, groupUnavailable, groupWrite, serial, snapshot, threadOrder, type GroupAccess } from './core';
import { canManage, lifeLimit, visiblePlace } from './groupLife';
import { checkSlot, compare, spanOf, tradeOff, type CommonSlot, type FreeAnswer, type Guest } from './consultCalc';

export const consultsRouter = Router();
const id = (req: Request, name = 'id') => z.string().uuid().parse(req.params[name]);
const MAX_DAYS = 31, MAX_RANGES = 62;

// ── Schémas ──
const day = z.string().regex(LOCAL_DATE_RE, 'Date invalide').refine((s) => new Date(`${s}T00:00:00Z`).toISOString().startsWith(s), 'Date invalide');
const hm = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'Heure invalide');
const memberIds = z.array(z.string().uuid()).max(50).refine((l) => new Set(l).size === l.length, 'Personne en double');
export const consultSchema = z.object({
  clientId: z.string().uuid(),
  title: z.string().trim().min(3).max(80),
  fromDay: day, toDay: day,
  durationMin: z.number().int().min(30).max(720),
  /** Les personnes facultatives. Les autres sont indispensables. */
  optionalIds: memberIds.default([]),
}).strict().refine((b) => b.toDay >= b.fromDay && daysBetween(b.fromDay, b.toDay) < MAX_DAYS, 'Choisissez une période de 31 jours au plus');
export const consultAnswerSchema = z.object({
  /** Ne vient pas. Aucun motif n'est accepté : un non se suffit. */
  declined: z.boolean().default(false),
  ranges: z.array(z.object({ date: day, from: hm, to: hm }).strict().refine((r) => r.from !== r.to, 'Le début et la fin sont identiques')).max(MAX_RANGES).default([]),
  /** Trajet le plus long accepté, retiré avant et après mes plages. Nul : non précisé. */
  travelMin: z.number().int().min(0).max(240).nullable().default(null),
  /** Dates auxquelles ma réponse s'applique. En dehors, elle reste attendue. */
  validFrom: day.optional(), validTo: day.optional(),
}).strict().refine((b) => (b.declined ? !b.ranges.length && b.travelMin === null : !!b.ranges.length), 'Indiquez au moins une plage, ou dites que vous ne venez pas')
  .refine((b) => !b.validFrom || !b.validTo || b.validFrom <= b.validTo, 'La fin doit suivre le début');
export const consultGuestsSchema = z.object({ optionalIds: memberIds }).strict();
export const consultConfirmSchema = z.object({
  startAt: z.string().datetime({ offset: true }),
  /** Nombre de oui lu à l'écran : s'il a baissé depuis, rien n'est créé. */
  yes: z.number().int().min(0),
  label: z.string().trim().max(120).default(''),
  placeId: z.string().uuid().optional(),
  meetingPoint: z.string().trim().max(120).optional(),
}).strict().refine((b) => !!b.label || !!b.placeId, 'Indiquez un lieu');

// ── Lecture ──
const consultSelect = {
  id: true, title: true, status: true, creatorId: true, fromDay: true, toDay: true, timeZone: true, durationMin: true, optionalIds: true, outingId: true, createdAt: true,
  answers: { select: { memberId: true, declined: true, content: true } },
} satisfies Prisma.TogetherConsultSelect;
type ConsultRow = Prisma.TogetherConsultGetPayload<{ select: typeof consultSelect }>;

/** Membres arrivés, hors lecteurs. Une personne retirée du groupe n'a plus de réponse : le calcul suit aussitôt. */
function guestsOf(c: ConsultRow, a: GroupAccess): Guest[] {
  return a.group.members.filter((m) => m.joinedAt && m.role !== 'READER').map((m) => {
    const x = c.answers.find((r) => r.memberId === m.id);
    return { id: m.id, required: !c.optionalIds.includes(m.id), declined: x?.declined ?? false, answer: x && !x.declined ? (x.content as unknown as FreeAnswer) : null };
  });
}
const over = (c: Pick<ConsultRow, 'toDay' | 'timeZone'>, now: Date) => addLocalDays(fromLocalDateStr(c.toDay, c.timeZone), 1, c.timeZone) <= now;
/** Heures écrites dans le fuseau de la personne qui lit : le même que celui de ses propres plages, quel que soit le réglage du téléphone. */
const slotDto = (s: CommonSlot, tz: string) => ({ startAt: isoInZone(s.startAt.toISOString(), tz), endAt: isoInZone(s.endAt.toISOString(), tz), until: isoInZone(s.until.toISOString(), tz), kind: s.kind, yes: s.yes, total: s.total, tradeOff: tradeOff(s), canConfirm: s.kind === 'ALL' || s.kind === 'REQUIRED' });

function consultDto(c: ConsultRow, a: GroupAccess, myTimeZone: string, now = new Date()) {
  const guests = guestsOf(c, a);
  const manage = canManage(a, c);
  const open = c.status === 'OPEN' && !over(c, now);
  const mine = c.answers.find((x) => x.memberId === a.own.id);
  const content = mine?.content as unknown as FreeAnswer | null | undefined;
  const author = c.creatorId === a.own.id ? undefined : a.group.members.find((m) => m.id === c.creatorId && m.joinedAt)?.profile;
  const { state, waiting, proposals } = compare(guests, c, now);
  return {
    id: c.id, title: c.title, status: c.status === 'OPEN' && !open ? 'OVER' : c.status, createdAt: c.createdAt,
    fromDay: c.fromDay, toDay: c.toDay, myTimeZone, durationMin: c.durationMin,
    author: author ? { id: author.id, alias: author.alias } : null,
    canManage: manage, canAnswer: open && a.own.role !== 'READER',
    required: !c.optionalIds.includes(a.own.id),
    people: guests.length, waiting, declined: guests.filter((g) => g.declined).length,
    // Une fois terminée, les réponses sont effacées : il n'y a plus rien à comparer.
    state: open ? state : null, proposals: open ? proposals.map((s) => slotDto(s, myTimeZone)) : [],
    mine: !mine ? null : { declined: mine.declined, ranges: content?.ranges ?? [], travelMin: content?.travelMin ?? null, validFrom: content?.validFrom ?? c.fromDay, validTo: content?.validTo ?? c.toDay },
    // Qui a répondu, pour relancer ou rendre facultatif. Jamais les plages, ni la limite de trajet.
    guests: !manage ? null : guests.map((g) => ({ memberId: g.id, alias: a.group.members.find((m) => m.id === g.id)!.profile.alias, me: g.id === a.own.id, required: g.required, state: g.declined ? 'DECLINED' : g.answer ? 'ANSWERED' : 'WAITING' })),
    outingId: c.outingId,
  };
}
export async function consultsOf(tx: Tx, a: GroupAccess) {
  const rows = await tx.togetherConsult.findMany({ where: { groupId: a.group.id }, orderBy: threadOrder, select: consultSelect });
  const zone = rows.length ? await zoneOf(tx, a.me.userId) : DEFAULT_TZ;
  return rows.map((c) => consultDto(c, a, zone));
}
async function consultIn(tx: Tx, a: GroupAccess, req: Request) {
  const c = await tx.togetherConsult.findFirst({ where: { id: id(req, 'consultId'), groupId: a.group.id }, select: consultSelect });
  if (!c) throw notFound('Consultation');
  return c;
}
const closed = () => new HttpError(409, 'consult_closed', 'Cette consultation est terminée.');
async function openConsult(tx: Tx, req: Request) {
  const a = await groupWrite(tx, uid(req), id(req));
  const c = await consultIn(tx, a, req);
  if (c.status !== 'OPEN' || over(c, new Date())) throw closed();
  return { a, c };
}
/** Facultatifs : seulement des membres présents. */
function checkOptional(a: GroupAccess, ids: string[]) {
  if (ids.some((x) => !a.group.members.some((m) => m.id === x && m.joinedAt))) throw notFound('Membre');
  return ids;
}

consultsRouter.get('/groups/:id/consults', ah(async (req, res) => {
  res.json(await snapshot(async (tx) => ({ items: await consultsOf(tx, await groupAccess(tx, uid(req), id(req))) })));
}));
consultsRouter.get('/groups/:id/consults/:consultId', ah(async (req, res) => {
  res.json(await snapshot(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    return { ...consultDto(await consultIn(tx, a, req), a, await zoneOf(tx, uid(req))), groupName: a.group.name };
  }));
}));

// ── Demander ──
consultsRouter.post('/groups/:id/consults', ah(async (req, res) => {
  const body = consultSchema.parse(req.body);
  const { created, ...data } = await serial(async (tx) => {
    const a = await groupWrite(tx, uid(req), id(req));
    if (!a.isOwner && !a.group.membersCanPropose) throw groupUnavailable();
    const key = { groupId: a.group.id, clientId: body.clientId };
    const previous = await tx.togetherConsult.findUnique({ where: { groupId_clientId: key }, select: consultSelect });
    if (previous) {
      if (previous.creatorId !== a.own.id || previous.title !== body.title || previous.fromDay !== body.fromDay || previous.toDay !== body.toDay || previous.durationMin !== body.durationMin) throw duplicateConflict();
      return { id: previous.id, created: false };
    }
    const timeZone = await zoneOf(tx, uid(req));
    const today = localDateStr(new Date(), timeZone);
    if (body.toDay < today || daysBetween(today, body.toDay) > 366) throw new HttpError(400, 'invalid_outing_date', 'Choisissez des dates futures dans les douze prochains mois.');
    if ((await tx.togetherConsult.count({ where: { groupId: a.group.id } })) >= 50) throw lifeLimit('50 consultations par groupe');
    const { title, fromDay, toDay, durationMin } = body;
    return { ...(await tx.togetherConsult.create({ data: { ...key, creatorId: a.own.id, title, fromDay, toDay, durationMin, timeZone, optionalIds: checkOptional(a, body.optionalIds) }, select: { id: true } })), created: true };
  });
  res.status(created ? 201 : 200).json(data);
  if (created) notifyGroup(uid(req), id(req));
}));
const zoneOf = async (tx: Tx, userId: string) => (await tx.profile.findUnique({ where: { userId }, select: { timeZone: true } }))?.timeZone ?? DEFAULT_TZ;

// ── Répondre pour soi ──
consultsRouter.put('/groups/:id/consults/:consultId/answer', ah(async (req, res) => {
  const { declined, ...body } = consultAnswerSchema.parse(req.body);
  await serial(async (tx) => {
    const { a, c } = await openConsult(tx, req);
    const timeZone = await zoneOf(tx, uid(req));
    const validFrom = body.validFrom ?? c.fromDay, validTo = body.validTo ?? c.toDay;
    if (validFrom < c.fromDay || validTo > c.toDay || body.ranges.some((r) => r.date < validFrom || r.date > validTo)) throw new HttpError(400, 'range_outside', 'Une plage est en dehors des dates choisies.');
    // La nuit du passage à l'heure d'été, une plage peut ne durer aucune minute.
    if (body.ranges.some((r) => { const [s, e] = spanOf(r, timeZone); return e <= s; })) throw new HttpError(400, 'range_empty', 'Cette plage n’existe pas à cause du changement d’heure. Choisissez une autre fin.');
    const key = { consultId: c.id, memberId: a.own.id };
    const data = { declined, content: declined ? Prisma.DbNull : { ...body, validFrom, validTo, timeZone } satisfies FreeAnswer as unknown as Prisma.InputJsonValue };
    await tx.togetherConsultAnswer.upsert({ where: { consultId_memberId: key }, create: { ...key, groupId: a.group.id, ...data }, update: data });
  });
  res.status(204).end();
}));
consultsRouter.delete('/groups/:id/consults/:consultId/answer', ah(async (req, res) => {
  await serial(async (tx) => {
    const { a, c } = await openConsult(tx, req);
    await tx.togetherConsultAnswer.deleteMany({ where: { consultId: c.id, memberId: a.own.id } });
  });
  res.status(204).end();
}));

// ── Décider ──
consultsRouter.put('/groups/:id/consults/:consultId/guests', ah(async (req, res) => {
  const { optionalIds } = consultGuestsSchema.parse(req.body);
  await serial(async (tx) => {
    const { a, c } = await openConsult(tx, req);
    if (!canManage(a, c)) throw groupUnavailable();
    await tx.togetherConsult.update({ where: { id: c.id }, data: { optionalIds: checkOptional(a, optionalIds) } });
  });
  res.status(204).end();
}));

const changed = (text: string) => new HttpError(409, 'slot_changed', `${text} Regardez les créneaux à jour, ou lancez une nouvelle consultation.`);
consultsRouter.post('/groups/:id/consults/:consultId/confirm', ah(async (req, res) => {
  const body = consultConfirmSchema.parse(req.body);
  const { created, ...data } = await serial(async (tx) => {
    const a = await groupWrite(tx, uid(req), id(req));
    const c = await consultIn(tx, a, req);
    if (!canManage(a, c)) throw groupUnavailable();
    const startAt = new Date(body.startAt);
    if (c.status === 'CHOSEN' && c.outingId) {
      const outing = await tx.togetherGroupOuting.findUnique({ where: { id: c.outingId }, select: { startAt: true } });
      if (outing?.startAt.getTime() === startAt.getTime()) return { outingId: c.outingId, created: false };
    }
    if (c.status !== 'OPEN') throw closed();
    if (startAt <= new Date()) throw changed('Ce créneau est passé.');
    // Les réponses sont relues ici, dans la même transaction : une réponse retirée entre-temps empêche la création.
    const slot = checkSlot(guestsOf(c, a), startAt, c);
    if (slot.kind === 'PARTIAL') throw changed('Ce créneau ne convient plus à une personne indispensable.');
    if (slot.kind === 'WAITING') throw new HttpError(409, 'answers_missing', 'Il manque la réponse d’une personne indispensable. Attendez-la, ou rendez sa présence facultative.');
    if (slot.yes < body.yes) throw changed('Moins de personnes peuvent venir que tout à l’heure.');
    if (body.placeId) await visiblePlace(tx, body.placeId);
    const location = body.placeId ? (await tx.place.findUniqueOrThrow({ where: { id: body.placeId }, select: { name: true } })).name.slice(0, 120) : body.label;
    if ((await tx.togetherGroupOuting.count({ where: { groupId: a.group.id } })) >= 100) throw lifeLimit('100 sorties par groupe');
    const outing = await tx.togetherGroupOuting.create({ data: { groupId: a.group.id, clientId: c.id, creatorId: a.own.id, title: c.title, location, startAt, placeId: body.placeId ?? null, meetingPoint: body.meetingPoint || null }, select: { id: true } });
    await tx.togetherConsult.update({ where: { id: c.id }, data: { status: 'CHOSEN', outingId: outing.id } });
    // Les plages ont servi : elles ne sont pas gardées. Être libre n'est pas s'engager, chacun confirme ensuite.
    await tx.togetherConsultAnswer.deleteMany({ where: { consultId: c.id } });
    return { outingId: outing.id, created: true };
  });
  res.status(created ? 201 : 200).json(data);
  if (created) notifyGroup(uid(req), id(req));
}));

consultsRouter.post('/groups/:id/consults/:consultId/cancel', ah(async (req, res) => {
  await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    const c = await consultIn(tx, a, req);
    if (!canManage(a, c)) throw groupUnavailable();
    if (c.status === 'CHOSEN') throw new HttpError(409, 'consult_closed', 'Le créneau est choisi : annulez la sortie elle-même.');
    if (c.status !== 'OPEN') return;
    await tx.togetherConsult.update({ where: { id: c.id }, data: { status: 'CANCELLED' } });
    await tx.togetherConsultAnswer.deleteMany({ where: { consultId: c.id } });
  });
  res.status(204).end();
}));
consultsRouter.delete('/groups/:id/consults/:consultId', ah(async (req, res) => {
  await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    const c = await consultIn(tx, a, req);
    if (!canManage(a, c)) throw groupUnavailable();
    await tx.togetherConsult.delete({ where: { id: c.id } });
  });
  res.status(204).end();
}));

/** Consultations de plus d'un jour après leur période : les plages libres n'ont plus d'usage. */
export const consultsOver = (now: Date): Prisma.TogetherConsultAnswerWhereInput => ({ consult: { toDay: { lt: localDateStr(new Date(now.getTime() - 86400_000), 'Etc/GMT+12') } } });
