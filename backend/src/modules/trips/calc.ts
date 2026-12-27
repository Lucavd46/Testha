import { addLocalDays, atLocalTime, daysBetween, fmtDayFr, fmtHm, fromLocalDateStr, localDateStr } from '../../lib/tz';

/**
 * Voyage de plusieurs jours : enchaînement des étapes, nuits et trajets entre elles.
 *
 *  - calcul pur sur des instants : minuit et les changements d'heure ne faussent pas une durée ;
 *  - une durée inconnue (null) reste inconnue : elle est signalée, jamais comptée à zéro ;
 *  - chaque trajet entre deux étapes a une clé : seuls ceux dont la clé change sont recalculés.
 */
export interface Booking {
  state: 'booked' | 'to_book';
  ref: string | null;
  /** Horaires écrits sur le billet ou la réservation, gardés quand le plan change. */
  original?: { date: string; start: string; endDate: string; end: string } | null;
}
interface Base {
  id: string;
  date: string;
  title: string;
  address?: string | null;
  lat?: number | null;
  lon?: number | null;
  contact?: { name: string; phone: string | null } | null;
  note?: string | null;
  /** Depuis l'étape précédente, dit par la personne ; null : inconnu. */
  travelMinutes: number | null;
  /** Étape fixe : ne change pas de jour tant que la personne ne la libère pas. */
  fixed: boolean;
  booking?: Booking | null;
}
export type Item =
  | (Base & { kind: 'leg'; direction: 'out' | 'back' | 'local'; from: string; to: string; mode: string; start: string; endDate: string; end: string })
  /** `start` : chambre disponible ; `until` : dernière heure pour les clés (null : inconnue) ; `end` : départ le dernier jour. */
  | (Base & { kind: 'stay'; start: string; until: string | null; endDate: string; end: string })
  | (Base & { kind: 'activity'; start: string; end: string; placeId?: string | null; planId?: string | null })
  | (Base & { kind: 'assist'; start: string; end: string; who?: string | null });
export type Stay = Extract<Item, { kind: 'stay' }>;

export interface Link {
  /** Trajet stable : étape de départ, étape d'arrivée, jour. */
  id: string;
  key: string;
  minutes: number | null;
  basis: 'published' | 'declared' | 'unknown';
  text: string | null;
  at: string;
}
export interface TripContent {
  startsOn: string;
  endsOn: string;
  /** De la dernière gare à chez soi ; null : inconnu. */
  homeMinutes: number | null;
  marginMinutes: number;
  inCalendar: boolean;
  items: Item[];
  links: Link[];
}

export type IssueCode = 'late' | 'keys_late' | 'tight' | 'overlap' | 'no_stay' | 'two_stays' | 'no_return' | 'no_outbound' | 'travel_unknown' | 'home_unknown' | 'keys_unknown' | 'ticket_differs' | 'engagement';
export interface Issue {
  /** Stable d'un calcul à l'autre : dit si un problème est nouveau ou réglé. */
  id: string;
  code: IssueCode;
  level: 'blocking' | 'warning' | 'missing';
  date: string;
  itemIds: string[];
  text: string;
}
/** Une ligne de la journée. Heures en instants ; null quand elles dépendent d'une durée inconnue. */
export interface Step {
  kind: 'leave_home' | 'item' | 'check_in' | 'check_out' | 'to_stay' | 'home';
  itemId: string | null;
  title: string;
  startAt: string | null;
  endAt: string | null;
  /** Trajet qui précède cette ligne. */
  travel: { minutes: number | null; basis: Link['basis']; text: string | null } | null;
}
export interface Day {
  date: string;
  steps: Step[];
  stayId: string | null;
}

