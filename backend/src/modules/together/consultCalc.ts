// F17 : créneaux communs à partir des plages de chacun. Calcul pur, sans base ni nom : le même résultat pour tout le monde.
import { addLocalDays, fromLocalDateStr, localDateStr, zoned } from '../../lib/tz';

export interface FreeRange { date: string; from: string; to: string }
/** Réponse gardée chiffrée. `timeZone` est celui de la personne le jour où elle a répondu. */
export interface FreeAnswer { ranges: FreeRange[]; travelMin: number | null; validFrom: string; validTo: string; timeZone: string }
export interface Guest { id: string; required: boolean; declined: boolean; answer: FreeAnswer | null }
type Span = [start: number, end: number];

const MIN = 60_000, STEP = 15 * MIN;
const at = (date: string, hm: string, tz: string, plus = 0) => {
  const [y, m, d] = date.split('-').map(Number), [h, mi] = hm.split(':').map(Number);
  const day = new Date(Date.UTC(y, m - 1, d + plus));
  return zoned(day.getUTCFullYear(), day.getUTCMonth() + 1, day.getUTCDate(), h, mi, tz).getTime();
};
/** Une fin égale ou antérieure au début est le lendemain. Les durées sont réelles : une nuit de changement d'heure compte une heure de plus ou de moins. */
export const spanOf = (r: FreeRange, tz: string): Span => [at(r.date, r.from, tz), at(r.date, r.to, tz, r.to <= r.from ? 1 : 0)];

/** Plages réunies, moins le trajet aller et retour de la personne. */
export function freeSpans(a: FreeAnswer): Span[] {
  const all = a.ranges.map((r) => spanOf(r, a.timeZone)).filter(([s, e]) => e > s).sort((x, y) => x[0] - y[0]);
  const merged: Span[] = [];
  for (const [s, e] of all) {
    const last = merged.at(-1);
    if (last && s <= last[1]) last[1] = Math.max(last[1], e);
    else merged.push([s, e]);
  }
  const travel = (a.travelMin ?? 0) * MIN;
  return merged.map(([s, e]): Span => [s + travel, e - travel]).filter(([s, e]) => e > s);
}

export type SlotKind = 'ALL' | 'REQUIRED' | 'WAITING' | 'PARTIAL';
export interface CommonSlot {
  startAt: Date; endAt: Date; kind: SlotKind;
  yes: number; total: number;
  no: { required: number; optional: number };
  waiting: { required: number; optional: number };
  /** Fin de la plage commune : jusqu'où décaler sans rien changer aux réponses. */
  until: Date;
}
export interface Period { fromDay: string; toDay: string; timeZone: string; durationMin: number }
type Ready = Guest & { spans: Span[] };

/** Une personne facultative qui ne vient pas ne compte plus. Une personne indispensable qui ne vient pas bloque. */
const counted = (guests: Guest[]): Ready[] => guests.filter((g) => g.required || !g.declined).map((g) => ({ ...g, spans: g.answer && !g.declined ? freeSpans(g.answer) : [] }));

function say(g: Ready, start: number, end: number): 'yes' | 'no' | 'waiting' {
  if (g.declined) return 'no';
  if (!g.answer) return 'waiting';
  if (g.spans.some(([s, e]) => s <= start && e >= end)) return 'yes';
  // Hors des dates auxquelles la réponse s'applique : on ne sait pas, ce n'est pas un non.
  const day = localDateStr(new Date(start), g.answer.timeZone);
  return day < g.answer.validFrom || day > g.answer.validTo ? 'waiting' : 'no';
}

