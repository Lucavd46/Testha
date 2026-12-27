// F16 : qui couvre quoi, et quand. Calcul unique, utilisé par l'écran d'aide, le planning et la personne sollicitée.
// Règle de base : une demande en attente, une proposition ou une réponse expirée laissent le créneau à couvrir.
import type { HelpAsk, HelpDay, HelpNeed, Prisma } from '@prisma/client';
import { overlaps } from '../calendar/conflicts';
import { occursOn } from '../life/recurrence';
import { addLocalDays, atLocalTime, fromLocalDateStr, localDateStr } from '../../lib/tz';

export const needInclude = {
  days: { include: { helper: { select: { id: true, name: true, absences: true } } }, orderBy: { date: 'asc' } },
  helper: { select: { id: true, name: true, absences: true } },
  plan: { select: { id: true, title: true, status: true, content: true } },
  asks: { include: { profile: { select: { id: true, alias: true } } }, orderBy: { sentAt: 'asc' } },
} satisfies Prisma.HelpNeedInclude;
export type NeedRow = Prisma.HelpNeedGetPayload<{ include: typeof needInclude }>;

const MIN = 60_000;
type Timing = Pick<HelpNeed, 'windowStart' | 'windowEnd' | 'durationMinutes'>;

/** Heure locale placée dans la plage d'une date : « 00:30 » d'une plage 22 h à 1 h tombe le lendemain. */
export function timeOn(n: Timing, date: string, hhmm: string, tz: string) {
  const day = fromLocalDateStr(date, tz);
  const overnight = n.windowEnd <= n.windowStart;
  return atLocalTime(overnight && hhmm < n.windowStart && hhmm <= n.windowEnd ? addLocalDays(day, 1, tz) : day, hhmm, tz);
}

/** Plage possible d'une date, déplacement compris. Un déplacement fixe l'heure exacte. */
export function windowOf(n: Timing, date: string, day: Pick<HelpDay, 'startAt' | 'endAt'> | undefined, tz: string) {
  if (day?.startAt && day.endAt) return { from: day.startAt, to: day.endAt, moved: true };
  const from = atLocalTime(fromLocalDateStr(date, tz), n.windowStart, tz);
  const to = n.windowEnd <= n.windowStart ? atLocalTime(addLocalDays(fromLocalDateStr(date, tz), 1, tz), n.windowEnd, tz) : atLocalTime(from, n.windowEnd, tz);
  return { from, to, moved: false };
}

export type AskView = 'PENDING' | 'EXPIRED' | 'ACCEPTED' | 'DECLINED' | 'PROPOSED' | 'QUIT' | 'TAKEN';
export const askState = (a: Pick<HelpAsk, 'state' | 'replyBy'>, now: Date): AskView => (a.state === 'PENDING' && a.replyBy <= now ? 'EXPIRED' : a.state);

export type SlotState = 'COVERED' | 'PROPOSED' | 'PENDING' | 'TO_COVER' | 'SKIPPED';
export interface HelpSlot {
  date: string;
  startAt: Date;
  endAt: Date;
  /** Plage dans laquelle l'heure reste à choisir, sinon la même chose que le début et la fin. */
  from: Date;
  to: Date;
  moved: boolean;
  state: SlotState;
  who: { name: string; helperId: string | null; askId: string | null; profileId: string | null } | null;
  /** Pourquoi le créneau n'est pas couvert par la personne de la série. */
  gap: 'QUIT' | 'ABSENT' | 'MOVED' | null;
}

