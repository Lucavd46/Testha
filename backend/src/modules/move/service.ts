import { prisma } from '../../lib/prisma';
import { isContested } from '../places/reports';
import type { FullProfile } from '../profile/service';
import {
  earliestArrival,
  findStop,
  lastDepartureBefore,
  freshness,
  latestDepartureBefore,
  OutOfValidityError,
  periodLabel,
  SPEED_KMH,
  transitSnapshots,
  transitSource,
  type Journey,
  type JourneyOptions,
  type Point,
  type Snapshot,
} from './transit';
import { needsStepFree } from '../places/accessibility';
import { alternativesAt, networkAt, type Alternative } from './networks';

/**
 * Freedom Move : estimation de trajet pour le Freedom Planner et le Copilot.
 * Trois niveaux, toujours affichés tels quels :
 *  - « calculated »  : itinéraire calculé sur les horaires théoriques réels (GTFS) ;
 *  - « fixed_estimate » : durée forfaitaire (aucun calcul possible : pas d'arrêt de départ, hors zone…) ;
 *  - l'accessibilité du trajet est un champ séparé : jamais « confirmée » sans source déclarative.
 */

export function journeyOptions(profile: Pick<FullProfile, 'mobilityModes' | 'sensitive' | 'timeZone'>): JourneyOptions & { speedSource: string } {
  const modes = profile.mobilityModes.length ? profile.mobilityModes : ['walking'];
  // Le mode le plus lent l'emporte (prudence).
  const speed = Math.min(...modes.map((m) => SPEED_KMH[m] ?? SPEED_KMH.other));
  const slow = modes.some((m) => m !== 'walking');
  // 4 min est la valeur d'origine du profil, pas un choix : trop court en fauteuil ou avec une aide à la marche.
  const chosen = profile.sensitive.transferBufferMinutes;
  return {
    speedKmh: speed,
    maxWalkMinutes: profile.sensitive.maxWalkMinutes ?? 10,
    transferBufferS: (chosen == null || chosen === 4 ? (slow ? 6 : 4) : chosen) * 60,
    avoidInaccessible: needsStepFree(profile),
    tz: profile.timeZone,
    speedSource: `vitesse prudente supposée de ${String(speed).replace('.', ',')} km/h`,
  };
}

/** Fichier d'horaires périmé, ou date trop lointaine : la phrase dit lequel des deux. */
const outOfPeriod = (s: Snapshot) => {
  const f = freshness(s);
  return f.state === 'expired' ? f.label : `Date hors de la période des horaires publiés ${s.network.short} (${periodLabel(s)}) : aucun trajet calculé.`;
};

export type TravelEstimate =
  | {
      method: 'calculated';
      outbound: Journey | null;
      /** Premier retour utilisable après l'activité, arrivant avant l'heure limite s'il y en a une. */
      inbound: Journey | null;
      inboundReason: string | null;
      /** Retour qui existe mais arrive après l'heure limite : montré pour expliquer le refus, jamais retenu en silence. */
      lateInbound?: Journey | null;
      /** Dernier retour qui respecte l'heure limite (marge comprise) : dit jusqu'à quand on peut rester. */
      latestInbound?: Journey | null;
      /** Aucun autre retour raisonnable après celui-ci. */
      lastReturn: boolean;
      homeStop: { id: string; name: string };
      /** Arrêt de retour, seulement s'il diffère de celui de départ. */
      returnStop?: { id: string; name: string };
      /** Le retour se fait sans transport publié : durée dite par la personne, ou inconnue. */
      returnByRoad?: true;
      source: ReturnType<typeof transitSource>;
      assumptions: string[];
      alternatives: Alternative[];
      obstacles: Obstacle[];
    }
  | {
      method: 'fixed_estimate';
      minutes: number;
      reason: string;
      alternatives: Alternative[];
      /** Obstacles publiés près du lieu : ils comptent aussi en taxi ou en transport adapté. */
      obstacles: Obstacle[];
    };
type Obstacle = { id: string; kind: string; description: string | null; createdAt: Date; observedOn: string; /** Quelqu'un est passé depuis et ne l'a pas vu. */ contested: boolean };

/** Réglages de « Vérifier ma sortie » (planner/doorToDoor.ts). */
export interface TravelOptions {
  /** Marge dite par la personne avant chaque montée ; 0 est une vraie réponse. */
  connectionMinutes?: number | null;
  /** Calcule aussi le dernier retour possible, en gardant cette marge avant l'heure limite. */
  latestReturn?: { from: Date; comfortMinutes: number };
  /** Rentrer à un autre arrêt que celui de départ. */
  returnStopId?: string | null;
  returnByRoad?: boolean;
}

/** Au-delà, attendre un départ n'est plus un retour de sortie. */
const MAX_WAIT_MS = 90 * 60_000;

