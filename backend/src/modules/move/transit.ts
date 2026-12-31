/**
 * Freedom Move — calcul d'itinéraires en transports en commun à partir des horaires théoriques
 * réels des réseaux connus (networks.ts : STAN à Nancy, TCL à Lyon), par l'algorithme Connection Scan.
 * Un réseau n'existe dans l'application que si son instantané est présent dans data/pilot.
 *
 * Ce module ne fabrique rien :
 *  - les horaires sont ceux du GTFS publié (théoriques : ni retards, ni travaux, ni pannes) ;
 *  - l'accessibilité d'un arrêt n'est indiquée que si le GTFS ou OpenStreetMap la déclare ;
 *    sinon elle est « non renseignée » (le GTFS STAN, par exemple, ne dit rien des véhicules) ;
 *  - la marche (ou le roulage) jusqu'aux arrêts est une ESTIMATION (distance à vol d'oiseau × 1,3
 *    à une vitesse prudente selon le mode de déplacement), toujours présentée comme telle ;
 *  - hors de la période de validité du GTFS, aucun horaire n'est proposé.
 */
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { gunzipSync } from 'node:zlib';
import { DEFAULT_TZ, localParts, zoned } from '../../lib/tz';
import { accord } from '../../lib/plural';
import { NETWORKS, networkAt, type Network } from './networks';

interface RawStop {
  id: string;
  name: string;
  lat: number;
  lon: number;
  parent: string | null;
  gtfsWheelchair: 'yes' | 'no' | null;
  osmWheelchair: 'yes' | 'no' | 'limited' | null;
  osmId: number | null;
}
export interface RawSnapshot {
  source: {
    name: string;
    agency: string;
    agencyUrl: string;
    agencyPhone: string | null;
    licence: string;
    url: string;
    feedVersion: string | null;
    validFrom: string;
    validTo: string;
    sha256: string;
    osmMatchedStops: number;
    gtfsWheelchairStops: number;
    gtfsWheelchairTrips: number;
  };
  stops: RawStop[];
  routes: { id: string; short: string; long: string; type: number; color: string | null }[];
  services: string[][];
  headsigns: string[];
  patterns: number[][];
  /** [route, service, headsign, wheelchair, pattern, times] ; times = [dép0, (arr-dép préc., arrêt)…] */
  trips: [number, number, number, 'yes' | 'no' | null, number, number[]][];
  transfers: [number, number, number][];
}

export type StopAccessibility = 'declared_accessible_gtfs' | 'declared_accessible_osm' | 'declared_limited_osm' | 'declared_not_accessible' | 'unknown';

export interface TransitStop {
  id: string;
  name: string;
  lat: number;
  lon: number;
  accessibility: StopAccessibility;
  accessibilitySource: string | null;
  /** Nom court du réseau (« STAN », « TCL »). */
  network: string;
}

interface Footpath {
  to: number;
  seconds: number;
}

interface DayConnections {
  dep: Int32Array; // heure de départ (s depuis minuit local du jour demandé)
  arr: Int32Array;
  from: Int32Array;
  to: Int32Array;
  trip: Int32Array;
  count: number;
}

export interface Snapshot {
  network: Network;
  raw: RawSnapshot;
  stops: TransitStop[];
  footpaths: Footpath[][];
  /** Horaires dépliés : pour chaque trajet, [arrêts], [arrivées], [départs] (s depuis minuit de service). */
  tripStops: number[][];
  tripArr: number[][];
  tripDep: number[][];
  serviceDates: Set<string>[];
  dayCache: Map<string, DayConnections>;
}

const WALK_DETOUR = 1.3; // détour moyen par rapport à la ligne droite (hypothèse documentée)
const MAX_CACHED_CONNECTIONS = 2_000_000;
const FOOTPATH_MAX_M = 150; // correspondance à pied entre arrêts proches (ligne droite)

/** Vitesses prudentes (km/h) par mode de déplacement : hypothèses, affichées comme telles. */
export const SPEED_KMH: Record<string, number> = {
  manual_wheelchair: 3.0,
  electric_wheelchair: 4.5,
  scooter: 5.0,
  walking_aid: 2.5,
  walking: 4.0,
  other: 3.0,
};

