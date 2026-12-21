import type { EventCategory, LifeRoutine, RoutineException } from '@prisma/client';
import { addLocalDays, atLocalTime, daysBetween, DEFAULT_TZ, localDateStr, localParts, startOfLocalDay } from '../../lib/tz';

/**
 * Freedom Life : dépliage des routines récurrentes en occurrences concrètes.
 *
 * Tout est calculé dans le fuseau de l'utilisateur (jours, heures, changements d'heure) :
 *  - DAILY   : tous les N jours depuis la date de début ;
 *  - WEEKLY  : les jours choisis, toutes les N semaines (semaines comptées depuis le lundi de la date de début) ;
 *  - MONTHLY : le jour du mois choisi, tous les N mois ; ramené au dernier jour pour un mois plus court
 *              (un 31 devient le 30 avril, le 28 ou 29 février) plutôt que d'être silencieusement sauté.
 * Exceptions : SKIP supprime l'occurrence de cette date, MOVE la remplace par le créneau indiqué.
 */
export type RoutineWithExceptions = LifeRoutine & { exceptions: RoutineException[] };

export interface Occurrence {
  id: string;
  routineId: string;
  /** Date locale de l'occurrence d'origine (AAAA-MM-JJ), clé des exceptions */
  date: string;
  title: string;
  category: EventCategory;
  startAt: Date;
  endAt: Date;
  isFixed: boolean;
  prescribed: boolean;
  helperId: string | null;
  prepMinutes: number;
  reminderMinutes: number[];
  location: string | null;
  moved: boolean;
}

const weekdayOf = (s: string) => {
  const [y, m, d] = s.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d)).getUTCDay();
};
const daysInMonth = (y: number, m: number) => new Date(Date.UTC(y, m, 0)).getUTCDate();

export function occursOn(r: Pick<LifeRoutine, 'freq' | 'interval' | 'byWeekday' | 'byMonthDay' | 'startsOn' | 'endsOn'>, date: string): boolean {
  if (date < r.startsOn || (r.endsOn && date > r.endsOn)) return false;
  const interval = Math.max(1, r.interval);
  const diff = daysBetween(r.startsOn, date);
  if (r.freq === 'DAILY') return diff % interval === 0;
  if (r.freq === 'WEEKLY') {
    if (!r.byWeekday.includes(weekdayOf(date))) return false;
    const monday = (weekdayOf(r.startsOn) + 6) % 7;
    return Math.floor((diff + monday) / 7) % interval === 0;
  }
  const [ys, ms] = r.startsOn.split('-').map(Number);
  const [y, m, d] = date.split('-').map(Number);
  const months = (y - ys) * 12 + (m - ms);
  if (months % interval !== 0) return false;
  const target = Math.min(r.byMonthDay ?? Number(r.startsOn.slice(8)), daysInMonth(y, m));
  return d === target;
}

export function expandLifeRoutines(routines: RoutineWithExceptions[], from: Date, to: Date, tz: string = DEFAULT_TZ): Occurrence[] {
  const out: Occurrence[] = [];
  const base = (r: RoutineWithExceptions, date: string, startAt: Date, endAt: Date, moved: boolean): Occurrence => ({
    id: `occ:${r.id}:${date}`,
    routineId: r.id,
    date,
    title: r.title,
    category: r.category,
    startAt,
    endAt,
    // Un soin prescrit est toujours non déplaçable.
    isFixed: r.isFixed || r.prescribed,
    prescribed: r.prescribed,
    helperId: r.helperId,
    prepMinutes: r.prepMinutes,
    reminderMinutes: r.reminderMinutes,
    location: r.location,
    moved,
  });
  for (const r of routines) {
    const ex = new Map(r.exceptions.map((e) => [e.date, e]));
    // La veille aussi : une occurrence de nuit peut déborder sur l'intervalle.
    for (let day = addLocalDays(startOfLocalDay(from, tz), -1, tz); day < to; day = addLocalDays(day, 1, tz)) {
      const date = localDateStr(day, tz);
      if (!occursOn(r, date) || ex.has(date)) continue;
      const startAt = atLocalTime(day, r.startTime, tz);
      const endAt = new Date(startAt.getTime() + r.durationMinutes * 60_000);
      if (endAt > from && startAt < to) out.push(base(r, date, startAt, endAt, false));
    }
    // Occurrences déplacées : incluses selon leur nouveau créneau, même s'il tombe un autre jour.
    for (const e of r.exceptions) {
      if (e.kind !== 'MOVE' || !e.newStartAt || !e.newEndAt) continue;
      if (!occursOn(r, e.date)) continue;
      if (e.newEndAt > from && e.newStartAt < to) out.push(base(r, e.date, e.newStartAt, e.newEndAt, true));
    }
  }
  return out.sort((a, b) => a.startAt.getTime() - b.startAt.getTime());
}

/** Libellé humain de la récurrence (« chaque lundi et jeudi », « tous les 2 jours », « le 5 de chaque mois »). */
export function describeRecurrence(r: Pick<LifeRoutine, 'freq' | 'interval' | 'byWeekday' | 'byMonthDay' | 'startsOn'>): string {
  const days = ['dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi'];
  const n = Math.max(1, r.interval);
  if (r.freq === 'DAILY') return n === 1 ? 'tous les jours' : `tous les ${n} jours`;
  if (r.freq === 'WEEKLY') {
    const sorted = [...r.byWeekday].sort((a, b) => ((a + 6) % 7) - ((b + 6) % 7)).map((d) => days[d]);
    const list = sorted.length > 1 ? `${sorted.slice(0, -1).join(', ')} et ${sorted.at(-1)}` : sorted[0];
    return n === 1 ? `chaque ${list}` : `${list}, une semaine sur ${n}`;
  }
  const d = r.byMonthDay ?? Number(r.startsOn.slice(8));
  return n === 1 ? `le ${d} de chaque mois` : `le ${d}, tous les ${n} mois`;
}

export { localParts };