/**
 * Estimation aller / retour entre l'arrêt habituel et un lieu.
 * `arriveBy` : heure souhaitée d'arrivée ; `leaveAfter` : fin de l'activité.
 */
export async function estimateTravel(
  profile: Pick<FullProfile, 'mobilityModes' | 'sensitive' | 'timeZone' | 'transportPrefs'>,
  dest: { lat: number | null; lon: number | null; name: string },
  arriveBy: Date,
  leaveAfter: Date,
  returnDeadline: Date | null,
  fixedMinutes: number,
  options: TravelOptions = {},
): Promise<TravelEstimate> {
  const home = findStop(profile.sensitive.homeStopId);
  // Numéros utiles là où se passe la sortie ; à défaut de position, ceux du réseau habituel.
  const alternatives = dest.lat != null && dest.lon != null ? alternativesAt({ lat: dest.lat, lon: dest.lon }) : (home?.snapshot.network.alternatives ?? []);
  const fixed = async (reason: string): Promise<TravelEstimate> => ({
    method: 'fixed_estimate',
    minutes: fixedMinutes,
    reason,
    alternatives,
    obstacles: dest.lat != null && dest.lon != null ? await obstaclesNear([{ lat: dest.lat, lon: dest.lon }]) : [],
  });
  if (!transitSnapshots().length) return fixed('Horaires de transport non disponibles sur ce serveur.');
  if (!profile.transportPrefs.includes('public_transport') && profile.transportPrefs.length) {
    return fixed('Les transports en commun ne font pas partie de vos préférences : durée forfaitaire.');
  }
  const zone = dest.lat != null && dest.lon != null ? networkAt({ lat: dest.lat, lon: dest.lon }) : null;
  if (zone && !transitSnapshots().some((s) => s.network.id === zone.id)) {
    return fixed(`Horaires du réseau ${zone.short} non disponibles dans UNLIMITED pour l’instant : aucun trajet calculé.`);
  }
  if (!home) return fixed('Choisissez votre arrêt de départ habituel (Profil › Déplacements) pour calculer un trajet réel.');
  if (dest.lat == null || dest.lon == null) return fixed("Coordonnées du lieu inconnues : calcul d'itinéraire impossible.");
  const { snapshot: snap, stop } = home;
  if (zone && zone.id !== snap.network.id) return fixed(`Ce lieu est hors du réseau ${snap.network.short} de votre arrêt habituel : aucun trajet calculé.`);
  const base = journeyOptions(profile);
  if (options.connectionMinutes != null) base.transferBufferS = options.connectionMinutes * 60;
  const opts = { ...base, boardingBufferS: base.transferBufferS };
  const origin: Point = { lat: stop.lat, lon: stop.lon, label: stop.name };
  const target: Point = { lat: dest.lat, lon: dest.lon, label: dest.name };
  // Un arrêt de retour d'un autre réseau, ou disparu, ne donne aucun retour publié.
  const other = options.returnStopId && options.returnStopId !== stop.id ? findStop(options.returnStopId) : null;
  const byRoad = options.returnByRoad || (!!options.returnStopId && options.returnStopId !== stop.id && other?.snapshot !== snap);
  const backTo: Point = other ? { lat: other.stop.lat, lon: other.stop.lon, label: other.stop.name } : origin;
  let outbound: Journey | null = null;
  try {
    // Arriver à l'heure : dernier départ qui arrive avant `arriveBy` (fenêtre de 3 h).
    outbound = latestDepartureBefore(snap, origin, target, new Date(arriveBy.getTime() - 3 * 3600_000), arriveBy, opts);
  } catch (e) {
    if (!(e instanceof OutOfValidityError)) throw e;
  }
  if (!outbound) {
    let reason = `Aucun trajet en transports en commun trouvé depuis ${stop.name} (marche maximale ${opts.maxWalkMinutes} min).`;
    try {
      earliestArrival(snap, origin, target, arriveBy, opts);
    } catch (e) {
      if (e instanceof OutOfValidityError) reason = outOfPeriod(snap);
    }
    return fixed(reason);
  }
  let inbound: Journey | null = null;
  let inboundReason: string | null = null;
  let lastReturn = false;
  let lateInbound: Journey | null = null;
  let latestInbound: Journey | null = null;
  if (!byRoad) try {
    // Rentrer dès que possible après la fin, jamais « au dernier moment avant l'heure limite ».
    inbound = earliestArrival(snap, target, backTo, leaveAfter, opts);
    const late = (j: Journey) => !!returnDeadline && new Date(j.arrival) > returnDeadline;
    if (!inbound) inboundReason = 'Aucun retour en transports en commun trouvé après la fin.';
    else if (new Date(inbound.departure).getTime() - leaveAfter.getTime() > MAX_WAIT_MS) {
      // Un retour qui part le lendemain matin n'est pas un retour de soirée.
      inboundReason = `Plus de transport en commun utilisable après la fin (prochain départ à ${new Date(inbound.departure).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit', timeZone: profile.timeZone })}).`;
      inbound = null;
    } else if (late(inbound)) {
      inboundReason = "Aucun retour en transports en commun ne permet d'être rentré avant l'heure limite.";
      lateInbound = inbound;
      inbound = null;
    } else {
      const [first, ride] = inbound.legs;
      if (ride?.kind === 'ride' && first.kind === 'walk') {
        // Et si ce départ est manqué d'une minute ?
        const missed = new Date(new Date(ride.departure).getTime() + 60_000 - first.minutes * 60_000);
        const next = earliestArrival(snap, target, backTo, missed, base);
        // Un arrêt non accessible n'est pas une solution de secours.
        lastReturn = !next || late(next) || (next.declaredInaccessible.length > 0 && !inbound.declaredInaccessible.length) || new Date(next.departure).getTime() - missed.getTime() > MAX_WAIT_MS;
      }
    }
    const ask = options.latestReturn;
    if (ask && returnDeadline) latestInbound = lastDepartureBefore(snap, target, backTo, ask.from, new Date(returnDeadline.getTime() - ask.comfortMinutes * 60_000), opts);
  } catch (e) {
    if (!(e instanceof OutOfValidityError)) throw e;
    inboundReason = `Retour hors de la période des horaires publiés (${periodLabel(snap)}).`;
  }
  const obstacles = await obstaclesNear([origin, target, ...(other ? [backTo] : []), ...[...outbound.legs, ...((inbound ?? lateInbound)?.legs ?? [])].flatMap((l) => (l.kind === 'ride' ? [l.from, l.to] : []))]);
  return {
    method: 'calculated',
    outbound,
    inbound,
    inboundReason,
    lastReturn,
    ...(lateInbound ? { lateInbound } : {}),
    ...(latestInbound ? { latestInbound } : {}),
    homeStop: { id: stop.id, name: stop.name },
    ...(other && !byRoad ? { returnStop: { id: other.stop.id, name: other.stop.name } } : {}),
    ...(byRoad ? { returnByRoad: true as const } : {}),
    source: transitSource(snap),
    assumptions: [
      `Marche ou fauteuil : ${opts.speedSource}, distance à vol d'oiseau × 1,3.`,
      `Marge de correspondance : ${Math.round(opts.transferBufferS / 60)} min.`,
      'Horaires théoriques : vérifiez les perturbations le jour même.',
    ],
    alternatives,
    obstacles,
  };
}