export function distanceM(aLat: number, aLon: number, bLat: number, bLon: number) {
  const r = 6371000;
  const p1 = (aLat * Math.PI) / 180;
  const p2 = (bLat * Math.PI) / 180;
  const dp = p2 - p1;
  const dl = ((bLon - aLon) * Math.PI) / 180;
  const x = Math.sin(dp / 2) ** 2 + Math.cos(p1) * Math.cos(p2) * Math.sin(dl / 2) ** 2;
  return 2 * r * Math.asin(Math.sqrt(x));
}

/** Durée estimée (s) d'un trajet à pied / en fauteuil, à partir de la ligne droite. */
export function walkSeconds(meters: number, speedKmh: number) {
  return Math.round(((meters * WALK_DETOUR) / ((speedKmh * 1000) / 3600)) / 10) * 10;
}

function stopAccessibility(s: RawStop, network: string): [StopAccessibility, string | null] {
  if (s.gtfsWheelchair === 'yes') return ['declared_accessible_gtfs', `GTFS ${network}`];
  if (s.gtfsWheelchair === 'no') return ['declared_not_accessible', `GTFS ${network}`];
  if (s.osmWheelchair === 'yes') return ['declared_accessible_osm', `OpenStreetMap (nœud ${s.osmId})`];
  if (s.osmWheelchair === 'limited') return ['declared_limited_osm', `OpenStreetMap (nœud ${s.osmId})`];
  if (s.osmWheelchair === 'no') return ['declared_not_accessible', `OpenStreetMap (nœud ${s.osmId})`];
  return ['unknown', null];
}

export function buildSnapshot(raw: RawSnapshot, network: Network = NETWORKS[0]): Snapshot {
  const stops = raw.stops.map((s) => {
    const [accessibility, accessibilitySource] = stopAccessibility(s, network.short);
    return { id: network.idPrefix + s.id, name: s.name, lat: s.lat, lon: s.lon, accessibility, accessibilitySource, network: network.short };
  });
  const footpaths: Footpath[][] = stops.map(() => []);
  const seen = new Set<string>();
  const addFp = (a: number, b: number, sec: number) => {
    const k = `${a}:${b}`;
    if (a === b || seen.has(k)) return;
    seen.add(k);
    footpaths[a].push({ to: b, seconds: sec });
  };
  for (const [a, b, min] of raw.transfers) {
    const d = distanceM(stops[a].lat, stops[a].lon, stops[b].lat, stops[b].lon);
    addFp(a, b, Math.max(min, walkSeconds(d, SPEED_KMH.walking_aid)));
  }
  // Correspondances à pied : seuls les arrêts des cases voisines (≈ 220 m) sont comparés, pour les grands réseaux.
  const CELL = 0.002;
  const cells = new Map<string, number[]>();
  const cell = (x: { lat: number; lon: number }) => [Math.floor(x.lat / CELL), Math.floor((x.lon * Math.cos((x.lat * Math.PI) / 180)) / CELL)];
  stops.forEach((st, i) => {
    const [y, x] = cell(st);
    for (let dy = -1; dy <= 1; dy++) {
      for (let dx = -1; dx <= 1; dx++) {
        for (const j of cells.get(`${y + dy}:${x + dx}`) ?? []) {
          const d = distanceM(stops[j].lat, stops[j].lon, st.lat, st.lon);
          if (d > FOOTPATH_MAX_M) continue;
          const sec = walkSeconds(d, SPEED_KMH.walking_aid);
          addFp(i, j, sec);
          addFp(j, i, sec);
        }
      }
    }
    const k = `${y}:${x}`;
    cells.set(k, [...(cells.get(k) ?? []), i]);
  });
  const tripStops: number[][] = [];
  const tripArr: number[][] = [];
  const tripDep: number[][] = [];
  for (const t of raw.trips) {
    const pat = raw.patterns[t[4]];
    const times = t[5];
    const arr = [times[0]];
    const dep = [times[0]];
    let prev = times[0];
    for (let k = 1; k < pat.length; k++) {
      const a = prev + times[2 * k - 1];
      const d = a + times[2 * k];
      arr.push(a);
      dep.push(d);
      prev = d;
    }
    tripStops.push(pat);
    tripArr.push(arr);
    tripDep.push(dep);
  }
  return {
    network,
    raw,
    stops,
    footpaths,
    tripStops,
    tripArr,
    tripDep,
    serviceDates: raw.services.map((s) => new Set(s)),
    dayCache: new Map(),
  };
}

