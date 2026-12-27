import { z } from 'zod';
import { prisma } from '../../../lib/prisma';
import { HttpError, notFound } from '../../../lib/errors';
import { plural } from '../../../lib/plural';
import { addLocalDays, fmtHm, fromLocalDateStr, localDateStr, LOCAL_DATE_RE, startOfLocalDay } from '../../../lib/tz';
import { eventVisibility } from '../../events/routes';
import { demoFilter } from '../../places/service';
import { buildPlan, dayLabel, TRANSPORT_LABEL, type BuildOptions, type PlanAdjustments, type PlanContent } from '../engine';
import type { FullProfile } from '../../profile/service';
import type { ParsedIntent } from '../intent';

/**
 * Modifications typées d'un plan. Les phrases du Copilot, les boutons et le formulaire passent tous par ici.
 *
 * Chaque opération part d'un état et en rend un autre, sans rien écrire. Quand la suite dépend d'un choix
 * de la personne (concert sans autre date, champ verrouillé), l'opération s'arrête sur une question.
 */
export const LOCKS = ['date', 'time', 'place', 'transport'] as const;
export type Lock = (typeof LOCKS)[number];
export const LOCK_LABEL: Record<Lock, string> = { date: 'le jour', time: 'l’heure', place: 'le lieu', transport: 'le transport' };
const FREE_LABEL: Record<Lock, string> = { date: 'Changer quand même le jour', time: 'Changer quand même l’heure', place: 'Changer quand même le lieu', transport: 'Changer quand même le transport' };

const hm = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'Heure attendue : HH:MM');
const shift = z.number().int().min(-600).max(600).refine((n) => n !== 0, 'Indiquez une durée');
export const opSchema = z.discriminatedUnion('type', [
  /** Autre jour, autre heure. `withoutEvent` : aller au même lieu sans l'événement prévu. */
  z.object({ type: z.literal('move'), date: z.string().regex(LOCAL_DATE_RE).optional(), startTime: hm.optional(), shiftMinutes: shift.optional(), withoutEvent: z.literal(true).optional() }).strict(),
  z.object({ type: z.literal('event'), eventId: z.string().uuid().optional(), cultureEventId: z.string().uuid().optional() }).strict(),
  z.object({ type: z.literal('place'), placeId: z.string().uuid() }).strict(),
  z.object({ type: z.literal('lock'), field: z.enum(LOCKS), on: z.boolean() }).strict(),
  z.object({ type: z.literal('friends'), count: z.number().int().min(0).max(10).optional(), add: z.number().int().min(-10).max(10).optional() }).strict(),
  /** Départ de chez soi : `minutes` plus tôt (négatif : plus tard), ou au plus tard `at`. */
  z.object({ type: z.literal('departure'), minutes: shift.optional(), at: hm.optional() }).strict(),
  /** Heure à laquelle on quitte le lieu. */
  z.object({ type: z.literal('leave'), minutes: shift.optional(), at: hm.optional() }).strict(),
  z.object({ type: z.literal('transport'), mode: z.enum(Object.keys(TRANSPORT_LABEL) as [string, ...string[]]) }).strict(),
]);
export type Op = z.infer<typeof opSchema>;
/** Retour à l'état d'avant la dernière modification appliquée : jamais accepté d'un client. */
export type StoredOp = Op | { type: 'restore'; state: EditState };

export interface EditState {
  intent: ParsedIntent;
  adjustments: PlanAdjustments;
  placeId: string | null;
  eventId: string | null;
  cultureEventId: string | null;
  locks: Lock[];
}
export interface ChoiceOption {
  label: string;
  ops: Op[];
}
/** Il manque une décision : rien n'est changé tant que la personne n'a pas choisi. */
export class NeedsChoice extends Error {
  /** Rang de l'opération qui a posé la question. */
  at = 0;
  constructor(
    public question: string,
    public options: ChoiceOption[],
  ) {
    super(question);
  }
}
export interface EditContext {
  userId: string;
  profile: FullProfile;
  now: Date;
  /** Texte d'origine du plan. */
  text: string;
  ignorePlanIds: string[];
}

