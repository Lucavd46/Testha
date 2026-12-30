import { addLocalDays, atLocalTime, fmtHm, isoInZone } from '../../lib/tz';
import type { TravelEstimate } from '../move/service';
import type { Journey } from '../move/transit';

/**
 * Chronologie porte à porte d'une sortie (« Vérifier ma sortie »).
 *
 *  - `null` veut dire « inconnu », 0 veut dire « aucun temps » : les deux ne se confondent jamais ;
 *  - chaque segment dit d'où vient sa durée : horaires publiés, estimation, réponse de la personne, valeur par défaut ;
 *  - tous les calculs se font sur des instants : minuit et les changements d'heure ne changent pas une durée.
 */
export interface DoorSettings {
  /** Heure de sortie du lieu (HH:MM) ; absente : fin prévue de la sortie. */
  leaveAt?: string | null;
  homeToStopMinutes?: number | null;
  stopToHomeMinutes?: number | null;
  /** Durée d'un trajet sans transport en commun, dite par la personne. */
  tripMinutes?: number | null;
  settleMinutes?: number | null;
  connectionMinutes?: number | null;
  /** Marge souhaitée avant l'heure limite de retour. */
  comfortMinutes?: number | null;
  /** Heure limite d'arrivée à destination (HH:MM). */
  arriveBy?: string | null;
  /** Heure limite de retour chez soi (HH:MM). Absente : celle du profil ; null : aucune. */
  returnBy?: string | null;
  /** Retour sans transport publié. Absente : même durée que l'aller ; null : inconnue. */
  tripBackMinutes?: number | null;
  /** Préparation, pour cette sortie seulement. Absente : celle du profil. */
  prepMinutes?: number | null;
  /** Arrêts et noms choisis à la main quand on ne part pas de chez soi, ou que l'on rentre ailleurs. */
  departStopId?: string | null;
  returnStopId?: string | null;
  departLabel?: string | null;
  returnLabel?: string | null;
}

export type Basis = 'published' | 'estimated' | 'declared' | 'default' | 'unknown';
export type SegmentKind = 'home_stop' | 'walk' | 'wait' | 'ride' | 'transfer' | 'settle' | 'activity' | 'trip' | 'stop_home';
export interface Segment {
  kind: SegmentKind;
  way: 'outbound' | 'stay' | 'inbound';
  label: string;
  /** Null quand la durée est inconnue : aucune heure n'est alors inventée. */
  from: string | null;
  to: string | null;
  minutes: number | null;
  basis: Basis;
  /** Trajet en véhicule : ligne et identifiants des arrêts, pour recalculer la suite en cours de sortie. */
  ride?: { line: string; from: string; to: string };
}
export type ReturnState = 'none' | 'ok' | 'short' | 'late' | 'unknown';
export interface DoorToDoor {
  segments: Segment[];
  /** Départ de chez soi ; null si le temps jusqu'à l'arrêt est inconnu. */
  leaveHome: string | null;
  /** Départ de l'arrêt habituel, quand un trajet est calculé. */
  leaveStop: string | null;
  arriveVenue: string | null;
  leaveVenue: string;
  /** Dernière heure pour quitter le lieu en respectant l'heure limite et la marge souhaitée. */
  latestExit: string | null;
  backAtStop: string | null;
  home: string | null;
  deadline: string | null;
  marginMinutes: number | null;
  comfortMinutes: number | null;
  missingMinutes: number | null;
  overrunMinutes: number | null;
  state: ReturnState;
  /** Point de retour choisi à la main ; absent : chez soi. */
  returnTo?: string;
  leaveFrom?: string;
}

const addMin = (iso: string | Date, m: number) => new Date(new Date(iso).getTime() + m * 60_000);
const minutesBetween = (a: string | Date, b: string | Date) => Math.floor((new Date(b).getTime() - new Date(a).getTime()) / 60_000);

/** HH:MM de la soirée, après `start` : « 00:30 » est le lendemain. */
export function afterStart(hhmm: string, start: Date, tz: string) {
  const t = atLocalTime(start, hhmm, tz);
  return t <= start ? atLocalTime(addLocalDays(start, 1, tz), hhmm, tz) : t;
}
/** HH:MM au plus près avant `start` : pour un début à 00:30, « 23:45 » est la veille. */
export function beforeStart(hhmm: string, start: Date, tz: string) {
  const t = atLocalTime(start, hhmm, tz);
  return t > start ? atLocalTime(addLocalDays(start, -1, tz), hhmm, tz) : t;
}