let loaded: Snapshot[] | undefined;
/** Réseaux dont les horaires sont présents sur ce serveur, dans l'ordre de networks.ts. */
export function transitSnapshots(): Snapshot[] {
  if (loaded) return loaded;
  const dirs = [
    path.join(__dirname, '..', '..', '..', 'data'),
    path.join(__dirname, '..', '..', '..', '..', 'data'),
    path.join(process.cwd(), 'data'),
  ];
  loaded = NETWORKS.flatMap((n) => {
    const file = dirs.map((d) => path.join(d, 'pilot', n.file)).find((f) => existsSync(f));
    return file ? [buildSnapshot(JSON.parse(gunzipSync(readFileSync(file)).toString('utf8')) as RawSnapshot, n)] : [];
  });
  return loaded;
}
/** Réservé aux tests : remplace les réseaux chargés (sans argument : recharge les fichiers). */
export function setTransitSnapshots(list?: Snapshot[]) {
  loaded = list;
}

export const transitSnapshot = (id = 'stan'): Snapshot | null => transitSnapshots().find((s) => s.network.id === id) ?? null;

/** Réseau qui dessert ce point ; à défaut, le premier chargé (le calcul répondra alors « aucun trajet »). */
export function snapshotAt(p: { lat: number; lon: number }): Snapshot | null {
  const id = networkAt(p)?.id;
  return transitSnapshots().find((s) => s.network.id === id) ?? transitSnapshots()[0] ?? null;
}

/** Arrêt par identifiant, tous réseaux confondus. */
export function findStop(id: string | null | undefined): { snapshot: Snapshot; stop: TransitStop } | null {
  if (!id) return null;
  for (const snapshot of transitSnapshots()) {
    const stop = stopById(snapshot, id);
    if (stop) return { snapshot, stop };
  }
  return null;
}

/** Recherche dans tous les réseaux, les meilleurs résultats de chacun d'abord. */
export function searchAllStops(q: string, limit = 12) {
  const lists = transitSnapshots().map((s) => searchStops(s, q, limit));
  const out: ReturnType<typeof searchStops> = [];
  for (let i = 0; out.length < limit && lists.some((l) => l[i]); i++) out.push(...lists.flatMap((l) => (l[i] ? [l[i]] : [])));
  return out.slice(0, limit);
}

const ymd = (y: number, m: number, d: number) => `${y}${String(m).padStart(2, '0')}${String(d).padStart(2, '0')}`;

function prevYmd(date: string) {
  const d = new Date(Date.UTC(+date.slice(0, 4), +date.slice(4, 6) - 1, +date.slice(6, 8)));
  d.setUTCDate(d.getUTCDate() - 1);
  return ymd(d.getUTCFullYear(), d.getUTCMonth() + 1, d.getUTCDate());
}

/** Origine des heures GTFS d'un jour de service : midi moins 12 h (norme GTFS), minuit sauf les jours de changement d'heure. */
const serviceDayStart = (date: string) => zoned(+date.slice(0, 4), +date.slice(4, 6), +date.slice(6, 8), 12, 0, DEFAULT_TZ).getTime() - 12 * 3600_000;