export function stateOf(c: PlanContent, locks: string[]): EditState {
  return {
    intent: { ...c.intent, date: new Date(c.intent.date) },
    adjustments: c.adjustments ?? { issues: [] },
    placeId: c.place && !c.place.virtualVenue ? c.place.placeId : null,
    eventId: c.cultureEvent ? null : (c.place?.event?.id ?? null),
    cultureEventId: c.cultureEvent?.id ?? null,
    locks: locks.filter((l): l is Lock => (LOCKS as readonly string[]).includes(l)),
  };
}
/** Une date relue en base est un texte. */
export const reviveState = (s: EditState): EditState => ({ ...s, intent: { ...s.intent, date: new Date(s.intent.date) } });

export const optionsOf = (ctx: EditContext, s: EditState): BuildOptions => ({
  now: ctx.now,
  intent: s.intent,
  adjustments: s.adjustments,
  ignorePlanIds: ctx.ignorePlanIds,
  ...(s.cultureEventId ? { cultureEventId: s.cultureEventId } : { forcePlaceId: s.placeId ?? undefined, forceEventId: s.eventId }),
});
export const buildState = (ctx: EditContext, s: EditState) => buildPlan(ctx.userId, ctx.text, ctx.profile, { ...optionsOf(ctx, s), onlyForced: true });

/** Les horaires retenus pour l'ancien trajet ne valent plus. */
const freeTimes = ({ arriveBy: _a, leaveAfter: _l, ...rest }: PlanAdjustments): PlanAdjustments => rest;
const addHm = (t: string, m: number) => {
  const n = (((Number(t.slice(0, 2)) * 60 + Number(t.slice(3)) + m) % 1440) + 1440) % 1440;
  return `${String(Math.floor(n / 60)).padStart(2, '0')}:${String(n % 60).padStart(2, '0')}`;
};
const minutesOf = (t: string) => Number(t.slice(0, 2)) * 60 + Number(t.slice(3));
export const pretty = (t: string) => t.replace(':', ' h ');
export const friendsLabel = (n: number) => plural(n, 'ami·e', 'ami·e·s');

function checkLock(s: EditState, field: Lock, op: Op) {
  if (!s.locks.includes(field)) return;
  throw new NeedsChoice(`Vous avez demandé de garder ${LOCK_LABEL[field]}. Je n’y touche pas sans votre accord.`, [
    { label: FREE_LABEL[field], ops: [{ type: 'lock', field, on: false }, op] },
  ]);
}

export async function applyOps(ctx: EditContext, start: EditState, ops: StoredOp[]) {
  let s = start;
  for (const [i, op] of ops.entries()) {
    try {
      s = await applyOp(ctx, s, op);
    } catch (e) {
      if (e instanceof NeedsChoice) e.at = i;
      throw e;
    }
  }
  return s;
}

