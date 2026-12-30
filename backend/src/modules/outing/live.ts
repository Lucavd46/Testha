import { createHash } from 'node:crypto';
import { atLocalTime, fmtHm, isoInZone } from '../../lib/tz';
import type { Alternative } from '../move/networks';
import { journeyOptions } from '../move/service';
import { earliestArrival, findStop, OutOfValidityError, type Journey, type Point } from '../move/transit';
import { journeySegments, type DoorSettings, type ReturnState, type Segment } from '../planner/doorToDoor';
import { ARRIVAL_MARGIN_MIN, TRANSPORT_LABEL } from '../planner/engine';
import type { FullProfile } from '../profile/service';

/**
 * F10 : déroulé d'une sortie en cours, et recalcul de la suite après un imprévu.
 *
 *  - la position est l'étape choisie par la personne : ni GPS, ni suivi ;
 *  - ce qui est passé ne change jamais : seules les étapes à partir de l'étape actuelle sont recalculées ;
 *  - un départ n'est proposé que s'il est publié ; une durée non connue laisse l'heure vide ;
 *  - ce qui est dit indisponible (ascenseur, transport) est écarté de toutes les propositions suivantes.
 */
export const ISSUES = ['delay', 'missed_bus', 'elevator', 'companion', 'early_end'] as const;
export type Issue = (typeof ISSUES)[number];
export const VENUE = 'venue';

export interface Incident {
  kind: Issue;
  text: string;
  /** Heure à laquelle la personne l'a dit. Aucun incident ne vient d'une surveillance automatique. */
  at: string;
}
export interface Live {
  steps: Segment[];
  place: string;
  activity: string;
  timeZone: string;
  venue: { lat: number; lon: number } | null;
  homeStop: { id: string; name: string } | null;
  start: string;
  leaveVenue: string;
  deadline: string | null;
  /** Dernière heure pour quitter le lieu et rentrer à temps. Absente ou null : inconnue, et dite inconnue. */
  exitBy?: string | null;
  door: DoorSettings;
  mode: string;
  /** Prix dit par la personne ; null : inconnu, jamais estimé. */
  costEuros: number | null;
  companion: boolean;
  unavailable: { stops: string[]; modes: string[] };
  incidents: Incident[];
  contacts: { name: string; phone: string; source: string }[];
  /** D'où viennent les horaires, et quand ils ont été lus. */
  data: { text: string; at: string };
  /** Ce qui a mené à ce déroulé : « Plan validé », « 15 min de retard »… */
  reason: string;
}

const MIN = 60_000;
const MAX_WAIT = 90 * MIN;
const ms = (x: string | Date) => new Date(x).getTime();
const iso = (t: number) => new Date(t).toISOString();
const span = (a: string, b: string) => Math.floor((ms(b) - ms(a)) / MIN);
const isMode = (m: string) => m in TRANSPORT_LABEL;

export function summary(l: Pick<Live, 'steps' | 'deadline' | 'door'>) {
  const last = l.steps[l.steps.length - 1];
  const home = last?.way === 'inbound' ? last.to : null;
  const margin = home && l.deadline ? span(home, l.deadline) : null;
  const comfort = l.door.comfortMinutes ?? null;
  // Déjà trop tard avant le dernier tronçon : c'est sûr, même si sa durée est inconnue.
  const known = [...l.steps].reverse().find((s) => s.to)?.to ?? null;
  const state: ReturnState = !l.deadline ? 'none' : (margin != null && margin < 0) || (known && ms(known) > ms(l.deadline)) ? 'late' : margin == null ? 'unknown' : comfort != null && margin < comfort ? 'short' : 'ok';
  return { home, marginMinutes: margin, state };
}

type Where = { point: Point; at: number; way: 'outbound' | 'inbound'; atStop: boolean };
const pointOfStop = (id: string): Point | null => {
  const f = findStop(id);
  return f && { lat: f.stop.lat, lon: f.stop.lon, label: f.stop.name };
};
const fixed = (s: Segment) => s.minutes ?? 0;