/** Connexions (tronçons arrêt → arrêt suivant) circulant le jour local `date`, triées par départ. */
function connectionsFor(s: Snapshot, date: string): DayConnections {
  const cached = s.dayCache.get(date);
  if (cached) return cached;
  const prev = prevYmd(date);
  const prevShift = (serviceDayStart(prev) - serviceDayStart(date)) / 1000;
  const FIRST = -3600; // le jour du passage à l'heure d'hiver, la première heure locale précède l'origine GTFS
  const runs: [number, number][] = [];
  let size = 0;
  s.raw.trips.forEach((t, ti) => {
    const svc = s.serviceDates[t[1]];
    const n = s.tripStops[ti].length - 1;
    if (svc.has(date)) runs.push([ti, 0]);
    // Trajets de la veille après minuit (horaires GTFS ≥ 24:00:00).
    if (svc.has(prev) && s.tripDep[ti][n] >= 86400) runs.push([ti, prevShift]);
  });
  for (const [ti, sh] of runs) for (let k = 0; k < s.tripStops[ti].length - 1; k++) if (s.tripDep[ti][k] + sh >= FIRST) size++;
  // Tableaux typés de bout en bout : un grand réseau compte plusieurs centaines de milliers de tronçons par jour.
  const make = () => ({ dep: new Int32Array(size), arr: new Int32Array(size), from: new Int32Array(size), to: new Int32Array(size), trip: new Int32Array(size) });
  const u = make();
  let i = 0;
  for (const [ti, sh] of runs) {
    const st = s.tripStops[ti];
    for (let k = 0; k < st.length - 1; k++) {
      const dep = s.tripDep[ti][k] + sh;
      if (dep < FIRST) continue;
      u.dep[i] = dep;
      u.arr[i] = s.tripArr[ti][k + 1] + sh;
      u.from[i] = st[k];
      u.to[i] = st[k + 1];
      u.trip[i++] = ti;
    }
  }
  const order = new Uint32Array(size).map((_, k) => k).sort((a, b) => u.dep[a] - u.dep[b] || u.arr[a] - u.arr[b] || a - b);
  const c: DayConnections = { ...make(), count: size };
  order.forEach((from, k) => {
    c.dep[k] = u.dep[from];
    c.arr[k] = u.arr[from];
    c.from[k] = u.from[from];
    c.to[k] = u.to[from];
    c.trip[k] = u.trip[from];
  });
  // Mémoire bornée : au plus 9 jours, et moins pour un grand réseau (≈ 20 octets par tronçon).
  const kept = [...s.dayCache.values()].reduce((n, d) => n + d.count, 0);
  if (s.dayCache.size > 8 || kept + size > MAX_CACHED_CONNECTIONS) s.dayCache.clear();
  s.dayCache.set(date, c);
  return c;
}

export interface Point {
  lat: number;
  lon: number;
  label: string;
}

export type Mode = 'tram' | 'metro' | 'bus' | 'funicular' | 'other';
/** Types de ligne GTFS (route_type). 11 : trolleybus. */
const MODES: Record<number, Mode> = { 0: 'tram', 1: 'metro', 3: 'bus', 7: 'funicular', 11: 'bus' };

export type Leg =
  | { kind: 'walk'; from: string; to: string; departure: string; arrival: string; minutes: number; distanceM: number; estimated: true }
  | {
      kind: 'ride';
      line: string;
      lineColor: string | null;
      mode: Mode;
      headsign: string;
      from: TransitStop;
      to: TransitStop;
      departure: string;
      arrival: string;
      minutes: number;
      stops: number;
      vehicleAccessibility: 'declared_accessible_gtfs' | 'declared_not_accessible' | 'unknown';
    }
  | { kind: 'transfer'; at: string; to: string; minutes: number; estimated: true };

export interface Journey {
  departure: string;
  arrival: string;
  durationMinutes: number;
  transfers: number;
  legs: Leg[];
  /** « calculated » : horaires réels + marche estimée ; jamais « confirmé accessible » sans source. */
  accessibility: 'confirmed' | 'partially_declared' | 'not_confirmed';
  accessibilityNotes: string[];
  /** Arrêts et lignes du trajet déclarés NON accessibles par la source. */
  declaredInaccessible: string[];
}

export interface JourneyOptions {
  speedKmh: number;
  maxWalkMinutes: number;
  /** Marge de correspondance (s), plus longue pour un fauteuil ou une aide à la marche. */
  transferBufferS: number;
  /** Marge (s) avant la première montée. Absente : partir tout de suite et monter dans le premier véhicule. */
  boardingBufferS?: number;
  /** Fauteuil : éviter les arrêts et véhicules déclarés non accessibles tant qu'un autre trajet existe. */
  avoidInaccessible?: boolean;
  /** Arrêts où l'on ne peut ni monter, ni descendre, ni changer (ascenseur dit en panne). Toujours respecté. */
  avoidStops?: ReadonlySet<string>;
  tz?: string;
}

export function serviceWindow(s: Snapshot) {
  return { validFrom: s.raw.source.validFrom, validTo: s.raw.source.validTo };
}

export class OutOfValidityError extends Error {}

function nearbyStops(s: Snapshot, p: Point, opts: JourneyOptions) {
  const out: { stop: number; seconds: number; meters: number }[] = [];
  s.stops.forEach((st, i) => {
    const m = distanceM(p.lat, p.lon, st.lat, st.lon);
    const sec = walkSeconds(m, opts.speedKmh);
    if (sec <= opts.maxWalkMinutes * 60) out.push({ stop: i, seconds: sec, meters: Math.round(m * WALK_DETOUR) });
  });
  return out;
}

