import { fmtHm, localDateStr, localParts } from '../../lib/tz';

/** Portes d'un lieu, une par une, et chemins entre l'arrêt, la porte et la salle. Un tronçon inconnu reste inconnu. */
export const SOURCES = { seen: 'Vu sur place', phone: 'Le lieu, par téléphone', email: 'Le lieu, par écrit', website: 'Site du lieu', photo: 'Photo ou plan', other: 'Autre source', feed: 'Données ouvertes' } as const;
export type Source = keyof typeof SOURCES;
export type Way = 'out' | 'back';
export interface Proof { source: Source; on: string; validUntil: string | null; note: string | null }
export interface Hours { days: number[]; from: string; to: string }
export interface Door extends Proof {
  id: string;
  label: string;
  /** Sens de passage du public. */
  use: 'both' | 'in' | 'out';
  /** null : horaires inconnus ; [] : toujours ouverte. */
  hours: Hours[] | null;
  /** null : inconnu ; 0 : aucune marche. */
  steps: number | null;
  sillCm: number | null;
  widthCm: number | null;
  slopePct: number | null;
  worksUntil: string | null;
  meeting: string | null;
  readOnly?: boolean;
}
export interface Section { text: string; minutes: number | null; stepFree: 'yes' | 'no' | null; landmark: string | null; indoor: boolean }
/** `end` : un arrêt, ou « inside » pour la salle. `way` : décrit pour un seul sens, ou les deux. */
export interface Leg extends Proof { id: string; doorId: string; end: string; way: 'both' | Way; sections: Section[]; readOnly?: boolean }
export interface Stop { id: string; label: string; readOnly?: boolean }
export interface Content { stops: Stop[]; doors: Door[]; legs: Leg[] }
export interface Needs { stepFree: boolean; maxStepCm: number | null; minDoorWidthCm: number | null }
export type State = 'ok' | 'no' | 'unknown';
export interface Check { state: State; text: string }

/** Au-delà, une information sur une porte ou un chemin est à redemander. */
export const VALID_DAYS = 180;
const plus = (day: string, n: number) => new Date(Date.parse(`${day}T00:00:00Z`) + n * 864e5).toISOString().slice(0, 10);
export const lastDay = (p: Proof) => { const d = plus(p.on, VALID_DAYS); return p.validUntil && p.validUntil < d ? p.validUntil : d; };
const cm = (n: number) => `${String(n).replace('.', ',')} cm`;
const frDay = (d: string) => new Date(`${d}T12:00:00Z`).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long', timeZone: 'UTC' });
const hm = (s: string) => s.replace(':', ' h ').replace(/^0(\d)/, '$1').replace(/ 00$/, '');

function opening(d: Door, at: Date, tz: string): Check {
  if (d.hours === null) return { state: 'unknown', text: 'Horaires inconnus' };
  if (!d.hours.length) return { state: 'ok', text: 'Toujours ouverte' };
  // localParts compte dimanche 0 ; une plage le note 7.
  const weekday = localParts(at, tz).weekday || 7, now = fmtHm(at, tz), before = weekday === 1 ? 7 : weekday - 1;
  const inside = (h: Hours) => (h.from < h.to ? h.days.includes(weekday) && now >= h.from && now < h.to : (h.days.includes(weekday) && now >= h.from) || (h.days.includes(before) && now < h.to));
  const open = d.hours.find(inside);
  if (open) return { state: 'ok', text: `Ouverte jusqu’à ${hm(open.to)}` };
  const today = d.hours.filter((h) => h.days.includes(weekday));
  const closed = today.filter((h) => h.to <= now && h.from < h.to).at(-1);
  return { state: 'no', text: closed ? `Fermée depuis ${hm(closed.to)}` : today.length ? `Ouvre à ${hm(today[0].from)}` : 'Fermée ce jour-là' };
}

export function checkDoor(d: Door, way: Way, at: Date, tz: string, n: Needs): Check[] {
  const day = localDateStr(at, tz);
  const out: Check[] = [];
  const until = lastDay(d);
  if (day > until) out.push({ state: 'unknown', text: `Information à redemander : valable jusqu’au ${frDay(until)}` });
  if ((way === 'out' && d.use === 'out') || (way === 'back' && d.use === 'in')) out.push({ state: 'no', text: way === 'out' ? 'Sortie seulement' : 'Entrée seulement' });
  if (d.worksUntil && day <= d.worksUntil) out.push({ state: 'no', text: `Travaux annoncés jusqu’au ${frDay(d.worksUntil)}` });
  out.push(opening(d, at, tz));
  // Une seule marche mesurée, plus basse que la limite de la personne : elle passe.
  const small = d.steps === 1 && d.sillCm != null && n.maxStepCm != null && d.sillCm <= n.maxStepCm;
  if (d.steps === null) out.push({ state: n.stepFree ? 'unknown' : 'ok', text: 'Marches : inconnu' });
  else if (d.steps === 0) out.push({ state: 'ok', text: 'Sans marche' });
  else out.push({ state: n.stepFree && !small ? 'no' : 'ok', text: d.steps === 1 ? 'Une marche' : `${d.steps} marches` });
  if (d.sillCm != null) out.push({ state: n.maxStepCm != null && d.sillCm > n.maxStepCm ? 'no' : 'ok', text: `Seuil de ${cm(d.sillCm)}` });
  if (d.widthCm != null) out.push({ state: n.minDoorWidthCm != null && d.widthCm < n.minDoorWidthCm ? 'no' : 'ok', text: `Passage de ${cm(d.widthCm)}` });
  else if (n.minDoorWidthCm != null) out.push({ state: 'unknown', text: 'Largeur inconnue' });
  // Aucune limite de pente dans le profil : l'information est montrée, la personne juge.
  if (d.slopePct != null) out.push({ state: 'ok', text: `Pente de ${String(d.slopePct).replace('.', ',')} %` });
  return out;
}