/** Arrivée au plus tôt en partant de l'arrêt à `from` ; null : aucun trajet publié utilisable. */
export function soonestArrival(profile: Pick<FullProfile, 'mobilityModes' | 'sensitive' | 'timeZone'>, dest: { lat: number | null; lon: number | null; name: string }, from: Date, connectionMinutes?: number | null): Date | null {
  const home = findStop(profile.sensitive.homeStopId);
  if (!home || dest.lat == null || dest.lon == null || networkAt({ lat: dest.lat, lon: dest.lon })?.id !== home.snapshot.network.id) return null;
  const base = journeyOptions(profile);
  if (connectionMinutes != null) base.transferBufferS = connectionMinutes * 60;
  try {
    const j = earliestArrival(home.snapshot, { lat: home.stop.lat, lon: home.stop.lon, label: home.stop.name }, { lat: dest.lat, lon: dest.lon, label: dest.name }, from, { ...base, boardingBufferS: base.transferBufferS });
    return j && new Date(j.departure).getTime() - from.getTime() <= MAX_WAIT_MS ? new Date(j.arrival) : null;
  } catch (e) {
    if (e instanceof OutOfValidityError) return null;
    throw e;
  }
}

/** Obstacles publiés (modérés, non expirés) à moins de 150 m des points du trajet. */
export async function obstaclesNear(points: { lat: number; lon: number }[]) {
  if (!points.length) return [];
  const d = 0.0015; // ≈ 150 m en latitude
  const rows = await prisma.obstacleReport.findMany({
    where: {
      status: 'PUBLISHED',
      expiresAt: { gt: new Date() },
      OR: points.map((p) => ({ lat: { gte: p.lat - d, lte: p.lat + d }, lon: { gte: p.lon - d * 1.5, lte: p.lon + d * 1.5 } })),
    },
    select: { id: true, kind: true, description: true, createdAt: true, observedOn: true, denials: { select: { observedOn: true } } },
    take: 20,
  });
  return rows.map(({ denials, observedOn, ...o }) => ({ ...o, observedOn: observedOn.toISOString().slice(0, 10), contested: isContested({ observedOn, denials }) }));
}