/** D'où et quand repart la suite. Null : la suite n'a pas de trajet publié à recalculer. */
export function locate(l: Live, step: number, issue: Issue, minutes: number, now: number): Where | null {
  const cur = l.steps[Math.min(step, l.steps.length - 1)];
  const venue: Point | null = l.venue && { ...l.venue, label: l.place };
  const next = l.steps.findIndex((s, i) => i >= step && s.ride);
  const nextRide = next >= 0 ? l.steps[next] : null;
  const from = Math.max(now, cur.from ? ms(cur.from) : now);
  if (issue === 'missed_bus' && cur.way === 'stay') {
    // Encore sur place : repartir du lieu, trop tard pour ce départ-là.
    const walk = l.steps.slice(step, next).filter((s) => s.way === 'inbound' && s.kind !== 'wait').reduce((n, s) => n + fixed(s), 0);
    return venue && nextRide ? { point: venue, at: Math.max(now, ms(nextRide.from!) + (1 - walk) * MIN), way: 'inbound', atStop: false } : null;
  }
  if (issue === 'missed_bus') {
    const p = nextRide && pointOfStop(nextRide.ride!.from);
    // Ce départ est parti : le suivant part au moins une minute après.
    return p ? { point: p, at: Math.max(now, ms(nextRide!.from!) + MIN), way: nextRide!.way as Where['way'], atStop: true } : null;
  }
  if (cur.way === 'stay') return venue && { point: venue, at: issue === 'early_end' ? now : Math.max(now, ms(l.leaveVenue) + minutes * MIN), way: 'inbound', atStop: false };
  if (issue === 'early_end' && cur.way === 'outbound') {
    const p = cur.ride ? pointOfStop(cur.ride.to) : (() => {
      const done = l.steps.slice(0, step).reverse().find((s) => s.ride);
      return done ? pointOfStop(done.ride!.to) : null;
    })();
    return p && { point: p, at: cur.ride?.to && cur.to ? Math.max(now, ms(cur.to)) : now, way: 'inbound', atStop: true };
  }
  if (cur.ride) {
    const p = pointOfStop(cur.ride.to);
    return p && { point: p, at: Math.max(now, ms(cur.to!) + minutes * MIN), way: cur.way, atStop: true };
  }
  if (nextRide?.way !== cur.way) return null;
  const p = pointOfStop(nextRide.ride!.from);
  const walk = l.steps.slice(step, next).filter((s) => s.kind !== 'wait').reduce((n, s) => n + fixed(s), 0);
  return p && { point: p, at: (cur.kind === 'wait' ? Math.max(now, ms(cur.from!)) : from) + (walk + minutes) * MIN, way: cur.way, atStop: true };
}

export interface Proposal {
  id: string;
  title: string;
  mode: string;
  steps: Segment[];
  home: string | null;
  marginMinutes: number | null;
  state: ReturnState;
  /** Heure de retour : écart avec le déroulé actuel, en minutes. */
  deltaMinutes: number | null;
  costEuros: number | null;
  costText: string;
  accessibility: string[];
  redo: string[];
  toConfirm: string[];
  /** Déroulé complet, gardé par le serveur seulement. */
  live: Live;
}
export interface ReplanInput {
  issue: Issue;
  minutes?: number;
  stopId?: string;
  /** Trajet en taxi, transport adapté ou voiture : durée et prix obtenus par la personne. */
  tripMinutes?: number | null;
  costEuros?: number | null;
}

