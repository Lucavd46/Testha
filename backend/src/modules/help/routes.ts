import { Router, type Request } from 'express';
import { z } from 'zod';
import { HelpMode, RecurrenceFreq } from '@prisma/client';
import { prisma, type Tx } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import { addLocalDays, LOCAL_DATE_RE, localDateStr } from '../../lib/tz';
import { overlaps } from '../calendar/conflicts';
import { assertOwnHelper } from '../calendar/routes';
import { getFullProfile } from '../profile/service';
import { assertNeedsConsent } from '../profile/consent';
import { notifyProfile } from '../push/service';
import { member, serial, snapshot } from '../together/core';
import { loadAgendaItems } from '../life/agenda';
import { needInclude } from './coverage';
import { answerAsk, askDto, changeDay, checkAsk, coverageOf, decide, lockNeed, needDto, ownNeed, receivedAsk, receivedDto, receivedInclude, revoke, sendAsk } from './service';

const id = (req: Request, name = 'id') => z.string().uuid().parse(req.params[name]);
const localDate = z.string().regex(LOCAL_DATE_RE, 'Date au format AAAA-MM-JJ');
const time = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'Heure au format HH:MM');
const when = z.string().datetime({ offset: true });
const tzOf = async (userId: string) => (await getFullProfile(userId)).timeZone;

// ── Schémas ──
const minutes = (t: string) => Number(t.slice(0, 2)) * 60 + Number(t.slice(3));
export const helpNeedSchema = z.object({
  clientId: z.string().uuid(),
  mode: z.nativeEnum(HelpMode),
  title: z.string().trim().max(120).nullable().default(null).transform((t) => t || null),
  note: z.string().trim().max(500).nullable().default(null).transform((t) => t || null),
  helperId: z.string().uuid().nullable().default(null),
  planId: z.string().uuid().nullable().default(null),
  freq: z.nativeEnum(RecurrenceFreq).nullable().default(null),
  interval: z.number().int().min(1).max(12).default(1),
  byWeekday: z.array(z.number().int().min(0).max(6)).max(7).default([]),
  byMonthDay: z.number().int().min(1).max(31).nullable().default(null),
  startsOn: localDate,
  endsOn: localDate.nullable().default(null),
  windowStart: time,
  windowEnd: time,
  durationMinutes: z.number().int().min(5).max(12 * 60),
}).strict()
  .refine((n) => n.freq !== 'WEEKLY' || n.byWeekday.length > 0, { message: 'Choisissez au moins un jour', path: ['byWeekday'] })
  .refine((n) => !n.endsOn || n.endsOn >= n.startsOn, { message: 'La fin doit être après le début', path: ['endsOn'] })
  .refine((n) => {
    const span = minutes(n.windowEnd) - minutes(n.windowStart);
    return (span <= 0 ? span + 1440 : span) >= n.durationMinutes;
  }, { message: 'La durée ne tient pas dans la plage horaire', path: ['durationMinutes'] })
  .refine((n) => n.mode !== 'NOTED' || !!n.helperId, { message: 'Choisissez la personne avec qui c’est convenu', path: ['helperId'] })
  .refine((n) => !n.freq || !n.planId, { message: 'Une série ne se rattache pas à une sortie', path: ['planId'] });

export const helpDaySchema = z.discriminatedUnion('kind', [
  z.object({ kind: z.literal('SKIP') }).strict(),
  /** `agreed` : pour une aide notée, le nouvel horaire est déjà convenu avec la personne. */
  z.object({ kind: z.literal('MOVE'), startAt: z.coerce.date(), agreed: z.boolean().default(false), replyBy: z.coerce.date().optional() }).strict(),
  z.object({ kind: z.literal('COVER'), helperId: z.string().uuid() }).strict(),
  z.object({ kind: z.literal('UNCOVER') }).strict(),
]);
export const helpAskSchema = z.object({ needId: z.string().uuid(), connectionId: z.string().uuid(), date: localDate.nullable().optional(), replyBy: when.optional() }).strict();
export const helpAnswerSchema = z.discriminatedUnion('answer', [
  z.object({ answer: z.literal('ACCEPT'), startAt: when.optional(), startTime: time.optional() }).strict(),
  z.object({ answer: z.literal('PROPOSE'), startAt: when.optional(), startTime: time.optional() }).strict(),
  z.object({ answer: z.literal('DECLINE') }).strict(),
  z.object({ answer: z.literal('QUIT'), date: localDate.optional() }).strict(),
]);
export const helpDecisionSchema = z.object({ accept: z.boolean() }).strict();

