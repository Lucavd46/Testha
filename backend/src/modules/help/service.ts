// F16 : besoins d'aide, exceptions, demandes et réponses.
// La personne sollicitée n'administre rien : elle voit une demande, y répond, et ne lit jamais le planning ni le compte.
import { Prisma, type HelpAsk } from '@prisma/client';
import type { Tx } from '../../lib/prisma';
import { HttpError, notFound } from '../../lib/errors';
import { fromLocalDateStr, localDateStr } from '../../lib/tz';
import { overlaps } from '../calendar/conflicts';
import { describeRecurrence } from '../life/recurrence';
import { acceptedFriend } from '../together/core';
import { isLocked } from '../together/safety';
import { askState, datesOf, departureClash, helpTitle, isDateOf, needInclude, SHIFT_DAYS, slotOf, slotsBetween, timeOn, windowOf, type HelpSlot, type NeedRow } from './coverage';

const MIN = 60_000;
const DAY = 86400_000;
/** Semaines montrées à la personne aidée. */
export const HORIZON_DAYS = 35;
export const MAX_OPEN_ASKS = 3;

export const taken = () => new HttpError(409, 'help_taken', 'Quelqu’un d’autre a déjà accepté cette aide. Merci d’avoir répondu : vous n’avez rien à faire.');
export const askGone = () => notFound('Demande d’aide');

export async function ownNeed(tx: Tx, userId: string, id: string) {
  const n = await tx.helpNeed.findFirst({ where: { id, userId }, include: needInclude });
  if (!n) throw notFound('Besoin d’aide');
  return n;
}
/** Une seule écriture à la fois par besoin : deux acceptations simultanées passent l'une après l'autre. */
export const lockNeed = (tx: Tx, id: string) => tx.$queryRaw(Prisma.sql`SELECT "id" FROM "HelpNeed" WHERE "id" = ${id} FOR UPDATE`);

/** Délai par défaut : deux jours, sans dépasser le début de l'aide. */
export const defaultReplyBy = (startAt: Date, now: Date) => new Date(Math.min(now.getTime() + 2 * DAY, startAt.getTime()));

const today = (now: Date, tz: string) => localDateStr(now, tz);
/** Prochaine date à venir, pour situer une série. */
export function nextSlot(n: NeedRow, tz: string, now: Date) {
  return datesOf(n, today(now, tz), 400, tz).map((d) => slotOf(n, d, tz, now)).find((s) => s.state !== 'SKIPPED' && s.startAt > now) ?? null;
}

/**
 * Aides encore prévues pour une sortie annulée. L'application ne les annule pas d'elle-même : quelqu'un s'est peut-être organisé,
 * et la personne peut en avoir besoin quand même. Elle les signale jusqu'à ce que la personne décide.
 */
export async function helpLeft(tx: Tx, userId: string, tz: string, now: Date, planId?: string) {
  const rows = await tx.helpNeed.findMany({ where: { userId, plan: { status: 'CANCELLED', ...(planId && { id: planId }) } }, include: needInclude });
  return rows
    .flatMap((n) => {
      const s = nextSlot(n, tz, now);
      return s ? [{ needId: n.id, title: helpTitle(n), startAt: s.startAt, who: s.who?.name ?? null, waiting: n.asks.some((a) => ['PENDING', 'PROPOSED'].includes(askState(a, now))) }] : [];
    })
    .sort((a, b) => a.startAt.getTime() - b.startAt.getTime());
}

// ── Vue de la personne aidée ──
const slotDto = (s: HelpSlot) => ({ date: s.date, startAt: s.startAt, endAt: s.endAt, from: s.from, to: s.to, moved: s.moved, state: s.state, gap: s.gap, who: s.who && { name: s.who.name, helperId: s.who.helperId, askId: s.who.askId } });

