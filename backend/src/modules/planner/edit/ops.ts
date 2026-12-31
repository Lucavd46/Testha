import { z } from 'zod';
import { prisma } from '../../../lib/prisma';
import { HttpError, notFound } from '../../../lib/errors';
import { plural } from '../../../lib/plural';
import { addLocalDays, fmtHm, fromLocalDateStr, localDateStr, LOCAL_DATE_RE, startOfLocalDay } from '../../../lib/tz';
import { eventVisibility } from '../../events/routes';
import { demoFilter } from '../../places/service';
import { buildPlan, dayLabel, TRANSPORT_LABEL, type BuildOptions, type PlanAdjustments, type PlanContent } from '../engine';
import { afterStart } from '../doorToDoor';
import type { FullProfile } from '../../profile/service';
import type { ParsedIntent } from '../intent';

/**
 * Modifications typées d'un plan. Les phrases du Copilot, les boutons et le formulaire passent tous par ici.
 *
 * Chaque opération part d'un état et en rend un autre, sans rien écrire. Quand la suite dépend d'un choix
 * de la personne (concert sans autre date, champ verrouillé), l'opération s'arrête sur une question.
 */
export const LOCKS = ['date', 'time', 'place', 'transport', 'home'] as const;
export type Lock = (typeof LOCKS)[number];
export const LOCK_LABEL: Record<Lock, string> = { date: 'le jour', time: 'l’heure', place: 'le lieu', transport: 'le transport', home: 'le retour' };
const FREE_LABEL: Record<Lock, string> = { date: 'Changer quand même le jour', time: 'Changer quand même l’heure', place: 'Changer quand même le lieu', transport: 'Changer quand même le transport', home: 'Changer quand même le retour' };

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
  /** Préparer un message pour le groupe : un texte à relire, jamais envoyé d'ici. */
  z.object({ type: z.literal('message'), on: z.boolean() }).strict(),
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
  /** Retour gardé (HH:MM) : jamais plus tard, tant que la personne ne le libère pas. */
  homeAt?: string;
  /** Un message pour le groupe est à préparer. */
  message?: boolean;
}
export interface ChoiceOption {
  label: string;
  ops: Op[];
  /** Actions de l'aperçu à décocher si la personne choisit cette réponse. */
  off?: string[];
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

export function stateOf(c: PlanContent, locks: string[], tz: string): EditState {
  return {
    intent: { ...c.intent, date: new Date(c.intent.date) },
    adjustments: c.adjustments ?? { issues: [] },
    placeId: c.place && !c.place.virtualVenue ? c.place.placeId : null,
    eventId: c.cultureEvent ? null : (c.place?.event?.id ?? null),
    cultureEventId: c.cultureEvent?.id ?? null,
    locks: locks.filter((l): l is Lock => (LOCKS as readonly string[]).includes(l)),
    ...(locks.includes('home') && c.window ? { homeAt: fmtHm(new Date(c.window.homeArrival), tz) } : {}),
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
    case 'message':
      return { ...s, message: op.on };
    case 'lock':
      if (op.field === 'home') {
        const { homeAt: _h, ...free } = s;
        if (!op.on) return { ...free, locks: s.locks.filter((l) => l !== 'home') };
        if (s.locks.includes('home')) return s;
        const c = await buildState(ctx, s);
        if (!c.window) throw new HttpError(422, 'plan_blocked', 'Ce plan n’a pas d’horaire à garder');
        return { ...s, homeAt: fmtHm(new Date(c.window.homeArrival), tz), locks: [...s.locks, 'home'] };
      }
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
      const end = new Date(c.window.end);
      if (afterStart(at, new Date(c.window.start), tz) > end) checkLock(s, 'home', op);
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
  const next: EditState = {
    ...s,
    ...(op.withoutEvent ? { cultureEventId: null, eventId: null } : {}),
    adjustments: { ...a, ...(door ? { door } : {}) },
    intent: { ...s.intent, date: at, dateLabel: dayLabel(at, tz), dateExplicit: true, startTime, timeExplicit: s.intent.timeExplicit || startTime !== s.intent.startTime },
  };
  return s.homeAt && delta ? keepReturn(ctx, s, next, op, delta) : next;
}

/** En dessous, garder le retour n'aurait plus de sens : la personne choisit. */
export const MIN_STAY = 30;

/** « Garde mon retour » : le début change, la fin sur place non. C'est le temps sur place qui absorbe le décalage. */
async function keepReturn(ctx: EditContext, s: EditState, next: EditState, op: Extract<Op, { type: 'move' }>, delta: number): Promise<EditState> {
  const tz = ctx.profile.timeZone;
  const { window } = await buildState(ctx, s);
  if (!window) throw new HttpError(422, 'plan_blocked', 'Ce plan n’a pas d’horaire à modifier');
  const end = new Date(window.end);
  const stay = Math.round((end.getTime() - new Date(window.start).getTime()) / 60_000);
  const left = stay - delta;
  if (left < MIN_STAY) {
    const most = Math.floor((stay - MIN_STAY) / 5) * 5;
    throw new NeedsChoice(
      left > 0 ? `En gardant votre retour à ${pretty(s.homeAt!)}, il ne resterait que ${left} min sur place.` : `Votre retour est gardé à ${pretty(s.homeAt!)} : la sortie commencerait après votre départ du lieu.`,
      [
        ...(most > 0 ? [{ label: `Décaler de ${most} min seulement`, ops: [{ type: 'move' as const, shiftMinutes: most, ...(op.date ? { date: op.date } : {}), ...(op.withoutEvent ? { withoutEvent: true as const } : {}) }] }] : []),
        { label: FREE_LABEL.home, ops: [{ type: 'lock', field: 'home', on: false }, op] },
      ],
    );
  }
  const leaving = (extra: number): EditState => ({ ...next, adjustments: { ...next.adjustments, door: { ...next.adjustments.door, leaveAt: fmtHm(new Date(end.getTime() + extra * 60_000), tz) } } });
  // Sans heure de sortie donnée, le moteur compte 15 min de marge après la fin : on retrouve le même retour.
  for (const extra of [0, 15]) {
    const c = await buildState(ctx, leaving(extra));
    if (c.window && fmtHm(new Date(c.window.homeArrival), tz) === s.homeAt) return leaving(extra);
  }
  return leaving(0);
}

/** Le retour gardé est dépassé dans cette version. */
export const returnLater = (s: EditState, c: PlanContent, tz: string) => !!s.homeAt && !!c.window && new Date(c.window.homeArrival) > afterStart(s.homeAt, new Date(c.window.start), tz);

/** Ce qu'une action fait, dit en une ligne : pour la cocher ou la décocher. */
export function opLabel(o: StoredOp, tz: string): string {
  const min = (m: number) => durationText(Math.abs(m));
  switch (o.type) {
    case 'restore': return 'Revenir à la version précédente';
    case 'message': return o.on ? 'Préparer un message pour le groupe' : 'Ne pas préparer de message';
    case 'lock': return `${o.on ? 'Garder' : 'Libérer'} ${LOCK_LABEL[o.field]}`;
    case 'friends': return o.count != null ? `Avec ${o.count ? friendsLabel(o.count) : 'personne'}` : `${o.add! < 0 ? 'Retirer' : 'Ajouter'} ${friendsLabel(Math.abs(o.add ?? 0))}`;
    case 'departure': return o.at ? `Partir de chez vous à ${pretty(o.at)}` : `Partir ${min(o.minutes ?? 0)} plus ${(o.minutes ?? 0) < 0 ? 'tard' : 'tôt'}`;
    case 'leave': return o.at ? `Quitter le lieu à ${pretty(o.at)}` : `Quitter le lieu ${min(o.minutes ?? 0)} plus ${(o.minutes ?? 0) < 0 ? 'tard' : 'tôt'}`;
    case 'transport': return `Transport : ${TRANSPORT_LABEL[o.mode]}`;
    case 'place': return 'Changer de lieu';
    case 'event': return 'Prendre une autre séance';
    case 'move': return [
      ...(o.date ? [`Aller ${dayLabel(fromLocalDateStr(o.date, tz), tz)}`] : []),
      ...(o.startTime ? [`Commencer à ${pretty(o.startTime)}`] : o.shiftMinutes ? [`Commencer ${min(o.shiftMinutes)} plus ${o.shiftMinutes < 0 ? 'tôt' : 'tard'}`] : []),
      ...(o.withoutEvent ? ['Sans programme connu'] : []),
    ].join(', ') || 'Déplacer la sortie';
  }
}
export const durationText = (m: number) => (m < 60 ? `${m} min` : `${Math.floor(m / 60)} h${m % 60 ? ` ${String(m % 60).padStart(2, '0')}` : ''}`);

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
