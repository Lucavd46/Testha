import { prisma } from '../../lib/prisma';
import type { FullProfile } from '../profile/service';
import {
  earliestArrival,
  latestDepartureBefore,
  OutOfValidityError,
  SPEED_KMH,
  stopById,
  transitSnapshot,
  transitSource,
  type Journey,
  type JourneyOptions,
  type Point,
} from './transit';

/**
 * Freedom Move : estimation de trajet pour le Freedom Planner et le Copilot.
 * Trois niveaux, toujours affichés tels quels :
 *  - « calculated »  : itinéraire calculé sur les horaires théoriques réels (GTFS) ;
 *  - « fixed_estimate » : durée forfaitaire (aucun calcul possible : pas d'arrêt de départ, hors zone…) ;
 *  - l'accessibilité du trajet est un champ séparé : jamais « confirmée » sans source déclarative.
 */

/** Alternatives vérifiées (source citée). Revérifiées le 2026-12-19. */
export const MOBILITY_ALTERNATIVES = [
  {
    id: 'handistan',
    name: 'Handistan — transport adapté du réseau STAN',
    phone: '03 83 51 05 43',
    url: 'https://www.reseau-stan.com/se-deplacer/accessibilite/un-reseau-amenage',
    details: "Service de transport adapté sur toute la Métropole du Grand Nancy, au tarif des transports en commun. Accès sur constitution d'un dossier ; horaires et délais de réservation à demander au service.",
    source: 'Guide « Se déplacer à Nancy et dans le Grand Nancy 2025-2026 », Destination Nancy',
    sourceUrl: 'https://www.nancy-tourisme.fr/app/uploads/nancy/2025/07/Se-deplacer-a-Nancy-et-dans-le-Grand-Nancy-2025-2026.pdf',
  },
  {
    id: 'stan_info',
    name: 'Information voyageurs STAN',
    phone: '03 83 30 08 08',
    url: 'https://www.reseau-stan.com/',
    details: 'Pour vérifier le jour même les perturbations, travaux et l’état des équipements.',
    source: 'Données GTFS STAN (agency.txt)',
    sourceUrl: null,
  },
] as const;

export function journeyOptions(profile: Pick<FullProfile, 'mobilityModes' | 'sensitive' | 'timeZone'>): JourneyOptions & { speedSource: string } {
  const modes = profile.mobilityModes.length ? profile.mobilityModes : ['walking'];
  // Le mode le plus lent l'emporte (prudence).
  const speed = Math.min(...modes.map((m) => SPEED_KMH[m] ?? SPEED_KMH.other));
  const slow = modes.some((m) => m !== 'walking');
  return {
    speedKmh: speed,
    maxWalkMinutes: profile.sensitive.maxWalkMinutes ?? 10,
    transferBufferS: (profile.sensitive.transferBufferMinutes ?? (slow ? 6 : 4)) * 60,
    tz: profile.timeZone,
    speedSource: `vitesse prudente supposée de ${String(speed).replace('.', ',')} km/h`,
  };
}