/** Segments d'un trajet calculé, attentes comprises. */
export function journeySegments(j: Journey, way: 'outbound' | 'inbound'): Segment[] {
  const out: Segment[] = [];
  let clock = j.departure;
  const push = (s: Omit<Segment, 'way' | 'minutes'> & { from: string; to: string }) => {
    const minutes = minutesBetween(s.from, s.to);
    if (minutes > 0 || s.kind === 'ride') out.push({ ...s, way, minutes });
    clock = s.to;
  };
  for (const l of j.legs) {
    if (l.kind === 'transfer') {
      push({ kind: 'transfer', label: `Changer d’arrêt : ${l.at} vers ${l.to}`, from: clock, to: addMin(clock, l.minutes).toISOString(), basis: 'estimated' });
      continue;
    }
    if (l.kind === 'ride') {
      if (minutesBetween(clock, l.departure) > 0) push({ kind: 'wait', label: `Attente à ${l.from.name}`, from: clock, to: l.departure, basis: 'published' });
      push({ kind: 'ride', label: `Ligne ${l.line}, de ${l.from.name} à ${l.to.name}`, from: l.departure, to: l.arrival, basis: 'published', ride: { line: l.line, from: l.from.id, to: l.to.id } });
    } else push({ kind: 'walk', label: `De ${l.from} à ${l.to}`, from: l.departure, to: l.arrival, basis: 'estimated' });
  }
  return out;
}

export interface DoorInput {
  door: DoorSettings;
  travel: TravelEstimate;
  start: Date;
  /** Heure à laquelle la personne quitte le lieu. */
  leaveVenue: Date;
  deadline: Date | null;
  /** Heure visée à destination : installation et heure limite d'arrivée comprises. */
  arriveTarget: Date;
  settleMinutes: number;
  place: string;
  activity: string;
}

export function doorToDoor(i: DoorInput): DoorToDoor {
  const { door, travel: t, start, leaveVenue, deadline } = i;
  const segments: Segment[] = [];
  const add = (kind: SegmentKind, way: Segment['way'], label: string, from: string | Date | null, minutes: number | null, basis: Basis) =>
    segments.push({ kind, way, label, minutes, basis, from: from && minutes != null ? new Date(from).toISOString() : null, to: from && minutes != null ? addMin(from, minutes).toISOString() : null });
  const settleBasis: Basis = door.settleMinutes == null ? 'default' : 'declared';
  const stay = (arrival: string | Date) => {
    const free = minutesBetween(arrival, start) - i.settleMinutes;
    if (free > 0) add('wait', 'stay', 'Avance sur place', arrival, free, 'estimated');
    if (i.settleMinutes > 0) add('settle', 'stay', 'Entrer et s’installer', addMin(start, -i.settleMinutes), i.settleMinutes, settleBasis);
    add('activity', 'stay', i.activity, start, minutesBetween(start, leaveVenue), door.leaveAt ? 'declared' : 'default');
  };
  const depart = door.departLabel || 'chez vous';
  const returnPlace = door.returnLabel || 'chez vous';
  const returnStop = t.method === 'calculated' ? (t.returnStop ?? t.homeStop) : null;
  /** Retour par la route : durée dite, inconnue (null), ou la même que l'aller. */
  const saidBack = door.tripBackMinutes === undefined ? (door.tripMinutes ?? null) : door.tripBackMinutes;
  const road = () => {
    home = saidBack == null ? null : addMin(leaveVenue, saidBack).toISOString();
    add('trip', 'inbound', door.returnLabel ? `Trajet vers ${door.returnLabel}` : 'Trajet porte à porte', saidBack == null ? null : leaveVenue, saidBack, saidBack == null ? 'unknown' : 'declared');
    if (saidBack != null && deadline) {
      const last = addMin(deadline, -(saidBack + (door.comfortMinutes ?? 0)));
      latestExit = last > start ? last.toISOString() : null;
    }
  };
  let leaveHome: string | null;
  let leaveStop: string | null = null;
  let arriveVenue: string;
  let backAtStop: string | null = null;
  let home: string | null = null;
  let latestExit: string | null = null;

  if (t.method === 'calculated' && t.outbound) {
    const toStop = door.homeToStopMinutes ?? null;
    leaveStop = t.outbound.departure;
    leaveHome = toStop == null ? null : addMin(leaveStop, -toStop).toISOString();
    arriveVenue = t.outbound.arrival;
    if (toStop !== 0) add('home_stop', 'outbound', `De ${depart} à ${t.homeStop.name}`, leaveHome, toStop, toStop == null ? 'unknown' : 'declared');
    segments.push(...journeySegments(t.outbound, 'outbound'));
    stay(arriveVenue);
    const back = t.inbound ?? t.lateInbound ?? null;
    if (back) {
      const idle = minutesBetween(leaveVenue, back.departure);
      if (idle > 0) add('wait', 'inbound', 'Vous pouvez rester sur place', leaveVenue, idle, 'published');
      segments.push(...journeySegments(back, 'inbound'));
      const toHome = door.stopToHomeMinutes ?? null;
      backAtStop = back.arrival;
      home = toHome == null ? null : addMin(back.arrival, toHome).toISOString();
      if (toHome !== 0) add('stop_home', 'inbound', `De ${returnStop!.name} à ${returnPlace}`, back.arrival, toHome, toHome == null ? 'unknown' : 'declared');
    }
    // Dernier tronçon inconnu : aucune heure limite n'est sûre, donc aucune n'est annoncée.
    latestExit = door.stopToHomeMinutes == null ? null : (t.latestInbound?.departure ?? null);
    if (t.returnByRoad) road();
  } else {
    // Aucun trajet calculé : seule une durée dite par la personne permet d'annoncer une heure chez elle.
    const said = door.tripMinutes ?? null;
    const label = door.departLabel ? `Trajet depuis ${door.departLabel}` : 'Trajet porte à porte';
    arriveVenue = i.arriveTarget.toISOString();
    leaveHome = said == null ? null : addMin(arriveVenue, -said).toISOString();
    add('trip', 'outbound', label, leaveHome, said, said == null ? 'unknown' : 'declared');
    stay(arriveVenue);
    road();
  }

  const comfort = door.comfortMinutes ?? null;
  const margin = home && deadline ? minutesBetween(home, deadline) : null;
  // Déjà trop tard à l'arrêt : c'est sûr, même sans connaître le dernier tronçon.
  const lateAtStop = !home && backAtStop && deadline && new Date(backAtStop) > deadline;
  const state: ReturnState = !deadline ? 'none' : lateAtStop || (margin != null && margin < 0) ? 'late' : margin == null ? 'unknown' : comfort != null && margin < comfort ? 'short' : 'ok';
  return {
    segments,
    leaveHome,
    leaveStop,
    arriveVenue,
    leaveVenue: leaveVenue.toISOString(),
    latestExit,
    backAtStop,
    home,
    deadline: deadline?.toISOString() ?? null,
    marginMinutes: margin,
    comfortMinutes: comfort,
    missingMinutes: state === 'short' ? comfort! - margin! : null,
    overrunMinutes: margin != null && margin < 0 ? -margin : null,
    state,
    ...(door.returnLabel ? { returnTo: door.returnLabel } : {}),
    ...(door.departLabel ? { leaveFrom: door.departLabel } : {}),
  };
}