// ── La personne aidée : ses besoins, sous /life/help ──
export const helpNeedsRouter = Router();
helpNeedsRouter.use((_req, res, next) => { res.set('Cache-Control', 'no-store'); next(); });

helpNeedsRouter.get('/', ah(async (req, res) => {
  const userId = uid(req);
  const tz = await tzOf(userId);
  const now = new Date();
  const rows = await prisma.helpNeed.findMany({ where: { userId }, include: needInclude, orderBy: { createdAt: 'asc' } });
  const items = rows.map((n) => needDto(n, tz, now));
  items.sort((a, b) => Number(a.past) - Number(b.past) || (a.slots[0]?.startAt.getTime() ?? Infinity) - (b.slots[0]?.startAt.getTime() ?? Infinity));
  res.json({ timeZone: tz, items, coverage: coverageOf(rows, tz, now) });
}));

helpNeedsRouter.get('/:id', ah(async (req, res) => {
  const userId = uid(req);
  const tz = await tzOf(userId);
  const n = await ownNeed(prisma, userId, id(req));
  res.json({ timeZone: tz, ...needDto(n, tz, new Date()) });
  // Les réponses affichées ne sont plus une nouveauté.
  await prisma.helpAsk.updateMany({ where: { needId: n.id, id: { in: n.asks.map((a) => a.id) }, answeredAt: { not: null } }, data: { ownerSeenAt: new Date() } });
}));

type NeedInput = z.infer<typeof helpNeedSchema>;
async function checkNeed(tx: Tx, userId: string, body: NeedInput, tz: string) {
  await assertOwnHelper(userId, body.helperId);
  if (body.planId && !(await tx.plan.count({ where: { id: body.planId, userId, status: { not: 'CANCELLED' } } }))) throw notFound('Plan');
  if (!body.freq && body.startsOn < localDateStr(new Date(), tz)) throw new HttpError(400, 'help_past', 'Choisissez une date à venir.');
}

helpNeedsRouter.post('/', ah(async (req, res) => {
  const body = helpNeedSchema.parse(req.body);
  const userId = uid(req);
  const tz = await tzOf(userId);
  await assertNeedsConsent(userId);
  const { created, need } = await serial(async (tx) => {
    const previous = await tx.helpNeed.findUnique({ where: { userId_clientId: { userId, clientId: body.clientId } }, include: needInclude });
    if (previous) return { created: false, need: previous };
    await checkNeed(tx, userId, body, tz);
    if ((await tx.helpNeed.count({ where: { userId } })) >= 60) throw new HttpError(409, 'help_limit', 'Limite de 60 besoins d’aide atteinte. Supprimez ceux qui sont passés.');
    return { created: true, need: await tx.helpNeed.create({ data: { ...body, userId, helperId: body.mode === 'NOTED' ? body.helperId : null }, include: needInclude }) };
  });
  res.status(created ? 201 : 200).json({ timeZone: tz, ...needDto(need, tz, new Date()) });
}));