export type TravelEstimate =
  | {
      method: 'calculated';
      outbound: Journey | null;
      /** Dernier retour possible avant l'heure limite, ou trajet de retour après l'activité. */
      inbound: Journey | null;
      inboundReason: string | null;
      homeStop: { id: string; name: string };
      source: ReturnType<typeof transitSource>;
      assumptions: string[];
      alternatives: typeof MOBILITY_ALTERNATIVES;
      obstacles: { id: string; kind: string; description: string | null; createdAt: Date }[];
    }
  | {
      method: 'fixed_estimate';
      minutes: number;
      reason: string;
      alternatives: typeof MOBILITY_ALTERNATIVES;
    };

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
): Promise<TravelEstimate> {
  const fixed = (reason: string): TravelEstimate => ({ method: 'fixed_estimate', minutes: fixedMinutes, reason, alternatives: MOBILITY_ALTERNATIVES });
  const snap = transitSnapshot();
  if (!snap) return fixed('Horaires de transport non disponibles sur ce serveur.');
  if (!profile.transportPrefs.includes('public_transport') && profile.transportPrefs.length) {
    return fixed('Les transports en commun ne font pas partie de vos préférences : durée forfaitaire.');
  }
  const homeId = profile.sensitive.homeStopId;
  const home = homeId ? stopById(snap, homeId) : null;
  if (!home) return fixed('Choisissez votre arrêt de départ habituel (Profil › Déplacements) pour calculer un trajet réel.');
  if (dest.lat == null || dest.lon == null) return fixed("Coordonnées du lieu inconnues : calcul d'itinéraire impossible.");
  const opts = journeyOptions(profile);
  const origin: Point = { lat: home.lat, lon: home.lon, label: home.name };
  const target: Point = { lat: dest.lat, lon: dest.lon, label: dest.name };
  let outbound: Journey | null = null;
  try {
    // Arriver à l'heure : dernier départ qui arrive avant `arriveBy` (fenêtre de 3 h).
    outbound = latestDepartureBefore(snap, origin, target, new Date(arriveBy.getTime() - 3 * 3600_000), arriveBy, opts);
  } catch (e) {
    if (!(e instanceof OutOfValidityError)) throw e;
  }
  const { validFrom, validTo } = transitSource(snap);
  const fmt = (x: string) => `${x.slice(6, 8)}/${x.slice(4, 6)}/${x.slice(0, 4)}`;
  if (!outbound) {
    let reason = `Aucun trajet en transports en commun trouvé depuis ${home.name} (marche maximale ${opts.maxWalkMinutes} min).`;
    try {
      earliestArrival(snap, origin, target, arriveBy, opts);
    } catch (e) {
      if (e instanceof OutOfValidityError) reason = `Date hors de la période des horaires publiés (${fmt(validFrom)} – ${fmt(validTo)}).`;
    }
    return fixed(reason);
  }
  let inbound: Journey | null = null;
  let inboundReason: string | null = null;
  try {
    if (returnDeadline) {
      inbound = latestDepartureBefore(snap, target, origin, leaveAfter, returnDeadline, opts);
      if (!inbound) inboundReason = `Aucun retour en transports en commun ne permet d'être rentré avant l'heure limite.`;
    } else {
      inbound = earliestArrival(snap, target, origin, leaveAfter, opts);
      // Un retour qui arrive le lendemain matin n'est pas un retour de soirée.
      if (inbound && new Date(inbound.departure).getTime() - leaveAfter.getTime() > 90 * 60000) {
        inboundReason = `Plus de transport en commun utilisable après la fin (prochain départ à ${new Date(inbound.departure).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit', timeZone: profile.timeZone })}).`;
        inbound = null;
      } else if (!inbound) inboundReason = 'Aucun retour en transports en commun trouvé après la fin.';
    }
  } catch (e) {
    if (!(e instanceof OutOfValidityError)) throw e;
    inboundReason = 'Retour hors de la période des horaires publiés.';
  }
  const obstacles = await obstaclesNear([origin, target, ...(outbound?.legs ?? []).flatMap((l) => (l.kind === 'ride' ? [l.from, l.to] : []))]);
  return {
    method: 'calculated',
    outbound,
    inbound,
    inboundReason,
    homeStop: { id: home.id, name: home.name },
    source: transitSource(snap),
    assumptions: [
      `Marche ou fauteuil : ${opts.speedSource}, distance à vol d'oiseau × 1,3.`,
      `Marge de correspondance : ${Math.round(opts.transferBufferS / 60)} min.`,
      'Horaires théoriques : vérifiez les perturbations le jour même.',
    ],
    alternatives: MOBILITY_ALTERNATIVES,
    obstacles,
  };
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
    select: { id: true, kind: true, description: true, createdAt: true },
    take: 20,
  });
  return rows;
}