export function slotOf(n: NeedRow, date: string, tz: string, now: Date): HelpSlot {
  const day = n.days.find((d) => d.date === date);
  const w = windowOf(n, date, day, tz);
  const length = (w.moved ? w.to.getTime() - w.from.getTime() : n.durationMinutes * MIN);
  const at = (startAt: Date) => ({ startAt, endAt: new Date(startAt.getTime() + length) });
  const base = { date, from: w.from, to: w.to, moved: w.moved, gap: null };
  if (day?.skipped) return { ...base, ...at(w.from), state: 'SKIPPED', who: null };

  const dated = n.asks.filter((a) => a.date === date);
  const series = n.freq ? n.asks.filter((a) => !a.date) : [];
  const accepted = dated.find((a) => a.state === 'ACCEPTED') ?? (day?.released ? undefined : series.find((a) => a.state === 'ACCEPTED'));
  if (accepted) {
    const start = accepted.date ? accepted.startAt : accepted.startTime && !w.moved ? timeOn(n, date, accepted.startTime, tz) : null;
    return { ...base, ...at(start ?? w.from), state: 'COVERED', who: { name: accepted.profile.alias, helperId: null, askId: accepted.id, profileId: accepted.profileId } };
  }
  const slot = at(w.from);
  // Aide déjà convenue : celle du jour d'abord, puis celle de la série. Une absence déclarée rouvre le créneau.
  const noted = day?.helper ?? (n.mode === 'NOTED' && !day?.released ? n.helper : null);
  if (noted && !noted.absences.some((a) => overlaps(a, slot))) {
    return { ...base, ...slot, state: 'COVERED', who: { name: noted.name, helperId: noted.id, askId: null, profileId: null } };
  }
  const open = [...dated, ...(day?.released ? [] : series)].map((a) => askState(a, now));
  return {
    ...base, ...slot, who: null,
    state: open.includes('PROPOSED') ? 'PROPOSED' : open.includes('PENDING') ? 'PENDING' : 'TO_COVER',
    gap: noted ? 'ABSENT' : day?.quit ? 'QUIT' : day?.released ? 'MOVED' : null,
  };
}

/** Marge de lecture : une date déplacée ou une proposition acceptée peut tomber quelques jours plus loin. */
export const SHIFT_DAYS = 14;

/** Dates d'origine d'une période, dans l'ordre. */
export function datesOf(n: Pick<HelpNeed, 'freq' | 'interval' | 'byWeekday' | 'byMonthDay' | 'startsOn' | 'endsOn'>, from: string, count: number, tz: string): string[] {
  if (!n.freq) return n.startsOn >= from && n.startsOn < localDateStr(addLocalDays(fromLocalDateStr(from, tz), count, tz), tz) ? [n.startsOn] : [];
  const rule = { ...n, freq: n.freq };
  const out: string[] = [];
  let day = fromLocalDateStr(from, tz);
  for (let i = 0; i < count; i++, day = addLocalDays(day, 1, tz)) {
    const s = localDateStr(day, tz);
    if (occursOn(rule, s)) out.push(s);
  }
  return out;
}
export const isDateOf = (n: Parameters<typeof datesOf>[0], date: string, tz: string) => datesOf(n, date, 1, tz).length === 1;

export function slotsBetween(n: NeedRow, from: Date, to: Date, tz: string, now: Date): HelpSlot[] {
  const first = localDateStr(addLocalDays(from, -SHIFT_DAYS - 1, tz), tz);
  const count = Math.ceil((to.getTime() - from.getTime()) / 86400_000) + 2 * SHIFT_DAYS + 3;
  return datesOf(n, first, count, tz).map((d) => slotOf(n, d, tz, now)).filter((s) => overlaps(s, { startAt: from, endAt: to }))
    .sort((a, b) => a.startAt.getTime() - b.startAt.getTime());
}

export const helpTitle = (n: Pick<HelpNeed, 'title'>) => n.title ?? 'Aide humaine';

/**
 * Sortie liée : l'aide devait finir avant le départ et finirait après.
 * Rend l'heure de départ qui conviendrait ; c'est la personne qui décide de décaler, ou non.
 */
export function departureClash(n: NeedRow, original: Date, proposedEnd: Date) {
  const w = (n.plan?.content as { window?: { departure?: string } | null } | null)?.window;
  if (!n.plan || n.plan.status === 'CANCELLED' || !w?.departure) return null;
  const departure = new Date(w.departure);
  const plannedEnd = original.getTime() + n.durationMinutes * MIN;
  if (plannedEnd > departure.getTime() || proposedEnd <= departure) return null;
  return { planId: n.plan.id, title: n.plan.title, departure, suggested: proposedEnd, lateMinutes: Math.ceil((proposedEnd.getTime() - departure.getTime()) / MIN) };
}