/** Horaire ou tâche modifiés : un accord donné pour l'ancienne demande ne vaut plus, chacun doit répondre de nouveau. */
helpNeedsRouter.put('/:id', ah(async (req, res) => {
  const body = helpNeedSchema.parse(req.body);
  const userId = uid(req);
  const tz = await tzOf(userId);
  const now = new Date();
  await assertNeedsConsent(userId);
  const { told, need } = await serial(async (tx) => {
    await lockNeed(tx, id(req));
    const n = await ownNeed(tx, userId, id(req));
    const { clientId: _c, ...data } = body;
    const keys = ['freq', 'interval', 'byMonthDay', 'startsOn', 'endsOn', 'windowStart', 'windowEnd', 'durationMinutes'] as const;
    const schedule = keys.some((k) => body[k] !== n[k]) || [...body.byWeekday].sort().join() !== [...n.byWeekday].sort().join();
    if (schedule) await checkNeed(tx, userId, body, tz);
    else await assertOwnHelper(userId, body.helperId);
    if (schedule) await tx.helpDay.deleteMany({ where: { needId: n.id } });
    await tx.helpNeed.update({ where: { id: n.id }, data: { ...data, helperId: body.mode === 'NOTED' ? body.helperId : null } });
    const again: string[] = [];
    if (schedule || body.title !== n.title) {
      await tx.helpAsk.deleteMany({ where: { needId: n.id } });
      // Nouvel horaire : les demandes d'une seule date n'ont plus d'objet, celles de la série repartent.
      const live = n.asks.filter((a) => ['PENDING', 'PROPOSED', 'ACCEPTED'].includes(a.state) && !(schedule && n.freq && a.date));
      for (const a of live) {
        try {
          await sendAsk(tx, userId, { needId: n.id, connectionId: a.connectionId, date: schedule || !n.freq ? null : a.date }, tz, now);
          again.push(a.profileId);
        } catch (e) {
          // Date passée ou contact retiré : cette demande-là s'arrête, le reste de la modification tient.
          if (!(e instanceof HttpError)) throw e;
        }
      }
    }
    return { told: again, need: await ownNeed(tx, userId, n.id) };
  });
  res.json({ timeZone: tz, ...needDto(need, tz, now) });
  told.forEach((p) => notifyProfile(userId, p));
}));

helpNeedsRouter.delete('/:id', ah(async (req, res) => {
  const r = await prisma.helpNeed.deleteMany({ where: { id: id(req), userId: uid(req) } });
  if (!r.count) throw notFound('Besoin d’aide');
  res.status(204).end();
}));

const dayRoute = (read: (req: Request) => Parameters<typeof changeDay>[4]) => ah(async (req, res) => {
  const userId = uid(req);
  const body = read(req);
  const date = localDate.parse(req.params.date);
  const tz = await tzOf(userId);
  const now = new Date();
  const { told, need } = await serial(async (tx) => ({ told: await changeDay(tx, userId, id(req), date, body, tz, now), need: await ownNeed(tx, userId, id(req)) }));
  res.json({ timeZone: tz, ...needDto(need, tz, now) });
  told.forEach((p) => notifyProfile(userId, p));
});
helpNeedsRouter.put('/:id/days/:date', dayRoute((req) => helpDaySchema.parse(req.body)));
helpNeedsRouter.delete('/:id/days/:date', dayRoute(() => null));

// ── Demander et répondre, sous /together/help : mêmes barrières que le reste de Together ──
export const helpAsksRouter = Router();

/** Aperçu : exactement ce que lira la personne, sans rien envoyer. */
helpAsksRouter.post('/asks/preview', ah(async (req, res) => {
  const body = helpAskSchema.parse(req.body);
  const userId = uid(req);
  const tz = await tzOf(userId);
  const now = new Date();
  await assertNeedsConsent(userId);
  res.json(await snapshot(async (tx) => {
    const { need, other, date, replyBy, alias } = await checkAsk(tx, userId, body, tz, now);
    return { to: other.alias, ask: askDto(need, { id: '', date, state: 'PENDING', replyBy, startAt: null, startTime: null }, alias, tz, now) };
  }));
}));

helpAsksRouter.post('/asks', ah(async (req, res) => {
  const body = helpAskSchema.parse(req.body);
  const userId = uid(req);
  const tz = await tzOf(userId);
  await assertNeedsConsent(userId);
  const { created, profileId, id: askId } = await serial((tx) => sendAsk(tx, userId, body, tz, new Date()));
  res.status(created ? 201 : 200).json({ id: askId });
  if (created) notifyProfile(userId, profileId);
}));

helpAsksRouter.post('/asks/:id/decision', ah(async (req, res) => {
  const { accept } = helpDecisionSchema.parse(req.body);
  const userId = uid(req);
  const tz = await tzOf(userId);
  const profileId = await serial((tx) => decide(tx, userId, id(req), accept, tz, new Date()));
  res.status(204).end();
  notifyProfile(userId, profileId);
}));

helpAsksRouter.delete('/asks/:id', ah(async (req, res) => {
  await serial((tx) => revoke(tx, uid(req), id(req)));
  res.status(204).end();
}));