export function replan(l: Live, step: number, input: ReplanInput, profile: FullProfile, now = new Date()) {
  const tz = l.timeZone;
  const at = (x: string | number) => fmtHm(new Date(x), tz).replace(':', ' h ');
  const { issue } = input;
  const cur = l.steps[Math.min(step, l.steps.length - 1)];
  const minutes = issue === 'delay' ? (input.minutes ?? 0) : 0;
  const base = structuredClone(l);
  const excluded: string[] = [];
  const unknowns: string[] = [];
  let what = '';
  switch (issue) {
    case 'delay': what = `${minutes} min de retard`; break;
    case 'missed_bus': what = 'Bus manqué'; break;
    case 'early_end': what = 'Retour plus tôt'; break;
    case 'companion': what = 'Accompagnant·e absent·e'; base.companion = false; break;
    case 'elevator': {
      const name = input.stopId === VENUE ? l.place : (findStop(input.stopId ?? '')?.stop.name ?? 'cet arrêt');
      what = `Ascenseur indisponible à ${name}`;
      base.unavailable.stops = [...new Set([...l.unavailable.stops, ...sameStation(input.stopId!)])];
      break;
    }
  }
  base.incidents = [...l.incidents.filter((i) => i.text !== what), { kind: issue, text: what, at: now.toISOString() }];
  base.reason = what;
  const w = locate(l, step, issue, minutes, now.getTime());
  const stillHome = issue === 'early_end' && cur.way === 'outbound' && !w;
  const out: Proposal[] = [];
  const before = summary(l);

  const essentialHelp = issue === 'companion' && profile.sensitive.needsCompanion && (profile.sensitive.essentialNeeds === null || profile.sensitive.essentialNeeds.includes('companion_allowed'));
  if (essentialHelp) excluded.push('Continuer sans votre accompagnant·e n’est pas proposé : cette aide est indispensable, ou vous ne l’avez pas précisé.');
  const venueLift = base.unavailable.stops.includes(VENUE);
  if (issue === 'elevator' && input.stopId === VENUE && cur.way === 'outbound') excluded.push(`Continuer vers ${l.place} n’est pas proposé : vous dites que l’ascenseur n’y marche pas.`);

  if (issue === 'companion' && !essentialHelp) add('Continuer sans votre accompagnant·e', l.mode, l.steps.slice(step), {}, []);
  const goOn = !stillHome && !essentialHelp && !(venueLift && (w?.way ?? cur.way) === 'outbound');
  if (goOn && issue !== 'companion') {
    // Transport publié.
    if (w && l.homeStop && !l.unavailable.modes.includes('public_transport')) {
      const s = transit(w, base.unavailable.stops);
      if (s) add(issue === 'early_end' ? 'Rentrer maintenant' : 'Prendre les transports suivants', 'public_transport', s.steps, s.change, s.notes);
      if (l.unavailable.stops.length < base.unavailable.stops.length || l.unavailable.stops.length) {
        const kept = transit(w, []);
        if (kept?.rides.some((r) => base.unavailable.stops.includes(r.from) || base.unavailable.stops.includes(r.to))) excluded.push('Un trajet a été écarté : il passe par l’ascenseur dit indisponible.');
      }
    }
    // Dernier tronçon, taxi en cours : les heures sont décalées, rien d'autre ne change.
    if (!w && minutes && cur.way !== 'stay') add('Continuer avec ce retard', l.mode, shift(l.steps.slice(step), minutes), {}, []);
    // Autres modes choisis dans le profil, ou décrits par la personne à l'instant.
    const onTrip = cur.kind === 'trip';
    const modes = ['adapted_transport', 'taxi', 'car', 'driven_by_relative'].filter((m) => profile.transportPrefs.includes(m) && !l.unavailable.modes.includes(m));
    if (!modes.length && input.tripMinutes != null) modes.push('taxi');
    const lastPart = cur.kind === 'stop_home';
    if (!onTrip && !lastPart) for (const m of modes) {
      const s = byRoad(m);
      if (s) add(issue === 'early_end' ? `Rentrer : ${TRANSPORT_LABEL[m]}` : `Finir en ${TRANSPORT_LABEL[m]}`.replace('en un proche vous conduit', 'avec un proche qui vous conduit'), m, s.steps, { ...s.change, costEuros: input.costEuros ?? null }, []);
    }
  }
  if (!out.length) {
    if (w && l.homeStop) unknowns.push('Aucun départ publié ne convient depuis cette étape.');
    else if (!l.homeStop) unknowns.push('Aucun horaire publié pour ce trajet.');
    unknowns.push('Durée et prix d’un taxi : inconnus. Demandez-les, puis notez-les ici.');
    unknowns.push('Taxi ou transport adapté libre maintenant : inconnu.');
  }
  return {
    issue,
    what,
    at: now.toISOString(),
    stillHome,
    proposals: out,
    excluded: [...new Set(excluded)],
    unknowns: out.length ? [] : unknowns,
    manual: manual(),
    live: base,
  };

  function transit(from: Where, avoid: string[]): { steps: Segment[]; change: Partial<Live>; notes: string[]; rides: { from: string; to: string }[] } | null {
    const home = findStop(l.homeStop!.id);
    if (!home) return null;
    const o = journeyOptions(profile);
    const buffer = (l.door.connectionMinutes != null ? l.door.connectionMinutes : o.transferBufferS / 60) * 60;
    const opts = { ...o, transferBufferS: buffer, boardingBufferS: from.atStop ? 0 : buffer, avoidStops: new Set(avoid) };
    const homePoint: Point = { lat: home.stop.lat, lon: home.stop.lon, label: home.stop.name };
    const go = (a: Point, b: Point, t: number, wait: boolean): Journey | null => {
      try {
        const j = earliestArrival(home.snapshot, a, b, new Date(t), { ...opts, boardingBufferS: wait ? buffer : opts.boardingBufferS });
        return j && ms(j.departure) - t <= MAX_WAIT ? j : null;
      } catch (e) {
        if (e instanceof OutOfValidityError) return null;
        throw e;
      }
    };
    const steps: Segment[] = [];
    const change: Partial<Live> = {};
    const journeys: Journey[] = [];
    let leaveAt = from.at;
    let leaveFrom = from.point;
    if (from.way === 'inbound') change.leaveVenue = l.leaveVenue;
    if (cur.way === 'stay' && from.way === 'inbound') change.leaveVenue = iso(from.at);
    if (from.way === 'outbound') {
      const there: Point = { ...l.venue!, label: l.place };
      const j = go(from.point, there, from.at, false);
      if (!j) return null;
      journeys.push(j);
      if (ms(j.departure) > from.at) steps.push(seg('wait', 'outbound', `Attente à ${from.point.label}`, iso(from.at), j.departure, 'published'));
      steps.push(...journeySegments(j, 'outbound'));
      const inside = stay(ms(j.arrival));
      if (!inside) {
        excluded.push(`Continuer n’est pas proposé : vous arriveriez à ${at(j.arrival)}, après l’heure prévue pour repartir.`);
        return null;
      }
      steps.push(...inside);
      leaveAt = ms(l.leaveVenue);
      leaveFrom = there;
    }
    const back = go(leaveFrom, homePoint, leaveAt, from.way === 'outbound' || !from.atStop);
    if (!back) {
      if (from.way === 'inbound') return null;
      unknowns.push('Aucun retour publié trouvé après la sortie.');
      steps.push(seg('trip', 'inbound', 'Retour à organiser', null, null, 'unknown'));
    } else {
      journeys.push(back);
      if (ms(back.departure) > leaveAt) steps.push(seg('wait', 'inbound', from.way === 'inbound' && from.atStop ? `Attente à ${leaveFrom.label}` : 'Vous pouvez rester sur place', iso(leaveAt), back.departure, 'published'));
      steps.push(...journeySegments(back, 'inbound'));
      const last = l.door.stopToHomeMinutes ?? null;
      if (last !== 0) steps.push(last == null ? seg('stop_home', 'inbound', `De ${home.stop.name} à ${l.door.returnLabel || 'chez vous'}`, null, null, 'unknown') : seg('stop_home', 'inbound', `De ${home.stop.name} à ${l.door.returnLabel || 'chez vous'}`, back.arrival, iso(ms(back.arrival) + last * MIN), 'declared'));
    }
    const rides = steps.flatMap((s) => (s.ride ? [s.ride] : []));
    const closed = [...new Set(journeys.flatMap((j) => j.declaredInaccessible))];
    const notes = closed.length ? [`Déclaré non accessible par la source : ${closed.join(', ')}.`] : [...new Set(journeys.flatMap((j) => j.accessibilityNotes))].slice(0, 3);
    return { steps, change, notes, rides };
  }

  /** Entrer, s'installer, activité : jusqu'à l'heure prévue pour repartir. */
  function stay(arrival: number): Segment[] | null {
    const settle = l.door.settleMinutes ?? ARRIVAL_MARGIN_MIN;
    const leave = ms(l.leaveVenue);
    const begin = Math.max(ms(l.start), arrival + settle * MIN);
    if (begin >= leave) return null;
    const out: Segment[] = [];
    if (begin - settle * MIN > arrival) out.push(seg('wait', 'stay', 'Avance sur place', iso(arrival), iso(begin - settle * MIN), 'estimated'));
    if (settle) out.push(seg('settle', 'stay', 'Entrer et s’installer', iso(begin - settle * MIN), iso(begin), l.door.settleMinutes == null ? 'default' : 'declared'));
    out.push(seg('activity', 'stay', l.activity, iso(begin), l.leaveVenue, 'declared'));
    return out;
  }

  function byRoad(mode: string): { steps: Segment[]; change: Partial<Live> } | null {
    const d = input.tripMinutes !== undefined ? input.tripMinutes : (l.door.tripMinutes ?? null);
    // Le retour peut durer autrement que l'aller ; null reste « inconnu ».
    const b = input.tripMinutes !== undefined || l.door.tripBackMinutes === undefined ? d : l.door.tripBackMinutes;
    const label = `Trajet : ${TRANSPORT_LABEL[mode]}`;
    const from = Math.max(now.getTime(), w?.at ?? (cur.from ? ms(cur.from) : 0) + minutes * MIN);
    const way = w?.way ?? (cur.way === 'stay' ? 'inbound' : cur.way);
    const trip = (x: 'outbound' | 'inbound', t: number) => {
      const m = x === 'inbound' ? b : d;
      return m == null ? seg('trip', x, label, null, null, 'unknown') : seg('trip', x, label, iso(t), iso(t + m * MIN), 'declared');
    };
    if (way === 'inbound') return { steps: [trip('inbound', from)], change: cur.way === 'stay' ? { leaveVenue: iso(from) } : {} };
    if (d == null) return { steps: [trip('outbound', from), ...l.steps.filter((s, i) => i >= step && s.way === 'stay'), trip('inbound', ms(l.leaveVenue))], change: {} };
    const inside = stay(from + d * MIN);
    return inside && { steps: [trip('outbound', from), ...inside, trip('inbound', ms(l.leaveVenue))], change: {} };
  }

  function add(title: string, mode: string, suffix: Segment[], change: Partial<Live>, notes: string[]) {
    // L'étape en cours se termine à l'heure annoncée ; celles d'avant ne changent pas.
    const done = l.steps.slice(0, step);
    // Sur place, ou déjà dans le véhicule : l'étape actuelle reste, et sa fin suit la nouvelle suite.
    const keepCurrent = (suffix.length && issue !== 'companion' && w && (cur.way === 'stay' || (!!cur.ride && issue !== 'missed_bus')) && w.way !== 'outbound') || (!!cur.ride && w?.way === cur.way && issue !== 'missed_bus' && issue !== 'companion');
    const end = keepCurrent && w ? iso(w.at) : null;
    const kept = keepCurrent ? [{ ...cur, ...(cur.from ? { to: end, minutes: Math.max(0, span(cur.from, end!)) } : {}) }] : [];
    // L'heure limite ne survit qu'à ce qui ne touche pas le retour ; sinon elle redevient inconnue, jamais supposée.
    const sameReturn = mode === l.mode && (issue === 'companion' || (cur.way === 'outbound' && (issue === 'delay' || issue === 'missed_bus')));
    const live: Live = { ...base, ...change, exitBy: sameReturn ? (l.exitBy ?? null) : null, mode, costEuros: change.costEuros ?? (mode === l.mode ? l.costEuros : null), steps: [...done, ...kept, ...suffix], data: mode === 'public_transport' ? l.data : { text: 'Durée donnée par vous', at: now.toISOString() } };
    const s = summary(live);
    const other = mode !== l.mode;
    const redo: string[] = [];
    const booked = ['adapted_transport', 'taxi'];
    if (booked.includes(l.mode) && (other || s.home !== before.home)) redo.push(`Prévenir votre ${TRANSPORT_LABEL[l.mode]} : l’app ne le fait pas.`);
    if (booked.includes(mode) && other) redo.push(`Appeler et réserver le ${TRANSPORT_LABEL[mode]} : disponibilité non vérifiée.`);
    if (mode === 'driven_by_relative' && other) redo.push('Appeler la personne qui vous conduit.');
    if (live.companion && issue !== 'companion' && s.home !== before.home) redo.push('Prévenir votre accompagnant·e du nouvel horaire.');
    const arrive = suffix.find((x) => x.way === 'stay')?.from;
    if (arrive && ms(arrive) > ms(l.start)) redo.push(`Prévenir le lieu : arrivée vers ${at(arrive)}.`);
    const toConfirm: string[] = [];
    if (s.state === 'late') toConfirm.push(`Retour après votre heure limite (${at(l.deadline!)}).`);
    if (s.state === 'short') toConfirm.push(`Marge plus courte que souhaité : ${s.marginMinutes} min.`);
    if (!s.home) toConfirm.push('Heure d’arrivée chez vous inconnue.');
    if (mode === 'public_transport') toConfirm.push('Horaires théoriques : retards et pannes du jour non connus.');
    const costEuros = live.costEuros;
    const p: Omit<Proposal, 'id'> = {
      title,
      mode,
      steps: live.steps.slice(step),
      ...s,
      deltaMinutes: s.home && before.home ? Math.round((ms(s.home) - ms(before.home)) / MIN) : null,
      costEuros,
      costText: costEuros == null ? 'Prix inconnu' : `${costEuros.toLocaleString('fr-FR')} €, prix que vous avez noté${l.costEuros == null ? '. Prix du trajet prévu : inconnu' : costEuros > l.costEuros ? `, soit ${(costEuros - l.costEuros).toLocaleString('fr-FR')} € de plus` : ''}`,
      accessibility: mode === 'public_transport' ? notes : [`Accessibilité du ${isMode(mode) ? 'véhicule' : 'trajet'} : à demander en réservant.`],
      redo,
      toConfirm,
      live,
    };
    out.push({ ...p, id: createHash('sha256').update(JSON.stringify([l.reason, issue, title, live.steps, costEuros])).digest('hex').slice(0, 12) });
  }

  function manual() {
    const a: string[] = [];
    if (stillHome) a.push('Vous êtes encore au départ : terminez la sortie, puis annulez le plan si besoin.');
    if (l.contacts.length) a.push('Appeler un des numéros ci-dessous.');
    if (cur.way === 'stay') a.push('Demander de l’aide à l’accueil du lieu.');
    a.push('Appeler une personne de confiance.');
    if (!out.length) a.push('Noter la durée et le prix d’un taxi pour l’ajouter à la suite.');
    return a;
  }
}