function proposalOf(n: NeedRow, a: HelpAsk, tz: string, now: Date) {
  if (a.state !== 'PROPOSED') return null;
  const date = a.date ?? nextSlot(n, tz, now)?.date;
  if (!date) return null;
  const startAt = a.startAt ?? timeOn(n, date, a.startTime!, tz);
  const original = slotOf(n, date, tz, now);
  const endAt = new Date(startAt.getTime() + (original.endAt.getTime() - original.startAt.getTime()));
  return { startAt, endAt, startTime: a.startTime, originalStartAt: original.startAt, departure: a.date ? departureClash(n, original.startAt, endAt) : null };
}

export function needDto(n: NeedRow, tz: string, now: Date) {
  const from = fromLocalDateStr(today(now, tz), tz);
  const slots = slotsBetween(n, from, new Date(from.getTime() + HORIZON_DAYS * DAY), tz, now);
  // Une aide ponctuelle plus lointaine ou passée reste lisible.
  const shown = slots.length || n.freq ? slots : [slotOf(n, n.startsOn, tz, now)];
  return {
    id: n.id, mode: n.mode, title: n.title, note: n.note,
    helper: n.helper && { id: n.helper.id, name: n.helper.name },
    plan: n.plan && { id: n.plan.id, title: n.plan.title, cancelled: n.plan.status === 'CANCELLED' },
    freq: n.freq, interval: n.interval, byWeekday: n.byWeekday, byMonthDay: n.byMonthDay, startsOn: n.startsOn, endsOn: n.endsOn,
    windowStart: n.windowStart, windowEnd: n.windowEnd, durationMinutes: n.durationMinutes,
    recurrenceLabel: n.freq ? describeRecurrence({ ...n, freq: n.freq }) : null,
    past: !nextSlot(n, tz, now) && !shown.some((s) => s.endAt > now),
    slots: shown.map(slotDto),
    asks: n.asks.map((a) => ({
      id: a.id, name: a.profile.alias, connectionId: a.connectionId, date: a.date, state: askState(a, now), replyBy: a.replyBy, startTime: a.startTime, startAt: a.startAt,
      sentAt: a.sentAt, answeredAt: a.answeredAt, proposal: proposalOf(n, a, tz, now),
    })),
  };
}

/** Trous et chevauchements de la période, tous besoins confondus. */
export function coverageOf(needs: NeedRow[], tz: string, now: Date) {
  const from = now;
  const to = new Date(fromLocalDateStr(today(now, tz), tz).getTime() + HORIZON_DAYS * DAY);
  const all = needs.flatMap((n) => slotsBetween(n, from, to, tz, now).map((s) => ({ n, s }))).filter((x) => x.s.state !== 'SKIPPED').sort((a, b) => a.s.startAt.getTime() - b.s.startAt.getTime());
  const line = ({ n, s }: { n: NeedRow; s: HelpSlot }) => ({ needId: n.id, title: helpTitle(n), ...slotDto(s) });
  const covered = all.filter((x) => x.s.state === 'COVERED');
  const both: { a: ReturnType<typeof line>; b: ReturnType<typeof line> }[] = [];
  covered.forEach((a, i) => covered.slice(i + 1).forEach((b) => { if (overlaps(a.s, b.s)) both.push({ a: line(a), b: line(b) }); }));
  return { to, gaps: all.filter((x) => x.s.state !== 'COVERED').map(line), overlaps: both };
}

// ── Vue de la personne sollicitée ──
/**
 * Exactement ce que lit la personne sollicitée, dans l'aperçu comme dans sa demande : pseudo, tâche, dates, durée, délai.
 * Jamais la note personnelle, la sortie liée, le reste du planning, ni l'existence d'autres demandes.
 */