helpAsksRouter.get('/received', ah(async (req, res) => {
  const userId = uid(req);
  const now = new Date();
  res.json(await snapshot(async (tx) => {
    const me = await member(tx, userId);
    const rows = await tx.helpAsk.findMany({ where: { profileId: me.id, state: { in: ['PENDING', 'PROPOSED', 'ACCEPTED', 'TAKEN'] } }, include: receivedInclude, orderBy: { sentAt: 'desc' }, take: 100 });
    const items = [];
    for (const r of rows) {
      const ok = await receivedAsk(tx, userId, r.id).catch((e) => { if (e instanceof HttpError) return null; throw e; });
      const dto = ok && receivedDto(ok, now);
      // Passé, terminé ou pris par quelqu'un d'autre depuis plus d'une semaine : hors de la liste, toujours lisible par son lien.
      if (dto?.slots.some((s) => s.endAt > now) && (dto.state !== 'TAKEN' || r.sentAt.getTime() > now.getTime() - 7 * 86400_000)) items.push(dto);
    }
    items.sort((a, b) => a.slots[0].startAt.getTime() - b.slots[0].startAt.getTime());
    return { items };
  }));
}));

/** Détail, avec ce que j'ai déjà dans mon propre planning à ces heures : calculé pour moi, jamais renvoyé à l'autre personne. */
helpAsksRouter.get('/received/:id', ah(async (req, res) => {
  const userId = uid(req);
  const now = new Date();
  const dto = receivedDto(await snapshot((tx) => receivedAsk(tx, userId, id(req))), now);
  const upcoming = dto.slots.filter((s) => s.endAt > now);
  const clashes: { date: string; title: string; startAt: Date; endAt: Date }[] = [];
  if (upcoming.length) {
    const { items } = await loadAgendaItems(userId, upcoming[0].startAt, addLocalDays(upcoming.at(-1)!.endAt, 1));
    const others = await prisma.helpAsk.findMany({ where: { id: { not: id(req) }, state: 'ACCEPTED', profile: { userId } }, include: receivedInclude });
    const mine = others.flatMap((o) => receivedDto(o, now).slots.map((s) => ({ title: `Aide à ${o.need.user.togetherProfile?.alias ?? 'une autre personne'}`, startAt: s.startAt, endAt: s.endAt })));
    for (const s of upcoming) {
      const hit = [...items.filter((i) => i.kind !== 'prep'), ...mine].find((i) => overlaps(i, s));
      if (hit) clashes.push({ date: s.date, title: hit.title, startAt: hit.startAt, endAt: hit.endAt });
    }
  }
  res.set('Cache-Control', 'no-store').json({ ...dto, clashes });
  await prisma.helpAsk.updateMany({ where: { id: id(req), changedAt: { not: null } }, data: { helperSeenAt: new Date() } });
}));

helpAsksRouter.post('/received/:id/answer', ah(async (req, res) => {
  const body = helpAnswerSchema.parse(req.body);
  const userId = uid(req);
  const now = new Date();
  await serial((tx) => answerAsk(tx, userId, id(req), body, now));
  const a = await prisma.helpAsk.findUnique({ where: { id: id(req) }, include: receivedInclude });
  if (!a) throw notFound('Demande d’aide');
  res.json(receivedDto(a, now));
  if (a.need.user.togetherProfile) notifyProfile(userId, a.need.user.togetherProfile.id);
}));

/** Export du titulaire : ses besoins, et les aides qu'il apporte sans les textes de l'autre personne. */
export async function helpExport(userId: string) {
  const [needs, given] = await Promise.all([
    prisma.helpNeed.findMany({ where: { userId }, include: { days: { omit: { id: true, needId: true } }, asks: { select: { date: true, state: true, replyBy: true, startTime: true, startAt: true, sentAt: true, answeredAt: true, profile: { select: { alias: true } } } } }, omit: { userId: true, clientId: true } }),
    prisma.helpAsk.findMany({ where: { profile: { userId } }, select: { date: true, state: true, startTime: true, startAt: true, sentAt: true, answeredAt: true, need: { select: { user: { select: { togetherProfile: { select: { alias: true } } } } } } } }),
  ]);
  return { needs, given: given.map(({ need, ...g }) => ({ ...g, to: need.user.togetherProfile?.alias ?? null })) };
}