async function applyOp(ctx: EditContext, s: EditState, op: StoredOp): Promise<EditState> {
  const tz = ctx.profile.timeZone;
  switch (op.type) {
    case 'restore':
      return reviveState(op.state);
    case 'lock':
      return { ...s, locks: op.on ? [...new Set([...s.locks, op.field])] : s.locks.filter((l) => l !== op.field) };
    case 'friends': {
      const count = Math.min(10, Math.max(0, op.count ?? (s.adjustments.friends ?? 0) + (op.add ?? 0)));
      return {
        ...s,
        adjustments: { ...s.adjustments, friends: count },
        intent: { ...s.intent, withOthers: count > 0, companionsLabel: count ? `avec ${friendsLabel(count)}` : 'seul·e' },
      };
    }
    case 'transport': {
      if (op.mode !== s.adjustments.transport) checkLock(s, 'transport', op);
      const a = freeTimes(s.adjustments);
      return { ...s, adjustments: { ...a, transport: op.mode, unavailableTransport: a.unavailableTransport?.filter((m) => m !== op.mode), ...(a.door ? { door: { ...a.door, tripMinutes: null, tripBackMinutes: undefined } } : {}) } };
    }
    case 'place': {
      if (op.placeId === s.placeId) return s;
      if (s.cultureEventId || s.eventId) throw new HttpError(409, 'event_plan', 'Cette sortie est liée à un événement : elle garde son lieu. Créez un autre plan pour changer de sortie.');
      checkLock(s, 'place', op);
      if (!(await prisma.place.findFirst({ where: { id: op.placeId, ...demoFilter() }, select: { id: true } }))) throw notFound('Lieu');
      const a = freeTimes(s.adjustments);
      // La durée du trajet dite par la personne valait pour l'ancien lieu.
      return { ...s, placeId: op.placeId, eventId: null, adjustments: { ...a, ...(a.door ? { door: { ...a.door, tripMinutes: null, tripBackMinutes: undefined } } : {}) } };
    }
    case 'event':
      return chooseEvent(ctx, s, op);
    case 'move':
      return move(ctx, s, op);
    case 'departure': {
      const before = await buildState(ctx, s);
      if (!before.window) throw new HttpError(422, 'plan_blocked', 'Ce plan n’a pas d’horaire à modifier');
      const from = new Date(before.window.departure).getTime();
      let minutes = op.minutes ?? minutesOf(fmtHm(new Date(from), tz)) - minutesOf(op.at!);
      // « Partir à 23 h 50 » pour un départ à 0 h 10 : 20 minutes, pas une journée.
      if (op.minutes == null) minutes = ((((minutes + 720) % 1440) + 1440) % 1440) - 720;
      if (!minutes) return s;
      const lead = s.adjustments.earlierMinutes ?? 0;
      if (minutes < 0 && !lead) throw new HttpError(422, 'too_late', 'Partir plus tard vous ferait arriver sans la marge prévue avant le début. Vous pouvez plutôt décaler l’heure de la sortie.');
      const withLead = (m: number): EditState => ({ ...s, adjustments: { ...s.adjustments, earlierMinutes: m } });
      if (minutes < 0) return withLead(Math.max(0, lead + minutes));
      // Avec des horaires publiés, on remonte jusqu'au départ qui avance vraiment du temps demandé.
      let next = lead + minutes;
      for (let i = 0; i < 6; i++) {
        const c = await buildState(ctx, withLead(next));
        const late = c.window ? Math.ceil((new Date(c.window.departure).getTime() - (from - minutes * 60_000)) / 60_000) : 0;
        if (late <= 0) break;
        next += late;
      }
      return withLead(next);
    }
    case 'leave': {
      const c = await buildState(ctx, s);
      if (!c.window) throw new HttpError(422, 'plan_blocked', 'Ce plan n’a pas d’horaire à modifier');
      const at = op.at ?? fmtHm(new Date(new Date(c.window.end).getTime() - op.minutes! * 60_000), tz);
      if (op.minutes && new Date(c.window.end).getTime() - op.minutes * 60_000 <= new Date(c.window.start).getTime()) throw new HttpError(422, 'too_early', 'Vous quitteriez le lieu avant le début de la sortie');
      const { leaveAfter: _l, ...a } = s.adjustments;
      return { ...s, adjustments: { ...a, door: { ...a.door, leaveAt: at } } };
    }
  }
}