function slotAt(guests: Ready[], start: number, p: Period): CommonSlot {
  const end = start + p.durationMin * MIN;
  const slot: CommonSlot = { startAt: new Date(start), endAt: new Date(end), kind: 'ALL', yes: 0, total: guests.length, no: { required: 0, optional: 0 }, waiting: { required: 0, optional: 0 }, until: new Date(end) };
  let until = Infinity;
  for (const g of guests) {
    const s = say(g, start, end);
    if (s === 'yes') {
      slot.yes++;
      until = Math.min(until, g.spans.find(([x, y]) => x <= start && y >= end)![1]);
    } else slot[s][g.required ? 'required' : 'optional']++;
  }
  if (until !== Infinity) slot.until = new Date(until);
  slot.kind = slot.no.required ? 'PARTIAL' : slot.waiting.required ? 'WAITING' : slot.no.optional || slot.waiting.optional ? 'REQUIRED' : 'ALL';
  return slot;
}

const RANK: Record<SlotKind, number> = { ALL: 0, REQUIRED: 1, WAITING: 2, PARTIAL: 3 };
const better = (a: CommonSlot, b: CommonSlot) => RANK[a.kind] - RANK[b.kind] || a.no.required - b.no.required || b.yes - a.yes || a.startAt.getTime() - b.startAt.getTime();

/** Revérifie un créneau précis au moment de confirmer. */
export const checkSlot = (guests: Guest[], start: Date, p: Period) => slotAt(counted(guests), start.getTime(), p);

/**
 * ALL_ANSWERED : chacun a répondu et un créneau convient aux personnes indispensables.
 * WAITING : il manque une réponse, et rien ne prouve encore que c'est impossible.
 * NO_COMMON : les réponses reçues suffisent pour savoir qu'aucun créneau ne convient.
 */
export function compare(all: Guest[], p: Period, now: Date) {
  const guests = counted(all);
  const waiting = all.filter((g) => !g.declined && !g.answer).length;
  const first = Math.max(fromLocalDateStr(p.fromDay, p.timeZone).getTime(), now.getTime() + 1);
  const last = addLocalDays(fromLocalDateStr(p.toDay, p.timeZone), 1, p.timeZone).getTime();
  // Un créneau commun commence forcément au début de la plage de quelqu'un, arrondi au quart d'heure suivant.
  const starts = new Set(guests.flatMap((g) => g.spans.map(([s]) => Math.ceil(Math.max(s, first) / STEP) * STEP)).filter((s) => s >= first && s < last));
  const slots = [...starts].map((s) => slotAt(guests, s, p)).filter((s) => s.yes > 0).sort(better);
  const best: CommonSlot[] = [];
  const dayOf = (s: CommonSlot) => localDateStr(s.startAt, p.timeZone);
  // D'abord des jours différents, puis d'autres heures le même jour si elles ne se chevauchent pas.
  for (const s of slots) if (best.length < 3 && !best.some((b) => dayOf(b) === dayOf(s))) best.push(s);
  for (const s of slots) if (best.length < 3 && best.every((b) => s.startAt >= b.endAt || s.endAt <= b.startAt)) best.push(s);
  best.sort(better);
  // Un compromis impossible n'a d'intérêt que s'il n'y a rien de mieux.
  const usable = best.filter((s) => s.kind !== 'PARTIAL');
  const state = !usable.length && all.some((g) => g.answer || (g.required && g.declined)) ? 'NO_COMMON' as const
    : waiting || !usable.length || usable[0].kind === 'WAITING' ? 'WAITING' as const : 'ALL_ANSWERED' as const;
  return { state, waiting, proposals: usable.length ? usable : best };
}

const people = (n: number, one: string, many: string) => `${n} ${n > 1 ? many : one}`;
/** Le compromis de chaque proposition, sans nom ni raison. */
export function tradeOff(s: CommonSlot): string {
  const parts = [
    s.no.required && people(s.no.required, 'personne indispensable ne peut pas', 'personnes indispensables ne peuvent pas'),
    s.waiting.required && people(s.waiting.required, 'réponse indispensable attendue', 'réponses indispensables attendues'),
    s.no.optional && people(s.no.optional, 'personne facultative ne peut pas', 'personnes facultatives ne peuvent pas'),
    s.waiting.optional && people(s.waiting.optional, 'réponse facultative attendue', 'réponses facultatives attendues'),
  ].filter(Boolean);
  return parts.length ? parts.join(', ') : 'Tout le monde peut';
}