/** Pour l'API : chaque heure est écrite dans le fuseau de la sortie. */
export function doorInZone(d: DoorToDoor, tz: string): DoorToDoor {
  const z = <T extends string | null>(v: T) => (v === null ? v : isoInZone(v, tz)) as T;
  return {
    ...d,
    segments: d.segments.map((s) => ({ ...s, from: z(s.from), to: z(s.to) })),
    leaveHome: z(d.leaveHome),
    leaveStop: z(d.leaveStop),
    arriveVenue: z(d.arriveVenue),
    leaveVenue: z(d.leaveVenue as string),
    latestExit: z(d.latestExit),
    backAtStop: z(d.backAtStop),
    home: z(d.home),
    deadline: z(d.deadline),
  };
}

/** Phrase unique sur le retour, reprise par le plan et par « Vérifier ma sortie ». */
export function returnSentence(d: DoorToDoor, tz: string): string | null {
  const at = (iso: string) => fmtHm(new Date(iso), tz).replace(':', ' h ');
  const there = d.returnTo ? `à destination (${d.returnTo})` : 'chez vous';
  switch (d.state) {
    case 'late':
      return d.home
        ? `Arrivée ${there} à ${at(d.home)} : ${d.overrunMinutes} min après votre heure limite (${at(d.deadline!)}).`
        : `Vous seriez encore à l’arrêt à ${at(d.backAtStop!)}, après votre heure limite (${at(d.deadline!)}).`;
    case 'short':
      return `Arrivée ${there} à ${at(d.home!)} : ${d.marginMinutes} min de marge, il en manque ${d.missingMinutes} sur les ${d.comfortMinutes} souhaitées.`;
    case 'ok':
      return `Arrivée ${there} à ${at(d.home!)} : ${d.marginMinutes} min de marge avant ${at(d.deadline!)}.`;
    case 'unknown':
      return d.backAtStop
        ? `Retour à l’arrêt à ${at(d.backAtStop)}. Heure d’arrivée ${there} inconnue : il manque le temps entre l’arrêt et ce lieu.`
        : `Heure d’arrivée ${there} inconnue : la durée du trajet n’est pas connue.`;
    default:
      return d.home ? `Arrivée ${there} à ${at(d.home)}.` : null;
  }
}