/**
 * Itinéraire arrivant au plus tôt, en partant de `origin` à partir de `departAt`.
 * Avec `avoidInaccessible`, un arrêt déclaré non accessible n'est utilisé que faute d'autre solution, et signalé.
 */
export function earliestArrival(s: Snapshot, origin: Point, dest: Point, departAt: Date, opts: JourneyOptions): Journey | null {
  return (opts.avoidInaccessible ? search(s, origin, dest, departAt, opts, true) : null) ?? search(s, origin, dest, departAt, opts, false);
}

function search(s: Snapshot, origin: Point, dest: Point, departAt: Date, opts: JourneyOptions, strict: boolean): Journey | null {
  // Les horaires sont ceux du réseau (France) : le fuseau du profil ne les décale pas.
  const lp = localParts(departAt, DEFAULT_TZ);
  const date = ymd(lp.year, lp.month, lp.day);
  const { validFrom, validTo } = serviceWindow(s);
  if (date < validFrom || date > validTo) throw new OutOfValidityError(date);
  const midnight = serviceDayStart(date);
  const t0 = Math.round((departAt.getTime() - midnight) / 1000);
  const toDate = (sec: number) => new Date(midnight + sec * 1000).toISOString();

  // Trajet direct sans transport si la destination est à portée.
  const directM = distanceM(origin.lat, origin.lon, dest.lat, dest.lon);
  const directS = walkSeconds(directM, opts.speedKmh);

  const n = s.stops.length;
  const INF = 1e9;
  const arr = new Float64Array(n).fill(INF);
  const ready = new Float64Array(n).fill(INF);
  type Ptr = { kind: 'origin'; walkS: number; meters: number } | { kind: 'ride'; enter: number; exit: number } | { kind: 'foot'; from: number; seconds: number };
  const ptr: (Ptr | null)[] = new Array(n).fill(null);
  for (const o of nearbyStops(s, origin, opts)) {
    arr[o.stop] = t0 + o.seconds;
    ready[o.stop] = t0 + o.seconds + (opts.boardingBufferS ?? 0);
    ptr[o.stop] = { kind: 'origin', walkS: o.seconds, meters: o.meters };
  }
  const targets = new Map<number, { seconds: number; meters: number }>();
  for (const d of nearbyStops(s, dest, opts)) targets.set(d.stop, { seconds: d.seconds, meters: d.meters });
  if (!targets.size && directS > opts.maxWalkMinutes * 60) return null;

  let best = directS <= opts.maxWalkMinutes * 60 ? t0 + directS : INF;
  let bestStop = -1;
  const c = connectionsFor(s, date);
  const enter = new Int32Array(s.raw.trips.length).fill(-1);
  const closed = (stop: number) => (strict && s.stops[stop].accessibility === 'declared_not_accessible') || !!opts.avoidStops?.has(s.stops[stop].id);
  // Recherche binaire du premier départ ≥ t0.
  let lo = 0;
  let hi = c.count;
  while (lo < hi) {
    const mid = (lo + hi) >> 1;
    if (c.dep[mid] < t0) lo = mid + 1;
    else hi = mid;
  }
  for (let i = lo; i < c.count; i++) {
    if (c.dep[i] >= best) break;
    const trip = c.trip[i];
    if (strict && s.raw.trips[trip][3] === 'no') continue;
    if (enter[trip] < 0 && ready[c.from[i]] <= c.dep[i] && !closed(c.from[i])) enter[trip] = i;
    if (enter[trip] < 0) continue;
    const to = c.to[i];
    if (c.arr[i] < arr[to] && !closed(to)) {
      arr[to] = c.arr[i];
      ready[to] = c.arr[i] + opts.transferBufferS;
      ptr[to] = { kind: 'ride', enter: enter[trip], exit: i };
      const t = targets.get(to);
      if (t && c.arr[i] + t.seconds < best) {
        best = c.arr[i] + t.seconds;
        bestStop = to;
      }
      for (const fp of s.footpaths[to]) {
        const a = c.arr[i] + fp.seconds;
        if (a < arr[fp.to]) {
          arr[fp.to] = a;
          ready[fp.to] = a + opts.transferBufferS;
          ptr[fp.to] = { kind: 'foot', from: to, seconds: fp.seconds };
          const t2 = targets.get(fp.to);
          if (t2 && a + t2.seconds < best) {
            best = a + t2.seconds;
            bestStop = fp.to;
          }
        }
      }
    }
  }
  if (best >= INF) return null;
  if (bestStop < 0) {
    return {
      departure: toDate(t0),
      arrival: toDate(best),
      durationMinutes: Math.round((best - t0) / 60),
      transfers: 0,
      legs: [{ kind: 'walk', from: origin.label, to: dest.label, departure: toDate(t0), arrival: toDate(best), minutes: Math.round(directS / 60), distanceM: Math.round(directM * WALK_DETOUR), estimated: true }],
      accessibility: 'not_confirmed',
      accessibilityNotes: ['Trajet direct sans transport : durée estimée à partir de la distance, état des trottoirs non vérifié.'],
      declaredInaccessible: [],
    };
  }

  // Reconstruction du trajet.
  const rev: Leg[] = [];
  const finalT = targets.get(bestStop)!;
  rev.push({ kind: 'walk', from: s.stops[bestStop].name, to: dest.label, departure: toDate(arr[bestStop]), arrival: toDate(best), minutes: Math.round(finalT.seconds / 60), distanceM: finalT.meters, estimated: true });
  let cur = bestStop;
  let guard = 0;
  let firstDeparture = t0;
  let boarding = t0;
  while (guard++ < 50) {
    const p = ptr[cur]!;
    if (p.kind === 'origin') {
      // Partir au bon moment, pas à l'heure demandée : sinon l'attente à l'arrêt (parfois des heures) resterait invisible.
      firstDeparture = Math.max(t0, boarding - p.walkS - Math.max(opts.transferBufferS, opts.boardingBufferS ?? 0));
      rev.push({ kind: 'walk', from: origin.label, to: s.stops[cur].name, departure: toDate(firstDeparture), arrival: toDate(firstDeparture + p.walkS), minutes: Math.round(p.walkS / 60), distanceM: p.meters, estimated: true });
      break;
    }
    if (p.kind === 'foot') {
      rev.push({ kind: 'transfer', at: s.stops[p.from].name, to: s.stops[cur].name, minutes: Math.max(1, Math.round(p.seconds / 60)), estimated: true });
      cur = p.from;
      continue;
    }
    const ti = c.trip[p.exit];
    const t = s.raw.trips[ti];
    const route = s.raw.routes[t[0]];
    const fromStop = c.from[p.enter];
    boarding = c.dep[p.enter];
    rev.push({
      kind: 'ride',
      line: route.short,
      lineColor: route.color,
      mode: MODES[route.type] ?? 'other',
      headsign: s.raw.headsigns[t[2]],
      from: s.stops[fromStop],
      to: s.stops[cur],
      departure: toDate(c.dep[p.enter]),
      arrival: toDate(c.arr[p.exit]),
      minutes: Math.round((c.arr[p.exit] - c.dep[p.enter]) / 60),
      stops: p.exit - p.enter >= 0 ? countStops(c, p.enter, p.exit) : 1,
      vehicleAccessibility: t[3] === 'yes' ? 'declared_accessible_gtfs' : t[3] === 'no' ? 'declared_not_accessible' : 'unknown',
    });
    cur = fromStop;
  }
  const legs = rev.reverse();
  const rides = legs.filter((l): l is Extract<Leg, { kind: 'ride' }> => l.kind === 'ride');
  const notes: string[] = [];
  const stopsUsed = rides.flatMap((r) => [r.from, r.to]);
  const unknownStops = stopsUsed.filter((x) => x.accessibility === 'unknown');
  const notAccessible = stopsUsed.filter((x) => x.accessibility === 'declared_not_accessible');
  const closedLines = [...new Set(rides.filter((r) => r.vehicleAccessibility === 'declared_not_accessible').map((r) => r.line))];
  const vehiclesUnknown = rides.some((r) => r.vehicleAccessibility === 'unknown');
  const closedStops = [...new Set(notAccessible.map((x) => x.name))];
  if (closedStops.length) notes.push(`${accord(closedStops.length, 'Arrêt déclaré non accessible', 'Arrêts déclarés non accessibles')} : ${closedStops.join(', ')}.`);
  if (closedLines.length) notes.push(`Véhicules déclarés non accessibles sur la ligne ${closedLines.join(', ')}.`);
  if (unknownStops.length) notes.push(`Accessibilité non renseignée pour : ${[...new Set(unknownStops.map((x) => x.name))].join(', ')}.`);
  if (vehiclesUnknown) notes.push("Accessibilité des véhicules non renseignée par l'exploitant dans les données publiées.");
  notes.push('Horaires théoriques (GTFS) : retards, travaux et pannes d’ascenseur ne sont pas pris en compte.');
  notes.push('Trajets à pied ou en fauteuil estimés depuis la distance à vol d’oiseau (× 1,3).');
  const allDeclared = stopsUsed.every((x) => x.accessibility.startsWith('declared_accessible')) && rides.every((r) => r.vehicleAccessibility === 'declared_accessible_gtfs');
  const someDeclared = stopsUsed.some((x) => x.accessibility.startsWith('declared_accessible'));
  return {
    departure: toDate(firstDeparture),
    arrival: toDate(best),
    durationMinutes: Math.round((best - firstDeparture) / 60),
    transfers: Math.max(0, rides.length - 1),
    legs,
    // « confirmed » exigerait arrêts ET véhicules déclarés accessibles par une source : jamais déduit.
    accessibility: allDeclared ? 'confirmed' : someDeclared && !notAccessible.length && !closedLines.length ? 'partially_declared' : 'not_confirmed',
    accessibilityNotes: notes,
    declaredInaccessible: [...new Set(notAccessible.map((x) => `arrêt ${x.name}`)), ...closedLines.map((l) => `ligne ${l}`)],
  };
}