export function askDto(n: NeedRow, a: Pick<HelpAsk, 'id' | 'date' | 'state' | 'replyBy' | 'startAt' | 'startTime'>, from: string, tz: string, now: Date) {
  const state = askState(a, now);
  const dates = a.date ? [a.date] : datesOf(n, today(now, tz), 120, tz);
  const slots = dates.map((d) => slotOf(n, d, tz, now)).filter((s) => {
    if (a.date) return true;
    if (s.state === 'SKIPPED' || s.endAt <= now) return false;
    return state === 'ACCEPTED' ? s.who?.askId === a.id : !n.days.some((d) => d.date === s.date && d.released) && s.state !== 'COVERED';
  }).slice(0, 8);
  const first = slots[0];
  const w = a.date && first ? { windowStart: null, windowEnd: null } : { windowStart: n.windowStart, windowEnd: n.windowEnd };
  return {
    id: a.id, from, task: n.title, series: !a.date, recurrenceLabel: !a.date && n.freq ? describeRecurrence({ ...n, freq: n.freq }) : null, endsOn: a.date ? null : n.endsOn,
    ...w, durationMinutes: n.durationMinutes, timeZone: tz, replyBy: a.replyBy, state,
    startTime: a.startTime, startAt: a.startAt,
    // Une date annulée par la personne aidée est dite, sans motif.
    cancelled: !!a.date && slots[0]?.state === 'SKIPPED',
    slots: slots.map((s) => ({ date: s.date, startAt: s.startAt, endAt: s.endAt, from: s.from, to: s.to, moved: s.moved })),
  };
}

const ownerSelect = { select: { id: true, togetherProfile: { select: { id: true, alias: true } }, profile: { select: { timeZone: true } } } } as const;
export const receivedInclude = { need: { include: { ...needInclude, user: ownerSelect } } } satisfies Prisma.HelpAskInclude;
export type ReceivedRow = Prisma.HelpAskGetPayload<{ include: typeof receivedInclude }>;

/** Ancien lien, contact retiré, blocage, compte suspendu : même réponse, sans motif. */
export async function receivedAsk(tx: Tx, userId: string, id: string) {
  const a = await tx.helpAsk.findFirst({ where: { id, profile: { userId } }, include: receivedInclude });
  if (!a || !a.need.user.togetherProfile) throw askGone();
  await acceptedFriend(tx, userId, a.connectionId).catch(() => { throw askGone(); });
  if (await isLocked(tx, a.need.userId)) throw askGone();
  return a;
}
export const ownerTz = (a: ReceivedRow) => a.need.user.profile?.timeZone ?? 'Europe/Paris';
export const receivedDto = (a: ReceivedRow, now: Date) => askDto(a.need, a, a.need.user.togetherProfile!.alias, ownerTz(a), now);

// ── Demander ──
export interface AskInput { needId: string; connectionId: string; date?: string | null; replyBy?: string | null }
export async function checkAsk(tx: Tx, userId: string, body: AskInput, tz: string, now: Date) {
  const need = await ownNeed(tx, userId, body.needId);
  const { me, other } = await acceptedFriend(tx, userId, body.connectionId);
  const date = need.freq ? body.date ?? null : need.startsOn;
  if (date && !isDateOf(need, date, tz)) throw new HttpError(400, 'no_occurrence', 'Aucune aide prévue à cette date');
  const slot = date ? slotOf(need, date, tz, now) : nextSlot(need, tz, now);
  if (!slot || slot.startAt <= now) throw new HttpError(409, 'help_past', 'Cette aide est déjà passée.');
  if (slot.state === 'SKIPPED') throw new HttpError(409, 'help_skipped', 'Cette date est annulée. Rétablissez-la d’abord.');
  const covered = date ? slot.state === 'COVERED' : need.asks.some((a) => !a.date && a.state === 'ACCEPTED') || (need.mode === 'NOTED' && !!need.helper);
  if (covered) throw new HttpError(409, 'help_covered', 'Ce créneau est déjà couvert.');
  const replyBy = body.replyBy ? new Date(body.replyBy) : defaultReplyBy(slot.startAt, now);
  if (replyBy <= now || replyBy > slot.startAt) throw new HttpError(400, 'invalid_reply_by', 'Le délai de réponse doit tomber avant le début de l’aide.');
  const previous = need.asks.find((a) => a.profileId === other.id && a.date === date);
  const live = need.asks.filter((a) => a.date === date && a.id !== previous?.id && ['PENDING', 'PROPOSED'].includes(askState(a, now)));
  if (live.length >= MAX_OPEN_ASKS) throw new HttpError(409, 'help_too_many_asks', `${MAX_OPEN_ASKS} personnes sont déjà sollicitées pour ce créneau. Attendez une réponse ou retirez une demande.`);
  const alias = (await tx.togetherProfile.findUniqueOrThrow({ where: { id: me.id }, select: { alias: true } })).alias;
  return { need, other, date, replyBy, previous, alias };
}