const seg = (kind: Segment['kind'], way: Segment['way'], label: string, from: string | null, to: string | null, basis: Segment['basis']): Segment => ({ kind, way, label, from, to, minutes: from && to ? span(from, to) : null, basis });
const shift = (steps: Segment[], m: number) =>
  steps.map((s, i) => (s.from && s.to ? { ...s, from: i ? iso(ms(s.from) + m * MIN) : s.from, to: iso(ms(s.to) + m * MIN), minutes: (s.minutes ?? 0) + (i ? 0 : m) } : s));

/** L'ascenseur d'une station sert tous ses quais : tous les arrêts du même nom sont écartés. */
function sameStation(id: string) {
  const f = findStop(id);
  if (!f) return [id];
  return [id, ...f.snapshot.stops.filter((s) => s.name === f.stop.name).map((s) => s.id)];
}

/** Un départ publié déjà passé, ou un ascenseur dit en panne depuis : ce déroulé ne peut plus être repris. */
export function stillPossible(l: Live, step: number, unavailable: string[], now: Date): string | null {
  for (const s of l.steps.slice(step)) {
    if (!s.ride) continue;
    if (s.from && ms(s.from) <= now.getTime() && !(s.to && ms(s.to) > now.getTime() && l.steps[step] === s)) return `Le départ de ${fmtHm(new Date(s.from), l.timeZone).replace(':', ' h ')} est passé.`;
    if (unavailable.includes(s.ride.from) || unavailable.includes(s.ride.to)) return 'Ce trajet passe par un ascenseur que vous avez dit indisponible.';
  }
  return null;
}