function countStops(c: DayConnections, enter: number, exit: number) {
  // Nombre de tronçons du même trajet entre l'embarquement et la descente.
  let k = 0;
  const trip = c.trip[exit];
  for (let i = enter; i <= exit; i++) if (c.trip[i] === trip) k++;
  return k;
}

/**
 * Dernier départ possible depuis `origin` pour arriver à `dest` avant `arriveBy` :
 * recherche des départs par pas de 10 min en remontant (au plus `windowMinutes`).
 */
export function latestDepartureBefore(s: Snapshot, origin: Point, dest: Point, notBefore: Date, arriveBy: Date, opts: JourneyOptions): Journey | null {
  // Toute la fenêtre d'abord sans arrêt non accessible : partir 10 min plus tôt vaut mieux qu'un arrêt infranchissable.
  if (opts.avoidInaccessible) {
    const j = latestIn(s, origin, dest, notBefore, arriveBy, opts, true);
    if (j) return j;
  }
  return latestIn(s, origin, dest, notBefore, arriveBy, opts, false);
}

function latestIn(s: Snapshot, origin: Point, dest: Point, notBefore: Date, arriveBy: Date, opts: JourneyOptions, strict: boolean): Journey | null {
  let bestJ: Journey | null = null;
  for (let t = arriveBy.getTime() - 5 * 60000; t >= notBefore.getTime(); t -= 10 * 60000) {
    let j: Journey | null;
    try {
      j = search(s, origin, dest, new Date(t), opts, strict);
    } catch (e) {
      if (e instanceof OutOfValidityError) return null;
      throw e;
    }
    if (j && new Date(j.arrival).getTime() <= arriveBy.getTime()) {
      bestJ = j;
      break;
    }
  }
  return bestJ;
}