export async function sendAsk(tx: Tx, userId: string, body: AskInput, tz: string, now: Date) {
  await lockNeed(tx, body.needId);
  const { need, other, date, replyBy, previous } = await checkAsk(tx, userId, body, tz, now);
  if (previous && ['PENDING', 'PROPOSED'].includes(askState(previous, now))) return { id: previous.id, created: false, profileId: other.id };
  const data = { state: 'PENDING' as const, replyBy, sentAt: now, startAt: null, startTime: null, answeredAt: null, ownerSeenAt: null, changedAt: null, helperSeenAt: null };
  const ask = previous
    ? await tx.helpAsk.update({ where: { id: previous.id }, data, select: { id: true } })
    : await tx.helpAsk.create({ data: { ...data, needId: need.id, connectionId: body.connectionId, profileId: other.id, date }, select: { id: true } });
  return { id: ask.id, created: true, profileId: other.id };
}

/** Place libre ? À relire sous verrou, juste avant d'affecter. */
function assertFree(n: NeedRow, a: Pick<HelpAsk, 'id' | 'date' | 'state'>, tz: string, now: Date) {
  if (a.state === 'TAKEN' || n.asks.some((x) => x.id !== a.id && x.date === a.date && x.state === 'ACCEPTED')) throw taken();
  if (!a.date) return;
  const s = slotOf(n, a.date, tz, now);
  if (s.state === 'COVERED' && s.who?.askId !== a.id) throw taken();
  if (s.state === 'SKIPPED') throw new HttpError(409, 'help_skipped', 'Cette aide n’est plus nécessaire à cette date.');
}

async function assign(tx: Tx, n: NeedRow, a: HelpAsk, when: { startAt: Date | null; startTime: string | null }, now: Date, byOwner: boolean) {
  await tx.helpAsk.updateMany({ where: { needId: n.id, id: { not: a.id }, date: a.date, state: { in: ['PENDING', 'PROPOSED'] } }, data: { state: 'TAKEN', startAt: null, startTime: null } });
  await tx.helpAsk.update({ where: { id: a.id }, data: { state: 'ACCEPTED', ...when, ...(byOwner ? { changedAt: now } : { answeredAt: now, changedAt: null }) } });
  // Nouvelle personne pour toute la série : elle reprend aussi les dates laissées libres, aux horaires affichés.
  if (!a.date) await tx.helpDay.updateMany({ where: { needId: n.id, date: { gte: localDateStr(now) } }, data: { released: false, quit: false } });
}

export type Answer =
  | { answer: 'ACCEPT' | 'PROPOSE'; startAt?: string; startTime?: string }
  | { answer: 'DECLINE' }
  | { answer: 'QUIT'; date?: string };