export const worst = (s: State[]): State => (s.includes('no') ? 'no' : s.includes('unknown') ? 'unknown' : 'ok');
export interface Line { state: State; text: string; minutes: number | null; landmark: string | null; kind: 'walk' | 'door' | 'gap' }

function walk(leg: Leg | undefined, way: Way, gap: string, day: string, n: Needs): Line[] {
  if (!leg || !leg.sections.length) return [{ state: 'unknown', text: gap, minutes: null, landmark: null, kind: 'gap' }];
  // Décrit à l'aller seulement : relu à l'envers, et c'est dit.
  const list = way === 'back' && leg.way !== 'back' ? [...leg.sections].reverse().map((s) => ({ ...s, text: `En sens inverse : ${s.text}` })) : leg.sections;
  const old = day > lastDay(leg);
  return list.map((s) => ({
    state: s.stepFree === 'no' && n.stepFree ? 'no' : old || (s.stepFree === null && n.stepFree) ? 'unknown' : 'ok',
    text: `${s.text}${s.stepFree === 'no' ? ' (marches)' : s.stepFree === null ? ' (marches : inconnu)' : ''}${old ? ' (information ancienne)' : ''}`,
    minutes: s.minutes, landmark: s.landmark, kind: 'walk',
  }));
}

export interface Option { doorId: string; door: string; stopId: string | null; state: State; reasons: string[]; lines: Line[]; minutes: number | null }
/** Un sens, une heure : chaque porte est jugée avec son chemin. L'aller ne prouve rien pour le retour. */
export function route(c: Content, way: Way, at: Date, tz: string, n: Needs) {
  const day = localDateStr(at, tz);
  const stops: (Stop | null)[] = c.stops.length ? c.stops : [null];
  const options: Option[] = c.doors.flatMap((d) => stops.map((stop): Option => {
    const pick = (end: string) => c.legs.find((l) => l.doorId === d.id && l.end === end && l.way === way) ?? c.legs.find((l) => l.doorId === d.id && l.end === end && l.way === 'both') ?? undefined;
    const checks = checkDoor(d, way, at, tz, n);
    const door: Line = { state: worst(checks.map((x) => x.state)), text: `${d.label} : ${checks.map((x) => x.text.charAt(0).toLowerCase() + x.text.slice(1)).join(', ')}`, minutes: null, landmark: d.meeting ? `Rendez-vous : ${d.meeting}` : null, kind: 'door' };
    const outside = walk(stop ? pick(stop.id) : undefined, way, stop ? `Chemin non renseigné entre « ${stop.label} » et « ${d.label} »` : 'Aucun arrêt renseigné', day, n);
    const indoor = walk(pick('inside'), way, `Chemin non renseigné entre « ${d.label} » et la salle`, day, n);
    const lines = way === 'out' ? [...outside, door, ...indoor] : [...indoor, door, ...outside];
    const walks = lines.filter((l) => l.kind !== 'door');
    const reasons = [...checks.filter((x) => x.state !== 'ok').map((x) => x.text), ...walks.filter((l) => l.state !== 'ok').map((l) => l.text)];
    return { doorId: d.id, door: d.label, stopId: stop?.id ?? null, state: worst(lines.map((l) => l.state)), reasons, lines, minutes: walks.every((l) => l.minutes != null) ? walks.reduce((s, l) => s + l.minutes!, 0) : null };
  }));
  const rank = { ok: 0, unknown: 1, no: 2 };
  // À état égal : le moins d'inconnues, puis le plus court ; une durée inconnue passe après.
  options.sort((a, b) => rank[a.state] - rank[b.state] || a.reasons.length - b.reasons.length || (a.minutes ?? 1e6) - (b.minutes ?? 1e6));
  const best = options.find((o) => o.state === 'ok') ?? null;
  const time = hm(fmtHm(at, tz)), name = way === 'out' ? 'aller' : 'retour';
  return {
    way, at: at.toISOString(), time, state: best ? ('ok' as const) : options.some((o) => o.state === 'unknown') || !options.length ? ('unknown' as const) : ('no' as const),
    title: best ? `${way === 'out' ? 'Aller' : 'Retour'} confirmé à ${time}` : `Aucun ${name} confirmé à ${time}`,
    text: best ? `${best.door}${best.minutes != null ? `, ${best.minutes} min à pied` : ', durée à pied inconnue'}` : !options.length ? 'Ajoutez les portes que vous connaissez.' : options.some((o) => o.state === 'unknown') ? 'Des informations manquent. Voyez porte par porte ce qui reste à demander.' : 'Aucune porte connue ne convient à cette heure.',
    best, options,
  };
}