async function move(ctx: EditContext, s: EditState, op: Extract<Op, { type: 'move' }>): Promise<EditState> {
  const tz = ctx.profile.timeZone;
  const day = localDateStr(s.intent.date, tz);
  const date = op.date ?? day;
  const startTime = op.startTime ?? (op.shiftMinutes ? addHm(s.intent.startTime, op.shiftMinutes) : s.intent.startTime);
  if (op.shiftMinutes && (minutesOf(s.intent.startTime) + op.shiftMinutes < 0 || minutesOf(s.intent.startTime) + op.shiftMinutes >= 1440)) throw new HttpError(422, 'other_day', 'Ce décalage change de jour : choisissez le jour et l’heure.');
  if (date !== day) checkLock(s, 'date', op);
  if (startTime !== s.intent.startTime) checkLock(s, 'time', op);
  const fixed = s.cultureEventId || s.eventId;
  if (fixed && !op.withoutEvent) {
    if (date === day && startTime === s.intent.startTime) return s;
    throw await eventQuestion(ctx, s, date === day ? null : date, op);
  }
  if (op.withoutEvent && !s.placeId) throw new HttpError(409, 'event_plan', 'Le lieu de cet événement n’est pas dans UNLIMITED : créez une autre sortie.');
  if (!op.withoutEvent && date === day && startTime === s.intent.startTime) return s;
  const a = freeTimes(s.adjustments);
  // La personne garde sa durée sur place : la fin suit le début.
  const delta = minutesOf(startTime) - minutesOf(s.intent.startTime);
  const door = a.door && delta ? { ...a.door, ...(a.door.leaveAt ? { leaveAt: addHm(a.door.leaveAt, delta) } : {}), ...(a.door.arriveBy ? { arriveBy: addHm(a.door.arriveBy, delta) } : {}) } : a.door;
  const at = fromLocalDateStr(date, tz);
  return {
    ...s,
    ...(op.withoutEvent ? { cultureEventId: null, eventId: null } : {}),
    adjustments: { ...a, ...(door ? { door } : {}) },
    intent: { ...s.intent, date: at, dateLabel: dayLabel(at, tz), dateExplicit: true, startTime, timeExplicit: s.intent.timeExplicit || startTime !== s.intent.startTime },
  };
}

const sameTitle = (a: string, b: string) => a.trim().toLowerCase() === b.trim().toLowerCase();

/** Un concert ne change pas de date parce qu'on le demande : on montre ses autres dates connues, ou on garde le lieu. */
async function eventQuestion(ctx: EditContext, s: EditState, date: string | null, op: Extract<Op, { type: 'move' }>): Promise<NeedsChoice> {
  const tz = ctx.profile.timeZone;
  const culture = s.cultureEventId ? await prisma.cultureEvent.findUnique({ where: { id: s.cultureEventId }, select: { title: true, city: true } }) : null;
  const venue = s.eventId ? await prisma.venueEvent.findUnique({ where: { id: s.eventId }, select: { title: true } }) : null;
  const title = culture?.title ?? venue?.title ?? 'Cet événement';
  if (!date) return new NeedsChoice(`« ${title} » a un horaire fixé par l’organisateur : je ne le change pas.`, []);
  const from = fromLocalDateStr(date, tz);
  const to = addLocalDays(from, 1, tz);
  const [cultures, venues] = await Promise.all([
    prisma.cultureEvent.findMany({
      where: { AND: [eventVisibility(ctx.now), { startDate: { gt: ctx.now }, id: { not: s.cultureEventId ?? undefined } }, { OR: [...(culture ? [{ title: { equals: culture.title, mode: 'insensitive' as const }, city: culture.city }] : []), ...(s.placeId ? [{ placeId: s.placeId }] : []), { id: { in: [] } }] }] },
      orderBy: { startDate: 'asc' }, take: 50, select: { id: true, title: true, startDate: true, allDay: true },
    }),
    s.placeId ? prisma.venueEvent.findMany({ where: { placeId: s.placeId, startsAt: { gt: ctx.now }, id: { not: s.eventId ?? undefined }, place: demoFilter() }, orderBy: { startsAt: 'asc' }, take: 50, select: { id: true, title: true, startsAt: true } }) : [],
  ]);
  const all = [
    ...cultures.map((e) => ({ title: e.title, at: e.startDate, allDay: e.allDay, op: { type: 'event', cultureEventId: e.id } as Op })),
    ...venues.map((e) => ({ title: e.title, at: e.startsAt, allDay: false, op: { type: 'event', eventId: e.id } as Op })),
  ].sort((a, b) => a.at.getTime() - b.at.getTime());
  const that = (e: { at: Date }) => e.at >= from && e.at < to;
  const same = all.filter((e) => sameTitle(e.title, title));
  const hour = (e: { at: Date; allDay: boolean }) => (e.allDay ? '' : ` à ${pretty(fmtHm(e.at, tz))}`);
  const options: ChoiceOption[] = [
    ...same.filter(that).slice(0, 2).map((e) => ({ label: `Même spectacle, ${dayLabel(e.at, tz)}${hour(e)}`, ops: [e.op] })),
    ...same.filter((e) => !that(e)).slice(0, 1).map((e) => ({ label: `Même spectacle, ${dayLabel(e.at, tz)}${hour(e)}`, ops: [e.op] })),
    ...all.filter((e) => that(e) && !sameTitle(e.title, title)).slice(0, 2).map((e) => ({ label: `Même lieu : ${e.title}${hour(e)}`, ops: [e.op] })),
    ...(s.placeId ? [{ label: `Même lieu, ${dayLabel(from, tz)}, sans programme connu`, ops: [{ ...op, withoutEvent: true as const }] }] : []),
  ];
  const known = same.some(that);
  return new NeedsChoice(
    known
      ? `« ${title} » est aussi annoncé ${dayLabel(from, tz)}. C’est une autre séance : la prendre ?`
      : `« ${title} » n’a pas de date connue ${dayLabel(from, tz)}. Je ne déplace pas un événement à un jour où il n’est pas annoncé.`,
    options,
  );
}