/** Réponse de la personne sollicitée. Rend le compte à prévenir. */
export async function answerAsk(tx: Tx, userId: string, id: string, body: Answer, now: Date) {
  const first = await receivedAsk(tx, userId, id);
  await lockNeed(tx, first.needId);
  const a = await receivedAsk(tx, userId, id);
  const tz = ownerTz(a);
  const n = a.need;
  const state = askState(a, now);

  if (body.answer === 'QUIT') {
    if (a.state !== 'ACCEPTED') throw new HttpError(409, 'help_state', 'Vous n’êtes pas engagé sur cette aide.');
    if (body.date && !a.date) {
      const s = isDateOf(n, body.date, tz) ? slotOf(n, body.date, tz, now) : null;
      if (s?.who?.askId !== a.id || s.endAt <= now) throw new HttpError(400, 'no_occurrence', 'Aucune aide prévue à cette date');
      const free = { released: true, quit: true };
      await tx.helpDay.upsert({ where: { needId_date: { needId: n.id, date: body.date } }, create: { needId: n.id, date: body.date, ...free }, update: free });
      await tx.helpAsk.update({ where: { id: a.id }, data: { answeredAt: now } });
    } else {
      // Se retirer de la série retire aussi de ses dates déplacées.
      await tx.helpAsk.updateMany({ where: a.date ? { id: a.id } : { needId: n.id, profileId: a.profileId, state: 'ACCEPTED' }, data: { state: 'QUIT', answeredAt: now } });
    }
    return;
  }

  if (state === 'TAKEN') throw taken();
  if (state === 'EXPIRED') throw new HttpError(409, 'help_expired', 'Le délai de réponse est passé. La personne peut vous redemander si elle a encore besoin d’aide.');
  if (state === 'ACCEPTED' && body.answer === 'ACCEPT') return;
  if (state !== 'PENDING' && state !== 'PROPOSED') throw new HttpError(409, 'help_state', 'Vous avez déjà répondu à cette demande.');
  if (body.answer === 'DECLINE') {
    await tx.helpAsk.update({ where: { id: a.id }, data: { state: 'DECLINED', answeredAt: now, startAt: null, startTime: null } });
    return;
  }
  assertFree(n, a, tz, now);

  if (!a.date) {
    if (body.startAt) throw new HttpError(400, 'invalid_time', 'Pour toute la série, indiquez une heure.');
    const startTime = body.startTime ?? n.windowStart;
    const next = nextSlot(n, tz, now);
    if (!next) throw new HttpError(409, 'help_past', 'Cette série est terminée.');
    const w = windowOf(n, next.date, undefined, tz);
    const start = timeOn(n, next.date, startTime, tz);
    const inside = start >= w.from && start.getTime() + n.durationMinutes * MIN <= w.to.getTime();
    if (body.answer === 'ACCEPT') {
      if (!inside) throw outside();
      return assign(tx, n, a, { startAt: null, startTime }, now, false);
    }
    if (inside) throw insideAlready();
    await tx.helpAsk.update({ where: { id: a.id }, data: { state: 'PROPOSED', startTime, answeredAt: now } });
    return;
  }

  if (body.startTime) throw new HttpError(400, 'invalid_time', 'Indiquez le jour et l’heure.');
  const s = slotOf(n, a.date, tz, now);
  const start = body.startAt ? new Date(body.startAt) : s.from;
  const length = s.endAt.getTime() - s.startAt.getTime();
  if (start <= now) throw new HttpError(409, 'help_past', 'Cette heure est déjà passée.');
  const inside = start >= s.from && start.getTime() + length <= s.to.getTime();
  if (body.answer === 'ACCEPT') {
    if (!inside) throw outside();
    return assign(tx, n, a, { startAt: start, startTime: null }, now, false);
  }
  if (inside) throw insideAlready();
  if (Math.abs(start.getTime() - s.from.getTime()) > SHIFT_DAYS * DAY) throw new HttpError(400, 'too_far', `Proposez un horaire à moins de ${SHIFT_DAYS} jours de la date demandée.`);
  await tx.helpAsk.update({ where: { id: a.id }, data: { state: 'PROPOSED', startAt: start, answeredAt: now } });
}
const outside = () => new HttpError(400, 'outside_window', 'Cette heure sort de la plage demandée. Utilisez « Proposer un autre horaire ».');
const insideAlready = () => new HttpError(400, 'inside_window', 'Cette heure convient déjà : acceptez en choisissant cette heure.');

