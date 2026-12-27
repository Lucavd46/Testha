import type { EventCategory } from '@prisma/client';
import type { AgendaItem } from './agenda';

/**
 * iCalendar (RFC 5545) : export d'un agenda et lecture simple d'un fichier importé.
 * L'import ne lit que les événements ponctuels (VEVENT sans RRULE) ; les événements récurrents
 * sont comptés et signalés comme non importés plutôt que dépliés approximativement.
 */
/** Un seul élément, copié une fois. `SEQUENCE` augmente à chaque export : un agenda qui a déjà cet UID remplace l'ancien. */
export function buildItemIcs(i: { id: string; title: string; startAt: Date; endAt: Date; location: string | null }, now = new Date()) {
  return [
    'BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//UNLIMITED//Freedom Life//FR', 'CALSCALE:GREGORIAN', 'METHOD:PUBLISH',
    'BEGIN:VEVENT', `UID:${itemUid(i.id)}`, `DTSTAMP:${utc(now)}`, `SEQUENCE:${Math.floor(now.getTime() / 60_000)}`, `DTSTART:${utc(i.startAt)}`, `DTEND:${utc(i.endAt)}`,
    `SUMMARY:${esc(i.title)}`, ...(i.location ? [`LOCATION:${esc(i.location)}`] : []), 'TRANSP:OPAQUE', 'CLASS:PRIVATE', 'END:VEVENT', 'END:VCALENDAR',
  ].map(fold).join('\r\n') + '\r\n';
}
/** Le même d'un export à l'autre, même si l'heure change. */
export const itemUid = (id: string) => `${id.replace(/[^\w:.-]/g, '')}@unlimited`;

const esc = (s: string) => s.replace(/\\/g, '\\\\').replace(/;/g, '\\;').replace(/,/g, '\\,').replace(/\r?\n/g, '\\n');
const utc = (d: Date) => d.toISOString().replace(/[-:]/g, '').replace(/\.\d{3}/, '');

function fold(line: string) {
  const out: string[] = [];
  let rest = line;
  while (Buffer.byteLength(rest, 'utf8') > 75) {
    let cut = 74;
    while (Buffer.byteLength(rest.slice(0, cut), 'utf8') > 74) cut--;
    // Ne jamais couper un emoji en deux : il deviendrait illisible.
    if (/[\uD800-\uDBFF]/.test(rest[cut - 1])) cut--;
    out.push(rest.slice(0, cut));
    rest = ` ${rest.slice(cut)}`;
  }
  out.push(rest);
  return out.join('\r\n');
}

export interface IcsOptions {
  name: string;
  /** busy : « Occupé » sans titre ; titles : titres visibles */
  detail: 'busy' | 'titles';
  includeLocation?: boolean;
}

export function buildIcs(items: AgendaItem[], opts: IcsOptions, now = new Date()) {
  const lines = ['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//UNLIMITED//Freedom Life//FR', 'CALSCALE:GREGORIAN', 'METHOD:PUBLISH', `X-WR-CALNAME:${esc(opts.name)}`];
  for (const i of items) {
    if (i.kind === 'prep') continue;
    lines.push(
      'BEGIN:VEVENT',
      `UID:${itemUid(i.id)}`,
      `DTSTAMP:${utc(now)}`,
      `DTSTART:${utc(i.startAt)}`,
      `DTEND:${utc(i.endAt)}`,
      `SUMMARY:${esc(opts.detail === 'titles' ? i.title : 'Occupé')}`,
      ...(opts.detail === 'titles' && opts.includeLocation && i.location ? [`LOCATION:${esc(i.location)}`] : []),
      'TRANSP:OPAQUE',
      'CLASS:PRIVATE',
      'END:VEVENT',
    );
  }
  lines.push('END:VCALENDAR');
  return lines.map(fold).join('\r\n') + '\r\n';
}

export interface ParsedIcsEvent {
  uid: string | null;
  title: string;
  startAt: Date;
  endAt: Date;
  location: string | null;
  allDay: boolean;
}

// En une seule passe : « \\n » est une barre oblique suivie d'un n, pas un retour à la ligne.
const unesc = (s: string) => s.replace(/\\([nN,;\\])/g, (_, c: string) => (c === 'n' || c === 'N' ? '\n' : c));