/** Même recherche, à la minute près : le tout dernier départ qui arrive encore à temps. */
export function lastDepartureBefore(s: Snapshot, origin: Point, dest: Point, notBefore: Date, arriveBy: Date, opts: JourneyOptions): Journey | null {
  let best = latestDepartureBefore(s, origin, dest, notBefore, arriveBy, opts);
  // Un trajet dont l'accessibilité est déclarée mauvaise n'en remplace jamais un meilleur, même s'il part plus tard.
  const worse = (j: Journey) => !!opts.avoidInaccessible && !!best && j.declaredInaccessible.length > best.declaredInaccessible.length;
  for (let guard = 0; best && guard < 60; guard++) {
    const next = earliestArrival(s, origin, dest, new Date(new Date(best.departure).getTime() + 60_000), opts);
    if (!next || new Date(next.arrival) > arriveBy || worse(next)) break;
    best = next;
  }
  return best;
}

export function searchStops(s: Snapshot, q: string, limit = 10) {
  const norm = (x: string) => x.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase();
  const nq = norm(q.trim());
  if (!nq) return [];
  const byName = new Map<string, TransitStop & { stopIds: string[] }>();
  for (const st of s.stops) {
    if (!norm(st.name).includes(nq)) continue;
    const key = st.name;
    const ex = byName.get(key);
    if (ex) ex.stopIds.push(st.id);
    else byName.set(key, { ...st, stopIds: [st.id] });
  }
  return [...byName.values()]
    .sort((a, b) => (norm(a.name).startsWith(nq) ? 0 : 1) - (norm(b.name).startsWith(nq) ? 0 : 1) || a.name.localeCompare(b.name, 'fr'))
    .slice(0, limit);
}