/** La personne aidée accepte la proposition, ou garde son horaire et redemande. */
export async function decide(tx: Tx, userId: string, askId: string, accept: boolean, tz: string, now: Date) {
  const found = await tx.helpAsk.findFirst({ where: { id: askId, need: { userId } }, select: { needId: true } });
  if (!found) throw askGone();
  await lockNeed(tx, found.needId);
  const n = await ownNeed(tx, userId, found.needId);
  const a = n.asks.find((x) => x.id === askId);
  if (!a) throw askGone();
  if (a.state === 'ACCEPTED' && accept) return a.profileId;
  if (a.state !== 'PROPOSED') throw new HttpError(409, 'help_state', 'Cette proposition n’est plus d’actualité.');
  if (!accept) {
    const s = a.date ? slotOf(n, a.date, tz, now) : nextSlot(n, tz, now);
    if (!s || s.startAt <= now) throw new HttpError(409, 'help_past', 'Cette aide est déjà passée.');
    const replyBy = a.replyBy > now ? a.replyBy : defaultReplyBy(s.startAt, now);
    await tx.helpAsk.update({ where: { id: a.id }, data: { state: 'PENDING', startAt: null, startTime: null, replyBy, sentAt: now } });
    return a.profileId;
  }
  const p = proposalOf(n, a, tz, now);
  if (!p || p.startAt <= now) throw new HttpError(409, 'help_past', 'L’horaire proposé est déjà passé.');
  try {
    assertFree(n, a, tz, now);
  } catch (e) {
    if (e instanceof HttpError && e.code === 'help_taken') throw new HttpError(409, 'help_covered', 'Ce créneau est déjà couvert par quelqu’un d’autre.');
    throw e;
  }
  await assign(tx, n, a, { startAt: a.startAt, startTime: a.startTime }, now, true);
  return a.profileId;
}

/** Retirer l'accès : la demande disparaît, l'ancien lien ne mène plus à rien et le créneau redevient à couvrir. */
export async function revoke(tx: Tx, userId: string, askId: string) {
  const a = await tx.helpAsk.findFirst({ where: { id: askId, need: { userId } }, select: { needId: true, date: true, profileId: true, need: { select: { freq: true } } } });
  if (!a) throw askGone();
  await lockNeed(tx, a.needId);
  await tx.helpAsk.deleteMany({ where: a.date ? { id: askId } : { needId: a.needId, profileId: a.profileId } });
}

// ── Exceptions d'une date ──
export type DayChange =
  | { kind: 'SKIP' }
  | { kind: 'MOVE'; startAt: Date; agreed?: boolean; replyBy?: Date }
  | { kind: 'COVER'; helperId: string }
  | { kind: 'UNCOVER' };

