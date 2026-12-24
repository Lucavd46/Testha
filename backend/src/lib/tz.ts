/**
 * Calcul calendaire dans le fuseau de l'utilisateur (V2), indépendant du fuseau du serveur.
 *
 * Toutes les dates sont des instants UTC (Date). Les opérations « jour », « heure locale »,
 * « jour de la semaine » se font dans le fuseau IANA donné, ce qui gère les changements d'heure :
 *  - heure locale inexistante (passage à l'heure d'été, ex. 02:30) → décalée après le saut ;
 *  - heure locale ambiguë (retour à l'heure d'hiver, ex. 02:30) → première occurrence.
 */
export const DEFAULT_TZ = 'Europe/Paris';

const fmtCache = new Map<string, Intl.DateTimeFormat>();
function partsFormatter(tz: string) {
  let f = fmtCache.get(tz);
  if (!f) {
    f = new Intl.DateTimeFormat('en-US', {
      timeZone: tz,
      hourCycle: 'h23',
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
      second: '2-digit',
      weekday: 'short',
    });
    fmtCache.set(tz, f);
  }
  return f;
}

export function isValidTimeZone(tz: string) {
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: tz });
    return true;
  } catch {
    return false;
  }
}

const WD: Record<string, number> = { Sun: 0, Mon: 1, Tue: 2, Wed: 3, Thu: 4, Fri: 5, Sat: 6 };

export interface LocalParts {
  year: number;
  month: number; // 1–12
  day: number;
  hour: number;
  minute: number;
  second: number;
  weekday: number; // 0 = dimanche
}

export function localParts(d: Date, tz = DEFAULT_TZ): LocalParts {
  const p: Record<string, string> = {};
  for (const x of partsFormatter(tz).formatToParts(d)) p[x.type] = x.value;
  return { year: +p.year, month: +p.month, day: +p.day, hour: +p.hour % 24, minute: +p.minute, second: +p.second, weekday: WD[p.weekday] };
}

/** Décalage du fuseau (ms) à cet instant : heure locale - UTC. */
function offsetAt(t: number, tz: string) {
  const p = localParts(new Date(t), tz);
  return Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second) - Math.floor(t / 1000) * 1000;
}

/** Instant correspondant à une date et une heure locales dans le fuseau. */
export function zoned(year: number, month: number, day: number, hour = 0, minute = 0, tz = DEFAULT_TZ): Date {
  const naive = Date.UTC(year, month - 1, day, hour, minute);
  // Première occurrence : on essaie le décalage d'avant et d'après le changement éventuel.
  const candidates = [offsetAt(naive - 86400_000, tz), offsetAt(naive, tz), offsetAt(naive + 86400_000, tz)]
    .map((o) => naive - o)
    .filter((t) => {
      const p = localParts(new Date(t), tz);
      return p.year === year && p.month === month && p.day === day && p.hour === hour && p.minute === minute;
    })
    .sort((a, b) => a - b);
  if (candidates.length) return new Date(candidates[0]);
  // Heure inexistante (saut en avant) : même heure murale avec le décalage d'avant le saut, donc après le saut.
  return new Date(naive - offsetAt(naive - 86400_000, tz));
}

/** Minuit local du jour contenant l'instant. */
export function startOfLocalDay(d: Date, tz = DEFAULT_TZ) {
  const p = localParts(d, tz);
  return zoned(p.year, p.month, p.day, 0, 0, tz);
}

/** Même heure locale, n jours calendaires plus tard (et non n × 24 h). */
export function addLocalDays(d: Date, n: number, tz = DEFAULT_TZ) {
  const p = localParts(d, tz);
  const x = new Date(Date.UTC(p.year, p.month - 1, p.day + n));
  return zoned(x.getUTCFullYear(), x.getUTCMonth() + 1, x.getUTCDate(), p.hour, p.minute, tz);
}

/** Le jour local de l'instant, à l'heure locale hh:mm. */
export function atLocalTime(d: Date, hhmm: string, tz = DEFAULT_TZ) {
  const [h, m] = hhmm.split(':').map(Number);
  const p = localParts(d, tz);
  return zoned(p.year, p.month, p.day, h, m, tz);
}

export const localWeekday = (d: Date, tz = DEFAULT_TZ) => localParts(d, tz).weekday;
export const localHour = (d: Date, tz = DEFAULT_TZ) => localParts(d, tz).hour;

export function fmtHm(d: Date, tz = DEFAULT_TZ) {
  const p = localParts(d, tz);
  return `${String(p.hour).padStart(2, '0')}:${String(p.minute).padStart(2, '0')}`;
}

export const fmtDayFr = (d: Date, tz = DEFAULT_TZ) => d.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', timeZone: tz });

/** Date locale AAAA-MM-JJ de l'instant dans le fuseau. */
export function localDateStr(d: Date, tz = DEFAULT_TZ) {
  const p = localParts(d, tz);
  return `${p.year}-${String(p.month).padStart(2, '0')}-${String(p.day).padStart(2, '0')}`;
}

/** Minuit local d'une date AAAA-MM-JJ. */
export function fromLocalDateStr(s: string, tz = DEFAULT_TZ) {
  const [y, m, d] = s.split('-').map(Number);
  return zoned(y, m, d, 0, 0, tz);
}

/** Nombre de jours calendaires entre deux dates AAAA-MM-JJ (b - a). */
export function daysBetween(a: string, b: string) {
  const [ya, ma, da] = a.split('-').map(Number);
  const [yb, mb, db] = b.split('-').map(Number);
  return Math.round((Date.UTC(yb, mb - 1, db) - Date.UTC(ya, ma - 1, da)) / 86400_000);
}

export const LOCAL_DATE_RE = /^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/;