/** Échéances calculées, pour des rappels sur l'appareil. */
export function deadlines(l: Live, step: number, now: Date): { key: string; at: Date; text: string }[] {
  const out: { key: string; at: Date; text: string }[] = [];
  const say = (key: string, target: string | null | undefined, lead: number, text: string) => target && out.push({ key, at: new Date(ms(target) - lead * MIN), text });
  l.steps.forEach((s, i) => {
    if (i < step) return;
    const first = i === 0 || l.steps[i - 1].way !== s.way;
    if (first && s.way === 'outbound') say('leave', s.from, 10, 'Partir de chez vous dans 10 min');
    if (first && s.way === 'inbound') {
      // L'attente possible sur place ne compte pas : l'heure utile est celle du vrai départ.
      const go = s.kind === 'wait' ? l.steps[i + 1] : s;
      say('back', go?.from, 15, `Quitter ${l.place} dans 15 min`);
    }
    if (s.ride) say(`ride${i}`, s.from, 5, `Ligne ${s.ride.line} dans 5 min`);
  });
  return out.filter((d) => d.at > now);
}

export const inZone = (steps: Segment[], tz: string) => steps.map(({ ride, ...s }) => ({ ...s, from: s.from && isoInZone(s.from, tz), to: s.to && isoInZone(s.to, tz), line: ride?.line ?? null }));
export const dayStart = (d: Date, tz: string) => atLocalTime(d, '00:00', tz);
export const contactsOf = (list: Alternative[]) => list.map((a) => ({ name: a.name, phone: a.phone, source: a.source }));