/** Durée RFC 5545 (ex. PT1H30M, P1D, P2W) en millisecondes ; null si absente ou illisible. */
function parseDuration(value?: string) {
  const m = /^\+?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$/.exec(value?.trim() ?? '');
  if (!m) return null;
  const [w, d, h, min, s] = m.slice(1).map((n) => Number(n ?? 0));
  return ((((w * 7 + d) * 24 + h) * 60 + min) * 60 + s) * 1000 || null;
}

function parseDate(value: string, params: string): { date: Date; allDay: boolean } | null {
  const v = value.trim();
  if (/VALUE=DATE(?!-)/i.test(params) || /^\d{8}$/.test(v)) {
    const m = /^(\d{4})(\d{2})(\d{2})$/.exec(v);
    if (!m) return null;
    return { date: new Date(Date.UTC(+m[1], +m[2] - 1, +m[3])), allDay: true };
  }
  const m = /^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(Z?)$/.exec(v);
  if (!m) return null;
  const [y, mo, d, h, mi, s] = [+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +m[6]];
  if (m[7] === 'Z') return { date: new Date(Date.UTC(y, mo, d, h, mi, s)), allDay: false };
  // Heure locale (TZID ou flottante) : interprétée dans le fuseau du profil par l'appelant.
  return { date: new Date(Date.UTC(y, mo, d, h, mi, s)), allDay: false };
}

const tzid = (params: string) => /TZID=("?)([^;:"]+)\1/i.exec(params)?.[2];

/** `toInstant` convertit une heure locale « naïve » (lue comme UTC) en instant, dans le TZID indiqué ou le fuseau du profil. */
export function parseIcs(text: string, toInstant: (naiveUtc: Date, tzid?: string) => Date) {
  const raw = text.replace(/\r\n[ \t]/g, '').replace(/\n[ \t]/g, '').split(/\r?\n/);
  const events: ParsedIcsEvent[] = [];
  let recurring = 0;
  let invalid = 0;
  let cur: Record<string, { value: string; params: string }> | null = null;
  let nested = 0;
  for (const line of raw) {
    if (line === 'BEGIN:VEVENT') { cur = {}; nested = 0; continue; }
    // Une alarme (VALARM) dans l'événement a ses propres UID, SUMMARY ou DURATION : ils ne le décrivent pas.
    if (cur && line !== 'END:VEVENT' && /^(BEGIN|END):/.test(line)) { nested += line.startsWith('BEGIN') ? 1 : -1; continue; }
    if (line === 'END:VEVENT') {
      if (cur) {
        if (cur.RRULE || cur.RDATE) recurring++;
        else {
          const s = cur.DTSTART ? parseDate(cur.DTSTART.value, cur.DTSTART.params) : null;
          const e = cur.DTEND ? parseDate(cur.DTEND.value, cur.DTEND.params) : null;
          if (!s) invalid++;
          else {
            const startAt = s.allDay || !/Z$/.test(cur.DTSTART.value.trim()) ? toInstant(s.date, tzid(cur.DTSTART.params)) : s.date;
            let endAt = e ? (e.allDay || !/Z$/.test(cur.DTEND!.value.trim()) ? toInstant(e.date, tzid(cur.DTEND!.params)) : e.date) : new Date(startAt.getTime() + (parseDuration(cur.DURATION?.value) ?? (s.allDay ? 86400_000 : 3600_000)));
            if (endAt <= startAt) endAt = new Date(startAt.getTime() + 3600_000);
            const title = unesc(cur.SUMMARY?.value ?? '').trim().slice(0, 120) || 'Événement importé';
            events.push({ uid: cur.UID?.value.trim().slice(0, 200) ?? null, title, startAt, endAt, location: cur.LOCATION ? unesc(cur.LOCATION.value).trim().slice(0, 200) || null : null, allDay: s.allDay });
          }
        }
      }
      cur = null;
      continue;
    }
    if (!cur || nested > 0) continue;
    const idx = line.indexOf(':');
    if (idx < 0) continue;
    const [name, ...params] = line.slice(0, idx).split(';');
    cur[name.toUpperCase()] = { value: line.slice(idx + 1), params: params.join(';') };
  }
  return { events, recurring, invalid };
}

export const IMPORT_CATEGORY: EventCategory = 'PERSONAL';