export function stopById(s: Snapshot, id: string) {
  return s.stops.find((x) => x.id === id) ?? null;
}

/** En dessous, un nouveau fichier d'horaires doit être récupéré : la personne est prévenue. */
export const EXPIRING_DAYS = 14;
export interface Freshness {
  state: 'current' | 'expiring' | 'expired' | 'not_started';
  /** Jours restants, dernier jour compris ; négatif si la période est finie. */
  daysLeft: number;
  /** Phrase prête à afficher. */
  label: string;
}
const frDate = (x: string) => `${x.slice(6, 8)}/${x.slice(4, 6)}/${x.slice(0, 4)}`;
const dayNumber = (x: string) => Date.UTC(+x.slice(0, 4), +x.slice(4, 6) - 1, +x.slice(6, 8)) / 86400_000;
export const periodLabel = (s: Snapshot) => `du ${frDate(s.raw.source.validFrom)} au ${frDate(s.raw.source.validTo)}`;

/**
 * Fraîcheur des horaires, à la date `now` dans le fuseau du réseau.
 * Hors période, le calcul est déjà refusé (OutOfValidityError) : ceci sert à le dire à l'écran, et à prévenir avant.
 */
export function freshness(s: Snapshot, now = new Date()): Freshness {
  const lp = localParts(now, DEFAULT_TZ);
  const today = ymd(lp.year, lp.month, lp.day);
  const { validFrom, validTo } = serviceWindow(s);
  const daysLeft = dayNumber(validTo) - dayNumber(today);
  const name = `Horaires ${s.network.short}`;
  if (daysLeft < 0) return { state: 'expired', daysLeft, label: `${name} périmés depuis le ${frDate(validTo)} : aucun trajet n’est calculé.` };
  if (today < validFrom) return { state: 'not_started', daysLeft, label: `${name} valables seulement à partir du ${frDate(validFrom)}.` };
  if (daysLeft <= EXPIRING_DAYS) return { state: 'expiring', daysLeft, label: `${name} valables jusqu’au ${frDate(validTo)} : ils expirent ${daysLeft === 0 ? 'ce soir' : daysLeft === 1 ? 'demain' : `dans ${daysLeft} jours`}.` };
  return { state: 'current', daysLeft, label: `${name} publiés, valables ${periodLabel(s)}.` };
}

/** Réseaux connus dont les horaires ne sont pas sur ce serveur : dit clairement, jamais remplacé par une supposition. */
export const missingNetworks = () =>
  NETWORKS.filter((n) => !transitSnapshots().some((s) => s.network.id === n.id)).map((n) => ({
    network: n.short,
    city: n.city,
    label: `Horaires ${n.short} (${n.city}) non disponibles dans UNLIMITED pour l’instant : les trajets y ont une durée estimée, non calculée.`,
  }));

export function transitSource(s: Snapshot, now = new Date()) {
  const src = s.raw.source;
  return {
    network: s.network.short,
    name: src.name,
    agency: src.agency,
    agencyUrl: src.agencyUrl,
    agencyPhone: src.agencyPhone,
    licence: src.licence,
    url: src.url,
    feedVersion: src.feedVersion,
    validFrom: src.validFrom,
    validTo: src.validTo,
    freshness: freshness(s, now),
    stopsWithDeclaredAccessibility: s.stops.filter((x) => x.accessibility !== 'unknown').length,
    stopsTotal: s.stops.length,
    vehiclesWithDeclaredAccessibility: src.gtfsWheelchairTrips,
  };
}