async function chooseEvent(ctx: EditContext, s: EditState, op: Extract<Op, { type: 'event' }>): Promise<EditState> {
  const tz = ctx.profile.timeZone;
  if (!!op.eventId === !!op.cultureEventId) throw new HttpError(400, 'validation_error', 'Choisissez un événement');
  const culture = op.cultureEventId ? await prisma.cultureEvent.findFirst({ where: { id: op.cultureEventId, ...eventVisibility(ctx.now) }, select: { placeId: true, startDate: true } }) : null;
  const venue = op.eventId ? await prisma.venueEvent.findFirst({ where: { id: op.eventId, startsAt: { gt: ctx.now }, place: demoFilter() } }) : null;
  if (!culture && !venue) throw notFound('Événement');
  const placeId = venue?.placeId ?? culture!.placeId;
  const at = venue?.startsAt ?? culture!.startDate;
  if (placeId !== s.placeId) checkLock(s, 'place', op);
  if (localDateStr(at, tz) !== localDateStr(s.intent.date, tz)) checkLock(s, 'date', op);
  if (fmtHm(at, tz) !== s.intent.startTime) checkLock(s, 'time', op);
  const a = freeTimes(s.adjustments);
  const { leaveAt: _x, arriveBy: _y, ...door } = a.door ?? {};
  const next: EditState = { ...s, placeId, eventId: op.eventId ?? null, cultureEventId: op.cultureEventId ?? null, adjustments: { ...a, ...(a.door ? { door } : {}) } };
  const { withOthers, companionsLabel } = s.intent;
  if (venue) {
    const date = startOfLocalDay(at, tz);
    return { ...next, intent: { ...s.intent, categories: ['CONCERT_VENUE'], date, dateLabel: dayLabel(date, tz), dateExplicit: true, startTime: fmtHm(at, tz), timeExplicit: true } };
  }
  // L'horaire et la durée viennent de l'événement, lus par le moteur.
  const c = await buildPlan(ctx.userId, ctx.text, ctx.profile, { now: ctx.now, cultureEventId: op.cultureEventId, onlyForced: true });
  return { ...next, intent: { ...c.intent, date: new Date(c.intent.date), withOthers, companionsLabel } };
}