export async function changeDay(tx: Tx, userId: string, needId: string, date: string, body: DayChange | null, tz: string, now: Date): Promise<string[]> {
  await lockNeed(tx, needId);
  const n = await ownNeed(tx, userId, needId);
  if (!isDateOf(n, date, tz)) throw new HttpError(400, 'no_occurrence', 'Aucune aide prévue à cette date');
  const before = slotOf(n, date, tz, now);
  const day = n.days.find((d) => d.date === date);
  const key = { needId_date: { needId, date } };
  const save = (data: Prisma.HelpDayUncheckedUpdateInput & { released?: boolean; quit?: boolean }) => tx.helpDay.upsert({ where: key, create: { needId, date, ...(data as object) }, update: data });
  const dated = n.asks.filter((a) => a.date === date);
  const series = n.freq ? n.asks.find((a) => !a.date && a.state === 'ACCEPTED') : undefined;
  const reask = async (startAt: Date, replyBy: Date) => {
    const ids = dated.filter((a) => ['PENDING', 'PROPOSED', 'ACCEPTED'].includes(a.state)).map((a) => a.id);
    if (ids.length) await tx.helpAsk.updateMany({ where: { id: { in: ids } }, data: { state: 'PENDING', startAt: null, startTime: null, sentAt: now, answeredAt: null, changedAt: null, replyBy } });
    return dated.filter((a) => ids.includes(a.id)).map((a) => a.profileId);
  };

  if (!body) {
    if (!day) return [];
    // « Pas disponible ce jour » noté par la personne aidée : elle peut revenir dessus. Un désistement, non.
    if (!day.quit || (n.mode === 'NOTED' && !n.asks.length)) await tx.helpDay.delete({ where: key });
    else await save({ skipped: false, startAt: null, endAt: null, helperId: null });
    if (!day.startAt) {
      // Date simplement annulée puis rétablie : l'accord donné tient toujours, on le signale.
      const who = dated.filter((a) => a.state === 'ACCEPTED').concat(!day.released && series ? [series] : []);
      await tx.helpAsk.updateMany({ where: { id: { in: who.map((a) => a.id) } }, data: { changedAt: now } });
      return who.map((a) => a.profileId);
    }
    // Retour à l'horaire habituel : la personne de la série y avait déjà consenti ; une autre doit reconfirmer.
    if (series && !day.quit) await tx.helpAsk.deleteMany({ where: { needId, date, profileId: series.profileId } });
    const back = windowOf(n, date, undefined, tz).from;
    return reask(back, defaultReplyBy(back, now));
  }

  if (before.endAt <= now && body.kind !== 'SKIP') throw new HttpError(409, 'help_past', 'Cette aide est déjà passée.');
  if (body.kind === 'SKIP') {
    await save({ skipped: true });
    if (before.who?.askId) await tx.helpAsk.update({ where: { id: before.who.askId }, data: { changedAt: now } });
    return before.who?.profileId ? [before.who.profileId] : [];
  }
  if (body.kind === 'UNCOVER') {
    if (before.state !== 'COVERED' || before.who?.askId) throw new HttpError(409, 'help_state', 'Aucune aide notée à cette date.');
    await save({ released: true, quit: true, helperId: null });
    return [];
  }
  if (body.kind === 'COVER') {
    if (before.state === 'COVERED') throw new HttpError(409, 'help_covered', 'Ce créneau est déjà couvert.');
    if (!(await tx.helper.count({ where: { id: body.helperId, userId } }))) throw notFound('Personne');
    await tx.helpAsk.updateMany({ where: { id: { in: dated.filter((a) => ['PENDING', 'PROPOSED'].includes(a.state)).map((a) => a.id) } }, data: { state: 'TAKEN', startAt: null } });
    await save({ helperId: body.helperId, skipped: false });
    return [];
  }

  // Déplacer une seule date. Un accord donné pour un horaire ne vaut pas pour un autre : la personne doit reconfirmer.
  if (body.startAt <= now) throw new HttpError(400, 'help_past', 'Choisissez une heure à venir.');
  if (Math.abs(body.startAt.getTime() - windowOf(n, date, undefined, tz).from.getTime()) > SHIFT_DAYS * DAY) throw new HttpError(400, 'too_far', `Déplacez cette aide de ${SHIFT_DAYS} jours au maximum.`);
  const length = before.endAt.getTime() - before.startAt.getTime();
  const endAt = new Date(body.startAt.getTime() + length);
  const replyBy = body.replyBy ?? defaultReplyBy(body.startAt, now);
  if (replyBy <= now || replyBy > body.startAt) throw new HttpError(400, 'invalid_reply_by', 'Le délai de réponse doit tomber avant le début de l’aide.');
  const noted = before.who?.helperId && !before.who.askId;
  const bySeries = !!series && before.who?.askId === series.id;
  await save({
    skipped: false, startAt: body.startAt, endAt,
    ...(noted && !body.agreed ? { released: true, helperId: null } : {}),
    ...(bySeries ? { released: true } : {}),
  });
  const told = await reask(body.startAt, replyBy);
  if (bySeries) {
    const own = dated.find((a) => a.profileId === series.profileId);
    const data = { state: 'PENDING' as const, startAt: null, startTime: null, sentAt: now, replyBy, answeredAt: null, changedAt: null };
    if (own) await tx.helpAsk.update({ where: { id: own.id }, data });
    else await tx.helpAsk.create({ data: { ...data, needId, date, connectionId: series.connectionId, profileId: series.profileId } });
    if (!told.includes(series.profileId)) told.push(series.profileId);
  }
  return told;
}