const MIN = 60_000;
const add = (d: Date, m: number) => new Date(d.getTime() + m * MIN);
const gap = (a: Date, b: Date) => Math.floor((b.getTime() - a.getTime()) / MIN);
export const nextDay = (day: string, n = 1) => {
  const d = new Date(`${day}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};
const at = (day: string, hm: string, tz: string) => atLocalTime(fromLocalDateStr(day, tz), hm, tz);
export const pretty = (d: Date, tz: string) => fmtHm(d, tz).replace(':', ' h ');
const dayText = (day: string, tz: string) => fmtDayFr(fromLocalDateStr(day, tz), tz);

/** Début et fin en instants. Une activité qui finit « 00:30 » finit le lendemain. */
export function span(i: Item, tz: string): { start: Date; end: Date } {
  const start = at(i.date, i.start, tz);
  if (i.kind === 'leg' || i.kind === 'stay') return { start, end: at(i.endDate, i.end, tz) };
  const end = at(i.date, i.end, tz);
  return { start, end: end > start ? end : addLocalDays(end, 1, tz) };
}
/** Dernière heure pour les clés le soir d'arrivée : « 00:30 » est la nuit qui suit. */
export function keysUntil(s: Stay, day: string, tz: string): Date | null {
  if (!s.until) return null;
  const t = at(day, s.until, tz);
  return s.until < s.start && s.until < '12:00' ? addLocalDays(t, 1, tz) : t;
}
export const stayOf = (items: Item[], night: string) => items.filter((i): i is Stay => i.kind === 'stay' && i.date <= night && night < i.endDate);

/** Une étape dans l'ordre du voyage, sans durée de trajet. `check_in` : clés ; `to_stay` : rentrer dormir ; `check_out` : quitter la chambre. */
export interface Node {
  kind: 'item' | 'check_in' | 'check_out' | 'to_stay';
  item: Item;
  day: string;
}
/** Trajet à connaître entre deux étapes. */
export interface Hop {
  id: string;
  from: Item | null;
  to: Item;
  /** Dernière heure sûre avant ce trajet : sert à chercher un horaire publié. */
  leaveAt: Date;
  said: number | null;
  key: string;
}

/** Ordre des étapes, jour par jour : les clés dès l'arrivée en ville, puis le retour à l'hébergement chaque soir. */
export function order(c: TripContent, tz: string): { date: string; stay: Stay | null; nodes: Node[] }[] {
  const timed = c.items.filter((i) => i.kind !== 'stay').map((i) => ({ i, ...span(i, tz) })).sort((a, b) => +a.start - +b.start || +a.end - +b.end);
  return Array.from({ length: Math.max(0, daysBetween(c.startsOn, c.endsOn)) + 1 }, (_, k) => {
    const date = nextDay(c.startsOn, k);
    const stay = stayOf(c.items, date)[0] ?? null;
    const before = stayOf(c.items, nextDay(date, -1))[0] ?? null;
    const today = timed.filter((t) => t.i.date === date).map((t) => t.i);
    const nodes: Node[] = today.map((item) => ({ kind: 'item', item, day: date }));
    if (stay && stay.id !== before?.id) {
      const leg = today.map((i) => i.kind).lastIndexOf('leg');
      nodes.splice(leg >= 0 ? leg + 1 : nodes.length, 0, { kind: 'check_in', item: stay, day: date });
    }
    if (before && before.id !== stay?.id) nodes.unshift({ kind: 'check_out', item: before, day: date });
    const last = nodes[nodes.length - 1];
    if (stay && last && last.item.id !== stay.id) nodes.push({ kind: 'to_stay', item: stay, day: date });
    return { date, stay, nodes };
  });
}

const where = (i: Item | null) => (i ? [i.id, i.lat ?? null, i.lon ?? null, i.kind === 'leg' ? i.to : (i.address ?? null)] : null);
export function hopsOf(c: TripContent, tz: string): Hop[] {
  const out: Hop[] = [];
  let from: Item | null = null;
  let leaveAt: Date | null = null;
  for (const d of order(c, tz)) {
    for (const n of d.nodes) {
      const s = span(n.item, tz);
      // Quitter la chambre n'est pas un trajet : on part de là.
      if (n.kind !== 'check_out' && from?.id !== n.item.id) {
        const at0: Date = leaveAt ?? s.start;
        out.push({ id: `${from?.id ?? 'home'}>${n.item.id}@${n.day}`, from, to: n.item, leaveAt: at0, said: n.item.travelMinutes, key: JSON.stringify([where(from), where(n.item), n.item.travelMinutes, at0.toISOString()]) });
      }
      from = n.item;
      leaveAt = n.kind === 'item' ? s.end : n.kind === 'check_in' ? at(n.day, n.item.start, tz) : null;
    }
    // La nuit remet l'horloge à zéro : le matin, rien ne presse avant la première étape.
    leaveAt = null;
  }
  return out;
}

const hm = (m: number) => (m < 60 ? `${m} min` : `${Math.floor(m / 60)} h${m % 60 ? ` ${String(m % 60).padStart(2, '0')}` : ''}`);
/** Chronologie et problèmes, à partir de trajets déjà connus. */
export function evaluate(c: TripContent, tz: string, busy: { title: string; startAt: Date; endAt: Date }[] = []): { days: Day[]; issues: Issue[]; leaveHome: string | null; home: string | null } {
  const links = new Map(c.links.map((l) => [l.id, l]));
  const issues: Issue[] = [];
  const say = (code: IssueCode, level: Issue['level'], date: string, items: (Item | null)[], text: string) => {
    const itemIds = items.filter((x): x is Item => !!x).map((x) => x.id);
    issues.push({ id: `${code}:${date}:${itemIds.join('+')}`, code, level, date, itemIds, text });
  };
  const days: Day[] = [];
  let from: Item | null = null;
  let leaveHome: Date | null = null;
  let first = true;
  for (const d of order(c, tz)) {
    const steps: Step[] = [];
    // Fin de l'étape précédente ; null : inconnue, ou nuit entre les deux.
    let clock: Date | null = null;
    let started = false;
    const push = (kind: Step['kind'], item: Item | null, title: string, s: Date | null, e: Date | null, l: Link | null) =>
      steps.push({ kind, itemId: item?.id ?? null, title, startAt: s?.toISOString() ?? null, endAt: e?.toISOString() ?? null, travel: l && { minutes: l.minutes, basis: l.basis, text: l.text } });
    for (const n of d.nodes) {
      const s = span(n.item, tz);
      const same = from?.id === n.item.id;
      const link: Link | null = n.kind === 'check_out' || same ? null : (links.get(`${from?.id ?? 'home'}>${n.item.id}@${n.day}`) ?? { id: '', key: '', minutes: null, basis: 'unknown', text: null, at: '' });
      const travel = same ? 0 : (link?.minutes ?? null);
      if (n.kind === 'item') {
        if (first) {
          leaveHome = travel == null ? null : add(s.start, -(travel + c.marginMinutes));
          push('leave_home', null, 'Partir de chez vous', leaveHome, null, null);
          if (travel == null) say('travel_unknown', 'missing', n.day, [n.item], `De chez vous à « ${n.item.title} » : durée à préciser.`);
        } else if (clock && clock > s.start) say('overlap', 'blocking', n.day, [from, n.item], `« ${n.item.title} » commence à ${pretty(s.start, tz)}, avant la fin de l’étape précédente (${pretty(clock, tz)}).`);
        else if (travel == null) say('travel_unknown', 'missing', n.day, [from, n.item], `Trajet jusqu’à « ${n.item.title} » : durée à préciser.`);
        else if (clock) {
          const slack = gap(clock, s.start) - travel;
          if (slack < 0) say('late', 'blocking', n.day, [from, n.item], `Il manque ${hm(-slack)} pour rejoindre « ${n.item.title} » à ${pretty(s.start, tz)}.`);
          else if (slack < c.marginMinutes) say('tight', 'warning', n.day, [from, n.item], `${hm(slack)} de marge avant « ${n.item.title} », pour ${hm(c.marginMinutes)} souhaitées.`);
        }
        push('item', n.item, n.item.title, s.start, s.end, link);
        clock = s.end;
        const o = n.item.booking?.original;
        if (o) say('ticket_differs', 'warning', n.day, [n.item], `« ${n.item.title} » : le billet reste à ses heures d’origine (${o.start.replace(':', ' h ')} à ${o.end.replace(':', ' h ')}${o.date !== n.item.date ? `, ${dayText(o.date, tz)}` : ''}). Rien n’a été échangé.`);
      } else if (n.kind === 'check_in') {
        const stay = n.item as Stay;
        const open = at(n.day, stay.start, tz);
        const arrive: Date | null = clock ? (travel == null ? null : add(clock, travel)) : started ? null : open;
        const until = keysUntil(stay, n.day, tz);
        if (clock && travel == null) say('travel_unknown', 'missing', n.day, [from, stay], `Trajet jusqu’à « ${stay.title} » : durée à préciser.`);
        // Déjà trop tard avant même le trajet : c'est sûr, durée connue ou non.
        const known = arrive ?? clock;
        if (until && known && known > until) say('keys_late', 'blocking', n.day, [from, stay], `Arrivée à « ${stay.title} » ${arrive ? 'vers' : 'après'} ${pretty(known, tz)}, après la dernière heure pour les clés (${pretty(until, tz)}).`);
        else if (!until) say('keys_unknown', 'missing', n.day, [stay], `Dernière heure pour les clés de « ${stay.title} » : à demander.`);
        const got: Date | null = arrive && (arrive < open ? open : arrive);
        push('check_in', stay, `Clés : ${stay.title}`, arrive, got, link);
        clock = got;
      } else if (n.kind === 'check_out') push('check_out', n.item, `Quitter : ${n.item.title}`, null, s.end, null);
      else {
        const arrive: Date | null = clock && travel != null ? add(clock, travel) : null;
        if (travel == null) say('travel_unknown', 'missing', n.day, [from, n.item], `Trajet pour rentrer à « ${n.item.title} » : durée à préciser.`);
        push('to_stay', n.item, `Rentrer : ${n.item.title}`, clock, arrive, link);
        clock = arrive;
      }
      if (n.kind === 'item') first = false;
      started = true;
      from = n.item;
    }
    days.push({ date: d.date, steps, stayId: d.stay?.id ?? null });
  }

  // ── Nuits, aller et retour ──
  const legs = c.items.filter((i) => i.kind === 'leg').map((i) => ({ i, ...span(i, tz) }));
  for (let day = c.startsOn; day < c.endsOn; day = nextDay(day)) {
    const tonight = stayOf(c.items, day);
    // Un trajet de nuit tient lieu d'hébergement.
    const asleep = legs.some((l) => l.i.date <= day && l.i.kind === 'leg' && l.i.endDate > day);
    if (!tonight.length && !asleep) say('no_stay', 'missing', day, [], `Aucun hébergement pour la nuit du ${dayText(day, tz)}.`);
    if (tonight.length > 1) say('two_stays', 'warning', day, tonight, `Deux hébergements pour la nuit du ${dayText(day, tz)}.`);
  }
  if (!legs.some((l) => l.i.kind === 'leg' && l.i.direction === 'out')) say('no_outbound', 'missing', c.startsOn, [], 'Trajet aller : à ajouter.');
  const back = legs.filter((l) => l.i.kind === 'leg' && l.i.direction === 'back').sort((a, b) => +b.end - +a.end)[0];
  let home: Date | null = null;
  if (!back) say('no_return', 'missing', c.endsOn, [], 'Trajet retour jusqu’à chez vous : à ajouter.');
  else {
    home = c.homeMinutes == null ? null : add(back.end, c.homeMinutes);
    if (!home) say('home_unknown', 'missing', c.endsOn, [back.i], 'De la dernière arrivée à chez vous : durée à préciser.');
    days[days.length - 1].steps.push({ kind: 'home', itemId: null, title: 'Arriver chez vous', startAt: home?.toISOString() ?? null, endAt: null, travel: { minutes: c.homeMinutes, basis: c.homeMinutes == null ? 'unknown' : 'declared', text: null } });
  }

  // ── Ce qui est déjà dans le planning n'est jamais déplacé ──
  const begin = leaveHome ?? at(c.startsOn, '00:00', tz);
  const finish = home ?? back?.end ?? at(nextDay(c.endsOn), '00:00', tz);
  for (const b of busy.filter((x) => x.startAt < finish && x.endAt > begin).slice(0, 8)) {
    const day = localDateStr(b.startAt, tz);
    issues.push({ id: `engagement:${day}:${b.title}:${fmtHm(b.startAt, tz)}`, code: 'engagement', level: 'warning', date: day, itemIds: [], text: `« ${b.title} », ${dayText(day, tz)} à ${pretty(b.startAt, tz)}, tombe pendant le voyage. Rien n’est déplacé.` });
  }
  const rank = { blocking: 0, warning: 1, missing: 2 };
  issues.sort((a, b) => rank[a.level] - rank[b.level] || a.date.localeCompare(b.date));
  return { days, issues, leaveHome: leaveHome?.toISOString() ?? null, home: home?.toISOString() ?? null };
}
