import { addLocalDays, atLocalTime, localParts, startOfLocalDay } from '../../lib/tz';

/**
 * Horaires d'ouverture publiés (syntaxe OpenStreetMap), limités aux formes simples :
 * « Mo-Fr 09:00-12:00,14:00-18:00; Sa 10:00-02:00; Su off », « 10:00-18:00 », « 24/7 ».
 * Toute autre forme (saisons, semaines, commentaires) et les jours fériés donnent null : inconnu, jamais deviné.
 */
const DAYS = ['Su', 'Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa'];
type Range = { from: string; to: string };
const TIME = '([01]?\\d|2[0-4]):([0-5]\\d)';

function daysOf(text: string): number[] | null {
  const out: number[] = [];
  for (const part of text.split(',')) {
    const [a, b, extra] = part.trim().split('-').map((d) => DAYS.indexOf(d));
    if (extra !== undefined || a < 0 || b === -1) return null;
    if (b === undefined) out.push(a);
    else for (let d = a; ; d = (d + 1) % 7) {
      out.push(d);
      if (d === b) break;
    }
  }
  return out;
}

/** Plages par jour de la semaine (0 = dimanche), ou null si le texte n'est pas compris en entier. */
export function parseHours(text: string): (Range[] | null)[] | '24/7' | null {
  const clean = text.trim();
  if (clean === '24/7') return '24/7';
  // null pour un jour dont la source ne parle pas : la convention OpenStreetMap le dit fermé, on le garde inconnu.
  const week: (Range[] | null)[] = Array.from({ length: 7 }, () => null);
  let any = false;
  for (const rule of clean.split(';').map((r) => r.trim()).filter(Boolean)) {
    if (/^PH( (off|closed))?$/.test(rule)) continue;
    const m = rule.match(/^((?:Mo|Tu|We|Th|Fr|Sa|Su)(?:[-,](?:Mo|Tu|We|Th|Fr|Sa|Su))*)?\s*(.+)$/);
    if (!m) return null;
    const days = m[1] ? daysOf(m[1]) : [0, 1, 2, 3, 4, 5, 6];
    if (!days) return null;
    let ranges: Range[];
    if (/^(off|closed)$/.test(m[2])) ranges = [];
    else {
      ranges = [];
      for (const r of m[2].split(',')) {
        const t = r.trim().match(new RegExp(`^${TIME}-${TIME}$`));
        if (!t) return null;
        ranges.push({ from: `${t[1].padStart(2, '0')}:${t[2]}`, to: `${t[3].padStart(2, '0')}:${t[4]}` });
      }
    }
    for (const d of days) week[d] = ranges;
    any = true;
  }
  return any ? week : null;
}

/** Jours fériés nationaux : la source ne dit presque jamais ce qui s'y passe. */
export function isHoliday(d: Date, tz: string) {
  const { year, month, day } = localParts(d, tz);
  if (['1-1', '5-1', '5-8', '7-14', '8-15', '11-1', '11-11', '12-25'].includes(`${month}-${day}`)) return true;
  // Pâques (algorithme de Meeus), puis lundi de Pâques, Ascension et lundi de Pentecôte.
  const a = year % 19, b = Math.floor(year / 100), c = year % 100;
  const h = (19 * a + b - Math.floor(b / 4) - Math.floor((b - Math.floor((b + 8) / 25) + 1) / 3) + 15) % 30;
  const l = (32 + 2 * (b % 4) + 2 * Math.floor(c / 4) - h - (c % 4)) % 7;
  const n = h + l - 7 * Math.floor((a + 11 * h + 22 * l) / 451) + 114;
  const easter = Date.UTC(year, Math.floor(n / 31) - 1, (n % 31) + 1);
  return [1, 39, 50].some((x) => easter + x * 86400_000 === Date.UTC(year, month - 1, day));
}

export type Opening = { state: 'open' | 'closed' | 'closes_during' | 'unknown'; until: Date | null };
/** Le lieu est-il ouvert de l'arrivée au départ ? */
export function openingAt(text: string | null | undefined, arrive: Date, leave: Date, tz: string): Opening {
  const unknown: Opening = { state: 'unknown', until: null };
  const week = text ? parseHours(text) : null;
  if (!week) return unknown;
  if (week === '24/7') return { state: 'open', until: null };
  const today = startOfLocalDay(arrive, tz);
  if (isHoliday(today, tz)) return unknown;
  let until: Date | null = null;
  for (const back of [1, 0]) {
    // La veille aussi : « 18:00-02:00 » déborde sur le lendemain.
    const day = addLocalDays(today, -back, tz);
    const ranges = week[localParts(day, tz).weekday];
    if (!ranges) {
      if (!back) return unknown;
      continue;
    }
    for (const r of ranges) {
      const from = atLocalTime(day, r.from, tz);
      const to = r.to === '24:00' ? addLocalDays(day, 1, tz) : r.to <= r.from ? atLocalTime(addLocalDays(day, 1, tz), r.to, tz) : atLocalTime(day, r.to, tz);
      if (from <= arrive && arrive < to && (!until || to > until)) until = to;
    }
  }
  if (!until) return { state: 'closed', until: null };
  return { state: until < leave ? 'closes_during' : 'open', until };
}
