import { nancyOnly } from '../../lib/catalogue';
import type { AccessibilityAttribute, Place, VenueEvent } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import type { ReportType } from '@prisma/client';
import { ACCESS_KEY_LABELS, accessLevel, checkNeeds, effectiveOf, hasEssentialUnknown, hasEssentialUnmet, isStale, matchScore, NEED_KEY, reasonLabel, needsStepFree, saysWheelchair, usesWheelchair, haversineKm, type AccessLevel, type NeedCheck } from '../places/accessibility';
import { demoFilter, knownCities } from '../places/service';
import { contestedTypes, openReports } from '../places/reports';
import type { FullProfile } from '../profile/service';
import { detectConflicts, isImmovable, overlaps, type Slot } from '../calendar/conflicts';
import { loadSlots } from '../calendar/routes';
import { parseIntent, STAY_END, type ParsedIntent } from './intent';
import { trustHeadline, type Finding, type FindingAction, type FindingState } from './findings';
import { addLocalDays, atLocalTime, fmtHm, localDateStr, localHour, localParts, startOfLocalDay } from '../../lib/tz';
import { accord, plural } from '../../lib/plural';
import { eventVisibility } from '../events/routes';
import { describeAnswer, loadAnswers, usable, withAnswers, type Answer, type Topic } from './answers';
import { afterStart, beforeStart, doorToDoor, returnSentence, type DoorSettings, type DoorToDoor } from './doorToDoor';
import { estimateTravel, type TravelEstimate } from '../move/service';
import { EXPIRING_DAYS, findStop } from '../move/transit';

/**
 * FREEDOM PLANNER — transforme une envie en projet réalisable.
 *
 * Principes :
 *  - aucune donnée inventée : ce qui n'est pas connu est affiché « à confirmer » ;
 *  - aucune action externe automatique : réservations et appels restent des actions de l'utilisateur ;
 *  - les soins, l'aide humaine et les routines fixes ne sont jamais déplacés par l'application.
 */

export type StepStatus = 'ok' | 'warning' | 'action_required' | 'info';
export interface PlanStep {
  id: 'accessibility' | 'tickets' | 'transport' | 'timing' | 'routines' | 'preparation' | 'alternatives' | 'schedule';
  title: string;
  status: StepStatus;
  summary: string;
  details: string[];
  userActions: string[];
}
export interface TimelineItem {
  time: string;
  iso: string;
  label: string;
  kind: 'prep' | 'transport' | 'activity' | 'return';
}
export interface PlaceOption {
  placeId: string;
  name: string;
  address: string;
  city: string;
  category: string;
  isDemo: boolean;
  accessLevel: AccessLevel;
  needs: NeedCheck[];
  score: number;
  /** false si un besoin indispensable est explicitement non satisfait. */
  compatible: boolean;
  event?: { id: string; title: string; startsAt: string; isDemo: boolean } | null;
  /** Lieu d'un événement Freedom Night non référencé dans UNLIMITED : aucune donnée d'accessibilité. */
  virtualVenue?: boolean;
}
export interface PlanContent {
  version: 1;
  intent: Omit<ParsedIntent, 'date'> & { date: string };
  feasibility: 'ready' | 'needs_confirmation' | 'blocked';
  feasibilityReasons: string[];
  /** Raisons tirées des besoins : comparées besoin par besoin après la validation (planner/routes.ts). */
  needReasons?: string[];
  place: PlaceOption | null;
  alternatives: PlaceOption[];
  steps: PlanStep[];
  timeline: TimelineItem[];
  window: { prepStart: string; departure: string; start: string; end: string; homeArrival: string } | null;
  disclaimers: string[];
  generatedAt: string;
  /** Engagements et routines qui chevauchent la sortie (clé stable), pour détecter un changement avant validation. */
  conflictKeys?: string[];
  /** Fuseau utilisé pour les heures du plan. */
  timeZone?: string;
  /** Freedom Move : trajet calculé (horaires réels) ou durée forfaitaire, avec ses limites. */
  travel?: TravelEstimate;
  /** Heure limite de retour appliquée (ISO), si définie dans le profil. */
  returnDeadline?: string | null;
  /** Freedom Night : événement réel à l'origine du plan. */
  cultureEvent?: CultureEventRef | null;
  /** Vague 8 : ce qui est vérifié, incertain, manquant ou bloquant. Absent des plans plus anciens. */
  findings?: Finding[];
  /** Information indispensable non sûre, à dire avant tout le reste. */
  headline?: string | null;
  /** Solution de repli appliquée à ce plan (planner/fallback.ts), rejouée à chaque recalcul. */
  adjustments?: PlanAdjustments;
  /** Raisons issues des règles de la vague 8 : jamais prises pour un changement sur un plan validé avant elles. */
  newRuleReasons?: string[];
  /** Chronologie porte à porte, quand la personne a vérifié sa sortie. */
  door?: DoorToDoor;
}

/** Choix explicites faits après un imprévu. Rien ici n'est décidé par l'application. */
export interface PlanAdjustments {
  /** Ce qui n'est plus disponible, dit par la personne. */
  issues: ('transport' | 'companion' | 'place')[];
  /** Mode de transport retenu, à la place des préférences du profil. */
  transport?: string;
  unavailableTransport?: string[];
  unavailablePlaces?: string[];
  withoutCompanion?: boolean;
  /** Prendre un autre départ : arriver avant, ou repartir après, cette heure (ISO). */
  arriveBy?: string;
  leaveAfter?: string;
  /** « Vérifier ma sortie » : durées et heures données par la personne, porte à porte. */
  door?: DoorSettings;
  /** Partir plus tôt de chez soi : minutes ajoutées à la marge d'arrivée (planner/edit). */
  earlierMinutes?: number;
  /** Ami·e·s à inviter, dit par la personne. Personne n'est contacté. */
  friends?: number;
}

/** Hypothèses par défaut, toujours présentées comme des estimations. */
export const DEFAULT_TRAVEL_MIN = 45;
export const ARRIVAL_MARGIN_MIN = 30;

export const TRANSPORT_LABEL: Record<string, string> = {
  public_transport: 'transports en commun',
  adapted_transport: 'transport adapté',
  taxi: 'taxi accessible',
  car: 'voiture',
  walking: 'à pied ou en fauteuil',
  driven_by_relative: 'un proche vous conduit',
};
const durationLabel = (m: number) => (m < 60 ? `${m} min` : `${Math.floor(m / 60)} h${m % 60 ? ` ${String(m % 60).padStart(2, '0')}` : ''}`);

type Candidate = { place: Place & { attributes: AccessibilityAttribute[]; reports: { type: ReportType; observedOn: Date; denials: { observedOn: Date }[] }[] }; event: VenueEvent | null };

const OBSTACLE_LABEL: Record<string, string> = {
  ELEVATOR_OUT_OF_ORDER: 'ascenseur en panne',
  SIDEWALK_BLOCKED: 'trottoir encombré',
  WORKS: 'travaux',
  MISSING_RAMP: 'rampe absente',
  STEP_OR_CURB: 'marche ou bordure',
  STOP_INACCESSIBLE: 'arrêt inaccessible',
  OTHER: 'autre',
};
const REPORT_LABEL: Record<ReportType, string> = {
  INACCURATE_INFO: 'information inexacte',
  OBSTACLE: 'obstacle',
  ELEVATOR_OUT_OF_ORDER: 'ascenseur en panne',
  WORKS: 'travaux',
  CLOSED: 'lieu fermé',
  OTHER: 'autre problème',
};
export const reportLabel = (t: ReportType) => REPORT_LABEL[t];
/** Une information inexacte rend le lieu incertain ; le reste peut empêcher d'entrer. */
const BLOCKING_REPORT = new Set<ReportType>(['OBSTACLE', 'ELEVATOR_OUT_OF_ORDER', 'WORKS', 'CLOSED']);

/** Ce qu'il faut réserver ou vérifier, selon le lieu : on ne « réserve pas une table » au cinéma. */
const BOOKING: Partial<Record<string, { title: string; verb: string; object: string; proof: string | null }>> = {
  RESTAURANT: { title: 'Réservation', verb: 'Réserver', object: 'une table', proof: 'Confirmation de réservation' },
  BAR: { title: 'Réservation', verb: 'Réserver', object: 'une table', proof: 'Confirmation de réservation, si le bar en donne une' },
  NIGHTCLUB: { title: 'Entrée', verb: 'Vérifier', object: 'les conditions d’entrée', proof: 'Pièce d’identité, si l’entrée la demande' },
  CINEMA: { title: 'Séance et places PMR', verb: 'Choisir une séance et réserver', object: 'une place', proof: 'Billet de cinéma (papier ou numérique)' },
  MUSEUM: { title: 'Billets et horaires', verb: 'Vérifier les horaires et réserver', object: 'un billet si nécessaire', proof: 'Billet ou réservation, si le lieu en demande' },
  SHOP: { title: 'Horaires du magasin', verb: 'Vérifier', object: 'les horaires d’ouverture', proof: null },
  SPORT: { title: 'Créneau et accès', verb: 'Vérifier', object: 'les horaires et réserver un créneau si nécessaire', proof: 'Confirmation du créneau, s’il en faut un' },
  HOTEL: { title: 'Hébergement', verb: 'Réserver', object: 'une chambre adaptée', proof: 'Confirmation de la chambre, avec les adaptations écrites' },
};
const YES_NO: Record<string, string> = { yes: 'oui', no: 'non', partial: 'partiel' };
const addMin = (d: Date, m: number) => new Date(d.getTime() + m * 60_000);
const LEVEL_LABEL: Record<AccessLevel, string> = {
  verified_accessible: 'Accessibilité vérifiée',
  declared_accessible: 'Accessibilité déclarée (non vérifiée)',
  partial: 'Accessibilité partielle',
  not_accessible: 'Non accessible selon les informations disponibles',
  unknown: 'Accessibilité inconnue',
};

function toOption(c: Candidate, profile: FullProfile, now: Date, answers: Answer[] = []): PlaceOption {
  const reports = c.place.reports.map((r) => r.type);
  const needs = withAnswers(checkNeeds(c.place.attributes, profile.sensitive, now, reports), answers, profile.sensitive);
  return {
    placeId: c.place.id,
    name: c.place.name,
    address: c.place.address,
    city: c.place.city,
    category: c.place.category,
    isDemo: c.place.isDemo,
    accessLevel: accessLevel(c.place.attributes, now, reports),
    needs,
    score: matchScore(c.place.attributes, needs, now, reports),
    compatible: !hasEssentialUnmet(needs),
    event: c.event ? { id: c.event.id, title: c.event.title, startsAt: c.event.startsAt.toISOString(), isDemo: c.event.isDemo } : null,
  };
}

/**
 * Heure limite de retour, rapportée à la soirée de la sortie : « 01:00 » s'entend la nuit suivante,
 * mais « 18:00 » pour une sortie à 19 h est déjà dépassée (jamais reportée au lendemain soir).
 */
export function deadlineFor(returnBy: string, start: Date, tz: string) {
  const evening = localHour(start, tz) < 5 ? addLocalDays(start, -1, tz) : start;
  const t = atLocalTime(evening, returnBy, tz);
  return t <= start && returnBy < '12:00' ? atLocalTime(addLocalDays(evening, 1, tz), returnBy, tz) : t;
}

/** Position habituelle de la personne : son arrêt, sinon le centre des lieux connus de sa ville. */
async function homePosition(profile: FullProfile) {
  const stop = findStop(profile.sensitive.homeStopId)?.stop;
  if (stop) return { lat: stop.lat, lon: stop.lon };
  if (!profile.city) return null;
  const { _avg } = await prisma.place.aggregate({ where: { city: { equals: profile.city, mode: 'insensitive' } }, _avg: { latitude: true, longitude: true } });
  return _avg.latitude == null || _avg.longitude == null ? null : { lat: _avg.latitude, lon: _avg.longitude };
}
/** Au-delà, 45 min forfaitaires seraient fausses : la durée est estimée d'après la distance, et dite comme telle. */
const FAR_KM = 30;
const farMinutes = (km: number) => Math.max(DEFAULT_TRAVEL_MIN, Math.ceil(((km * 1.3) / 70 * 60 + 30) / 15) * 15);

/** Lieux du type demandé dans la ville, ou le seul lieu imposé (`placeId`), quels que soient sa ville et son type. */
async function findCandidates(intent: ParsedIntent, city: string | null, tz: string, placeId?: string): Promise<Candidate[]> {
  if (!intent.categories.length && !placeId) return [];
  // Jusqu'à 6 h le lendemain, calculé sur le calendrier local (robuste aux changements d'heure).
  const dayEnd = atLocalTime(addLocalDays(intent.date, 1, tz), '06:00', tz);
  const places = await prisma.place.findMany({
    where: {
      ...demoFilter(),
      ...(placeId ? { id: placeId } : { category: { in: intent.categories }, ...(city ? { city: { equals: city, mode: 'insensitive' as const } } : {}) }),
    },
    include: {
      attributes: true,
      reports: openReports(),
      venueEvents: { where: { ...(nancyOnly() ? { isDemo: false } : {}), startsAt: { gte: intent.date, lt: dayEnd } }, orderBy: { startsAt: 'asc' } },
    },
    // Toute la ville : une coupe arbitraire écarterait le meilleur lieu (2 093 restaurants à Lyon).
    orderBy: { id: 'asc' },
    take: 5000,
  });
  const out: Candidate[] = [];
  for (const p of places) {
    if (p.venueEvents.length) p.venueEvents.forEach((e) => out.push({ place: p, event: e }));
    else out.push({ place: p, event: null });
  }
  return out;
}

export interface BuildOptions {
  now?: Date;
  forcePlaceId?: string;
  forceEventId?: string | null;
  /** Intention déjà interprétée (recalcul d'un plan existant : la date ne doit pas glisser). */
  intent?: ParsedIntent;
  /** Freedom Night : plan construit pour un événement réel importé. */
  cultureEventId?: string;
  adjustments?: PlanAdjustments;
  /** Plans dont les éléments du planning ne comptent pas comme des conflits : celui-ci, ou celui qu'il remplace. */
  ignorePlanIds?: string[];
  /** Lire seulement le lieu imposé (vérifier un plan existant) : ni comparaison ni alternatives. */
  onlyForced?: boolean;
}

/** Candidat construit à partir d'un événement Freedom Night (lieu UNLIMITED lié, sinon lieu de l'événement sans données d'accessibilité). */
async function cultureCandidate(eventId: string, tz: string, now: Date): Promise<{ candidate: Candidate; intent: ParsedIntent; event: CultureEventRef } | null> {
  const e = await prisma.cultureEvent.findFirst({ where: { id: eventId, ...eventVisibility(now) } });
  if (!e) return null;
  const linked = e.placeId
    ? await prisma.place.findFirst({ where: { id: e.placeId, ...demoFilter() }, include: { attributes: true, reports: openReports() } })
    : null;
  const place =
    linked ??
    ({
      id: `event-venue:${e.id}`,
      name: e.venueName ?? e.title,
      category: 'CONCERT_VENUE',
      description: null,
      address: [e.street, e.postalCode].filter(Boolean).join(' '),
      city: e.city ?? '',
      latitude: e.lat ?? null,
      longitude: e.lon ?? null,
      phone: e.phone,
      website: e.website,
      isDemo: e.isDemo,
      attributes: [],
      reports: [],
    } as unknown as Candidate['place']);
  const lp = localParts(e.startDate, tz);
  const startTime = e.allDay ? '20:00' : `${String(lp.hour).padStart(2, '0')}:${String(lp.minute).padStart(2, '0')}`;
  // Événement sur plusieurs jours déjà commencé : on vise aujourd'hui.
  let day = e.startDate < now ? startOfLocalDay(now, tz) : startOfLocalDay(e.startDate, tz);
  // Heure du jour déjà passée : le lendemain, si l'événement dure encore.
  const tomorrow = atLocalTime(addLocalDays(day, 1, tz), startTime, tz);
  if (atLocalTime(day, startTime, tz) <= now && e.endDate && addLocalDays(startOfLocalDay(e.endDate, tz), 1, tz) > tomorrow) day = startOfLocalDay(tomorrow, tz);
  const intent: ParsedIntent = {
    categories: ['CONCERT_VENUE'],
    activityLabel: e.types[0]?.toLowerCase() ?? 'sortie',
    date: day,
    dateLabel: day.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', timeZone: tz }),
    dateExplicit: true,
    startTime,
    timeExplicit: !e.allDay,
    durationMinutes: 150,
    withOthers: false,
    companionsLabel: null,
    city: e.city,
    keywords: [],
  };
  const start = e.allDay ? atLocalTime(day, startTime, tz) : e.startDate < now ? atLocalTime(day, startTime, tz) : e.startDate;
  const venueEvent = {
    id: e.id,
    placeId: place.id,
    title: e.title,
    startsAt: start,
    endsAt: e.allDay || !e.endDate || e.endDate.getTime() - start.getTime() > 12 * 3600_000 ? null : e.endDate,
    organizerContact: e.phone ?? e.email ?? e.website,
    pmrInfo: e.accessibilityText ?? (e.accessibilityLabels.length ? e.accessibilityLabels.join(', ') : null),
    isDemo: e.isDemo,
    origin: 'IMPORTED',
    officialUrl: e.bookingUrl ?? e.website,
  } as unknown as VenueEvent;
  return {
    candidate: { place, event: venueEvent },
    intent,
    event: {
      id: e.id,
      title: e.title,
      allDay: e.allDay,
      bookingUrl: e.bookingUrl,
      website: e.website,
      phone: e.phone,
      email: e.email,
      accessibilityPublished: !!(e.accessibilityText || e.accessibilityLabels.length),
      linkedPlace: !!linked,
      source: e.source,
      sourceUrl: e.sourceUrl,
    },
  };
}

export interface CultureEventRef {
  id: string;
  title: string;
  allDay: boolean;
  bookingUrl: string | null;
  website: string | null;
  phone: string | null;
  email: string | null;
  accessibilityPublished: boolean;
  linkedPlace: boolean;
  source: string;
  sourceUrl: string | null;
}

/** Profil tel que la solution de repli le modifie, pour ce plan seulement : rien n'est écrit dans le profil. */
function adjusted(profile: FullProfile, adj?: PlanAdjustments): FullProfile {
  if (!adj) return profile;
  return {
    ...profile,
    transportPrefs: adj.transport ? [adj.transport] : profile.transportPrefs,
    sensitive: {
      ...profile.sensitive,
      ...(adj.withoutCompanion ? { needsCompanion: false, accessNeeds: profile.sensitive.accessNeeds.filter((n) => n !== 'companion_allowed') } : {}),
      // null : « pas d'heure limite cette fois », différent de « non précisé ».
      ...(adj.door?.returnBy !== undefined ? { returnBy: adj.door.returnBy } : {}),
      ...(adj.door?.departStopId ? { homeStopId: adj.door.departStopId } : {}),
      ...(adj.door?.prepMinutes != null ? { prepTimeMinutes: adj.door.prepMinutes } : {}),
    },
  };
}

export async function buildPlan(userId: string, text: string, savedProfile: FullProfile, opts: BuildOptions = {}): Promise<PlanContent> {
  const adj = opts.adjustments;
  let profile = adjusted(savedProfile, adj);
  const now = opts.now ?? new Date();
  const cities = await knownCities();
  const tz = profile.timeZone;
  const hhmm = (d: Date) => fmtHm(d, tz);
  const culture = opts.cultureEventId ? await cultureCandidate(opts.cultureEventId, tz, now) : null;
  const intent = culture && !opts.intent ? culture.intent : (opts.intent ?? parseIntent(text, now, cities, tz));
  // Heure limite dite dans la demande : pour cette sortie seulement. Un choix fait dans « Vérifier ma sortie » l'emporte.
  if (intent.returnBy && adj?.door?.returnBy === undefined) profile = { ...profile, sensitive: { ...profile.sensitive, returnBy: intent.returnBy } };
  const city = intent.city ?? profile.city ?? null;
  const disclaimers: string[] = [
    'Les durées de trajet sont des estimations par défaut : aucun calcul d’itinéraire en temps réel n’est connecté.',
    'La disponibilité des billets et des places PMR n’est pas vérifiée en temps réel : aucune billetterie n’est connectée.',
  ];

  // 1. Candidats, classés selon les besoins déclarés ; les événements du jour sont prioritaires pour concerts/festivals.
  // Pas de repli silencieux vers une autre ville : la ville cherchée est toujours celle annoncée.
  const candidates = culture ? [culture.candidate] : opts.cultureEventId || (opts.onlyForced && opts.forcePlaceId) ? [] : await findCandidates(intent, city, tz);
  // Le lieu imposé est lu à part : il ne doit jamais dépendre de la ville, du type ou du nombre de lieux.
  const forced = opts.forcePlaceId && !opts.cultureEventId ? await findCandidates(intent, null, tz, opts.forcePlaceId) : [];
  if (forced.length) candidates.unshift(...forced.filter((f) => !candidates.some((c) => c.place.id === f.place.id)));
  const otherCities =
    !culture && !opts.forcePlaceId && !candidates.length && city && intent.categories.length
      ? [...new Set((await findCandidates(intent, null, tz)).map((c) => c.place.city))].filter((c) => c.toLowerCase() !== city.toLowerCase())
      : [];
  const wantsEvent = intent.categories.some((c) => c === 'CONCERT_VENUE' || c === 'FESTIVAL');
  const gone = new Set(adj?.unavailablePlaces);
  // Réponses obtenues par la personne : elles ne valent que pour elle, ce lieu et ce jour.
  const noted = await loadAnswers(userId);
  const options = candidates
    .filter((c) => !gone.has(c.place.id))
    .map((c) => toOption(c, profile, now, usable(noted, c.place.id, localDateStr(c.event?.startsAt ?? intent.date, tz), tz)))
    .sort((a, b) => Number(!!b.event && wantsEvent) - Number(!!a.event && wantsEvent) || b.score - a.score || a.name.localeCompare(b.name) || a.placeId.localeCompare(b.placeId));

  let chosen = opts.forcePlaceId
    ? (options.find((o) => o.placeId === opts.forcePlaceId && (opts.forceEventId === undefined || (o.event?.id ?? null) === opts.forceEventId)) ??
      options.find((o) => o.placeId === opts.forcePlaceId))
    : undefined;
  // Un lieu choisi qui a disparu n'est jamais remplacé en silence par un autre.
  const forcedGone = !!opts.forcePlaceId && !chosen && !opts.cultureEventId;
  if (!chosen && !forcedGone) chosen = options.find((o) => o.compatible && o.accessLevel !== 'not_accessible') ?? options[0];
  if (culture && chosen && !culture.event.linkedPlace) chosen = { ...chosen, virtualVenue: true };
  const chosenCandidate = chosen ? candidates.find((c) => c.place.id === chosen!.placeId && (c.event?.id ?? null) === (chosen!.event?.id ?? null)) : undefined;
  const alternatives = options
    // Une alternative ne contredit jamais un besoin indispensable.
    .filter((o) => o !== chosen && o.placeId !== chosen?.placeId && o.compatible && o.accessLevel !== 'not_accessible')
    .slice(0, 3);

  // Horaires
  let start: Date;
  let timeSource: string;
  if (chosen?.event && wantsEvent) {
    start = new Date(chosen.event.startsAt);
    timeSource = `Horaire de l'événement « ${chosen.event.title} »`;
  } else {
    start = atLocalTime(intent.date, intent.startTime, tz);
    timeSource = intent.timeExplicit ? 'Horaire indiqué dans votre demande' : `Horaire par défaut pour ${intent.activityLabel}`;
  }
  const stay = intent.nights ?? 0;
  const door = stay ? undefined : adj?.door;
  const end = door?.leaveAt ? afterStart(door.leaveAt, start, tz) : chosenCandidate?.event?.endsAt && wantsEvent
    ? chosenCandidate.event.endsAt
    : stay
      ? atLocalTime(addLocalDays(start, stay, tz), STAY_END, tz)
      : addMin(start, intent.durationMinutes);
  const prep = profile.sensitive.prepTimeMinutes ?? 30;
  // Heure limite de retour (profil) : « 01:00 » s'entend la nuit suivante.
  // Une nuit sur place : l'heure limite du soir ne s'applique pas au retour, un autre jour.
  const returnDeadline = profile.sensitive.returnBy && !stay ? deadlineFor(profile.sensitive.returnBy, start, tz) : null;
  const chosenPlace = chosenCandidate?.place;
  const homePos = chosenPlace && chosenPlace.latitude != null && (profile.sensitive.homeStopId || (profile.city && profile.city.toLowerCase() !== chosenPlace.city.toLowerCase())) ? await homePosition(profile) : null;
  const distanceKm = homePos ? Math.round(haversineKm(homePos.lat, homePos.lon, chosenPlace!.latitude, chosenPlace!.longitude)) : 0;
  const far = distanceKm > FAR_KM;
  const fixedMinutes = door?.tripMinutes ?? (far ? farMinutes(distanceKm) : DEFAULT_TRAVEL_MIN);
  const settle = door?.settleMinutes ?? ARRIVAL_MARGIN_MIN;
  const wanted = addMin(start, -settle);
  const limit = door?.arriveBy ? beforeStart(door.arriveBy, start, tz) : wanted;
  const arriveTarget = addMin(limit < wanted ? limit : wanted, -(adj?.earlierMinutes ?? 0));
  // La marge après la fin (rangement, vestiaire) est déjà dans une heure de sortie donnée par la personne.
  const leaveVenue = door?.leaveAt ? end : addMin(end, 15);
  // Le bus doit arriver assez tôt pour laisser le temps du dernier tronçon.
  const stopDeadline = returnDeadline && door?.stopToHomeMinutes ? addMin(returnDeadline, -door.stopToHomeMinutes) : returnDeadline;
  const travel: TravelEstimate | undefined = chosenPlace
    ? await estimateTravel(
        profile,
        { lat: chosenPlace.latitude ?? null, lon: chosenPlace.longitude ?? null, name: chosenPlace.name },
        adj?.arriveBy ? new Date(Math.min(new Date(adj.arriveBy).getTime(), arriveTarget.getTime())) : arriveTarget,
        adj?.leaveAfter ? new Date(adj.leaveAfter) : leaveVenue,
        stopDeadline,
        fixedMinutes,
        door ? { connectionMinutes: door.connectionMinutes, latestReturn: { from: start, comfortMinutes: door.comfortMinutes ?? 0 }, returnStopId: door.returnStopId, returnByRoad: door.tripBackMinutes !== undefined } : {},
      )
    : undefined;
  if (travel?.method === 'fixed_estimate') {
    if (door && adj?.transport && adj.transport !== 'public_transport') travel.reason = `Trajet : ${TRANSPORT_LABEL[adj.transport] ?? adj.transport}. ${door.tripMinutes != null ? 'Durée que vous avez donnée.' : 'Durée non connue : 45 min sont comptées par défaut.'}`;
    else if (adj?.transport && adj.transport !== 'public_transport') travel.reason = `Transport choisi après un imprévu : ${TRANSPORT_LABEL[adj.transport] ?? adj.transport}. Durée forfaitaire.`;
    // « Choisissez votre arrêt » ne servirait à rien pour une autre ville : les autres raisons restent dites.
    if (far) travel.reason = `Lieu à environ ${distanceKm} km à vol d’oiseau : durée estimée d’après la distance. Ni train, ni car, ni route n’ont été vérifiés.${travel.reason.startsWith('Choisissez') ? '' : ` ${travel.reason}`}`;
  }
  const calc = travel?.method === 'calculated' ? travel : null;
  const stopDeparture = calc?.outbound ? new Date(calc.outbound.departure) : null;
  const departure = stopDeparture ? addMin(stopDeparture, -(door?.homeToStopMinutes ?? 0)) : addMin(arriveTarget, -fixedMinutes);
  const prepStart = addMin(departure, -prep);
  // Un retour trop tardif reste montré quand la personne vérifie sa sortie : elle voit de combien elle dépasse.
  const back = calc?.inbound ?? (door ? calc?.lateInbound : null) ?? null;
  const backMinutes = door?.tripBackMinutes ?? fixedMinutes;
  const returnDeparture = back ? new Date(back.departure) : leaveVenue;
  const stopArrival = back ? new Date(back.arrival) : null;
  const homeArrival = stopArrival ? addMin(stopArrival, door?.stopToHomeMinutes ?? 0) : addMin(returnDeparture, backMinutes);
  const doorPlan = door && travel && chosen ? doorToDoor({ door, travel, start, leaveVenue, deadline: returnDeadline, arriveTarget, settleMinutes: settle, place: chosen.name, activity: intent.activityLabel[0].toUpperCase() + intent.activityLabel.slice(1) }) : undefined;
  if (calc?.outbound) {
    disclaimers[0] = `Trajets calculés sur les horaires théoriques réels du réseau ${calc.source.network} (GTFS) : retards, travaux et pannes ne sont pas pris en compte. L’accessibilité du trajet n’est pas confirmée sauf mention contraire.`;
  }

  const steps: PlanStep[] = [];
  const reasons: string[] = [];
  /** Sous-ensemble de `reasons` : ce qui vient des besoins. */
  const needReasons: string[] = [];
  let blocked = false;
  let needsConfirm = false;
  const confirm = (reason: string) => {
    needsConfirm = true;
    reasons.push(reason);
  };
  const wheelchair = usesWheelchair(profile.mobilityModes) || saysWheelchair(text);
  /** Règle ajoutée en vague 8 : voir newRuleReasons. */
  const newRuleReasons: string[] = [];
  const confirmNew = (reason: string) => {
    newRuleReasons.push(reason);
    confirm(reason);
  };
  const findings: Finding[] = [];
  const find = (state: FindingState, topic: string, text: string, o: { source?: string | null; action?: FindingAction | null; essential?: boolean } = {}) =>
    findings.push({ state, topic, text, source: o.source ?? null, action: o.action ?? null, essential: o.essential ?? false });

  const mine = chosen ? usable(noted, chosen.placeId, localDateStr(start, tz), tz) : [];
  /** Dernière réponse notée sur un sujet ; des réponses opposées ne comptent pas. */
  const answered = (topic: Topic) => {
    const list = mine.filter((a) => a.content.topic === topic && !a.content.access);
    return new Set(list.map((a) => a.content.value)).size === 1 ? list[0] : undefined;
  };

  // ── Étape 1 : accessibilité ────────────────────────────────────────────────
  if (!chosen || !chosenCandidate) {
    blocked = true;
    if (forcedGone) reasons.push('Ce lieu n’est plus disponible dans UNLIMITED : choisissez-en un autre.');
    else if (opts.cultureEventId) reasons.push('Cet événement n’est plus disponible (passé ou retiré de la source).');
    else reasons.push(intent.categories.length ? `Aucun lieu de type « ${intent.activityLabel} » trouvé${city ? ` à ${city}` : ''}.` : 'Type de sortie non reconnu.');
    find('obstacle', 'Lieu', reasons[0], { source: 'Lieux et événements connus d’UNLIMITED', essential: true });
    if (otherCities.length) reasons.push(`Des lieux existent ailleurs (${otherCities.slice(0, 3).join(', ')}) : précisez la ville si vous souhaitez y aller.`);
    steps.push({
      id: 'accessibility',
      title: "Vérification de l'accessibilité",
      status: 'action_required',
      summary: intent.categories.length
        ? `Aucun lieu correspondant n'est référencé pour l'instant${city ? ` à ${city}` : ''}.`
        : "Je n'ai pas identifié le type de sortie. Précisez par exemple : concert, restaurant, bar, cinéma, musée.",
      details: [],
      userActions: ['Reformuler l’envie ou explorer la carte pour choisir un lieu.'],
    });
  } else {
    const p = chosenCandidate.place;
    const unmet = chosen.needs.filter((n) => n.result === 'unmet');
    const essentialUnmet = unmet.filter((n) => n.essential);
    const unknown = chosen.needs.filter((n) => n.result === 'unknown');
    // Tout ce que la personne demande a une réponse, dont au moins une notée par elle : le niveau public n'ajoute plus de doute.
    const settled = chosen.needs.length > 0 && chosen.needs.every((n) => n.result === 'met') && chosen.needs.some((n) => n.note);
    const stale = p.attributes.filter((a) => isStale(a, now));
    const noEntry = chosen.accessLevel === 'not_accessible';
    // En fauteuil sans « Entrée sans marche » au profil : l'application ne vérifie pas l'essentiel, elle doit le dire.
    const needMissing = wheelchair && !profile.sensitive.accessNeeds.includes('step_free_entrance');
    const placeReports = [...new Set(p.reports.map((r) => r.type))].sort();
    const status: StepStatus = unmet.length || noEntry ? 'warning' : unknown.length || chosen.accessLevel === 'unknown' || needMissing || placeReports.length ? 'action_required' : 'ok';
    // Un besoin indispensable incompatible n'est jamais compensé : le plan n'est pas réalisable en l'état.
    if (essentialUnmet.length) {
      blocked = true;
      reasons.push(`Besoin indispensable non satisfait : ${essentialUnmet.map((n) => n.label.toLowerCase()).join(', ')}.`);
    }
    if (unmet.length > essentialUnmet.length) {
      needsConfirm = true;
      const n = unmet.length - essentialUnmet.length;
      reasons.push(`${plural(n, 'besoin secondaire', 'besoins secondaires')} non ${accord(n, 'satisfait')} selon les données du lieu.`);
    }
    if (!settled && (unknown.length || chosen.accessLevel === 'unknown' || chosen.accessLevel === 'partial' || noEntry)) needsConfirm = true;
    if (hasEssentialUnknown(chosen.needs)) reasons.push('Un besoin indispensable n’est pas confirmé : à vérifier avant de partir.');
    if (unknown.length) reasons.push(`${plural(unknown.length, 'information')} d'accessibilité à confirmer.`);
    if (settled) for (const n of new Map(chosen.needs.filter((x) => x.note?.conditions).map((x) => [x.note!.conditions, x])).values()) confirm(`${n.note!.access ?? 'Accès'} : ${n.note!.conditions}`);
    if (noEntry && !settled && !essentialUnmet.length) reasons.push(`${p.name} : non accessible selon les informations disponibles (marche ou entrée non de plain-pied).`);
    if (chosen.accessLevel === 'unknown' && !settled && !unknown.length) reasons.push('Accessibilité inconnue : à confirmer auprès du lieu.');
    if (chosen.accessLevel === 'partial' && !settled && !unknown.length) reasons.push('Accessibilité partielle ou incomplète : à confirmer auprès du lieu.');
    needReasons.push(...reasons);
    if (needMissing) confirm('Vous êtes en fauteuil, mais « Entrée sans marche » n’est pas dans vos besoins : les marches ne sont pas vérifiées pour vous. Complétez Profil › Besoins et routines.');
    if (placeReports.length) confirm(`${accord(placeReports.length, 'Signalement')} en cours sur ce lieu, non ${accord(placeReports.length, 'vérifié')} : ${placeReports.map((r) => REPORT_LABEL[r]).join(', ')}.`);
    if (opts.forceEventId && !culture && chosen.event?.id !== opts.forceEventId) confirm('L’événement choisi n’est plus programmé dans ce lieu.');
    else if (wantsEvent && !culture && !chosen.event) confirmNew('Aucun événement connu dans ce lieu ce jour-là : programme et horaire à vérifier.');
    if (stay) confirmNew(`${plural(stay, 'nuit')} sur place : hébergement adapté à trouver et à réserver vous-même. UNLIMITED ne vérifie aucune disponibilité.`);
    if (profile.sensitive.needsCompanion && /^(no|non)\b/i.test(effectiveOf(p.attributes, 'COMPANION_POLICY', now).value ?? '')) confirm('Accompagnant·e non accepté·e selon les informations du lieu.');
    placeFindings(find, { place: p, needs: chosen.needs, level: chosen.accessLevel, reports: placeReports, contested: contestedTypes(p.reports), needMissing, now });
    if (culture && !culture.event.accessibilityPublished) find('missing', 'Accueil prévu par l’organisateur', 'Rien n’est publié sur l’accessibilité de cet événement.', { source: `Source : ${culture.event.source}` });
    if (chosen.event && wantsEvent) find('uncertain', 'Événement', culture?.event.allDay ? 'Heure de début non publiée : 20:00 est une hypothèse.' : `« ${chosen.event.title} » à ${hhmm(start)}, tel que publié.`, { source: culture ? `Source : ${culture.event.source}, non revérifiée` : 'Programme du lieu, non revérifié' });
    else if (wantsEvent) find('missing', 'Événement', opts.forceEventId ? 'L’événement choisi n’est plus programmé dans ce lieu.' : 'Aucun événement connu dans ce lieu ce jour-là.');
    steps.push({
      id: 'accessibility',
      title: "Vérification de l'accessibilité",
      status,
      summary: `${p.name} — ${LEVEL_LABEL[chosen.accessLevel]}.`,
      details: [
        ...chosen.needs.map((n) => {
          const st = n.status === 'VERIFIED' ? 'vérifié' : n.status === 'DECLARED' ? 'déclaré' : 'inconnu';
          const r = n.result === 'met' ? '✓' : n.result === 'unmet' ? '✗' : '?';
          const why = n.result === 'unknown' && n.reason && n.reason !== 'missing' ? ` — ${reasonLabel(n.reason)}` : '';
          return `${r} ${n.label}${n.essential ? ' [indispensable]' : ''} (${st})${why}`;
        }),
        ...(chosen.needs.length ? [] : ['Aucun besoin d’accessibilité renseigné dans votre profil : seules les informations générales du lieu sont utilisées.']),
        ...stale.map((a) => `Information ancienne ou sans date : ${ACCESS_KEY_LABELS[a.key]}. À revérifier.`),
        ...(p.isDemo ? ['Lieu de démonstration : informations fictives.'] : []),
        ...(chosen.virtualVenue ? ["Lieu de l'événement non référencé dans UNLIMITED : aucune information d'accessibilité vérifiée pour ce lieu."] : []),
        ...(culture?.event.accessibilityPublished ? [`Accessibilité publiée par l'organisateur : ${chosenCandidate.event?.pmrInfo}`] : culture ? ["Accessibilité : non communiquée par la source de l'événement."] : []),
      ],
      userActions: unknown.length
        ? [`Confirmer auprès du lieu${p.phone ? ` (${p.phone})` : ''} : ${unknown.map((u) => u.label.toLowerCase()).join(', ')}.`]
        : [],
    });

    // ── Étape 2 : billets et places PMR ───────────────────────────────────────
    const seat = effectiveOf(p.attributes, 'PMR_SEATING', now);
    const companion = effectiveOf(p.attributes, 'COMPANION_POLICY', now);
    const ev = chosenCandidate.event;
    const ticketDetails: string[] = [];
    if (ev) ticketDetails.push(`Événement : ${ev.title}${ev.isDemo ? ' (démonstration)' : ''}.`);
    ticketDetails.push(
      seat.value
        ? `Places PMR : ${YES_NO[seat.value] ?? seat.value} (${seat.status === 'verified' ? 'vérifié' : 'déclaré'}).`
        : 'Places PMR : information inconnue.',
    );
    if (ev?.pmrInfo) ticketDetails.push(`Infos organisateur : ${ev.pmrInfo}`);
    if (culture) {
      ticketDetails.push(
        culture.event.bookingUrl ? `Lien officiel de réservation (publié par la source) : ${culture.event.bookingUrl}` : 'Aucun lien de réservation publié par la source : contactez l’organisateur.',
        'Disponibilité des billets et des places PMR : non vérifiée (aucune billetterie connectée).',
      );
      if (culture.event.allDay) ticketDetails.push("Heure de début non publiée : 20:00 est une hypothèse à confirmer auprès de l'organisateur.");
      if (culture.event.allDay) needsConfirm = true;
    }
    ticketDetails.push(
      companion.value
        ? `Accompagnement : ${YES_NO[companion.value] ?? companion.value} (${companion.status === 'verified' ? 'vérifié' : 'déclaré'}).`
        : "Conditions d'accompagnement : information inconnue.",
    );
    const contact = ev?.organizerContact ?? p.phone ?? p.website;
    const booking = BOOKING[p.category] ?? { title: 'Réservation', verb: 'Vérifier', object: 'les horaires et réserver si nécessaire', proof: 'Confirmation de réservation, s’il en faut une' };
    const places = profile.sensitive.needsCompanion ? 'votre place PMR et celle de votre accompagnant·e' : null;
    const ticketActions = [
      ev || wantsEvent
        ? `Réserver ${profile.sensitive.needsCompanion ? 'votre place PMR et celle de votre accompagnant·e' : intent.withOthers ? 'les places pour le groupe' : 'votre place'}${contact ? ` (contact : ${contact})` : ''}.`
        : `${booking.verb} ${p.category === 'CINEMA' && places ? places : `${booking.object}${intent.withOthers && p.category !== 'SHOP' ? ' pour le groupe' : ''}${profile.sensitive.needsCompanion && p.category !== 'SHOP' ? ', accompagnant·e compris·e,' : ''}`}${p.category === 'SHOP' ? '' : ' en précisant vos besoins'}${contact ? ` (contact : ${contact})` : ''}.`,
    ];
    const reach: FindingAction = p.phone ? { label: 'Appeler le lieu', phone: p.phone } : chosen.virtualVenue ? { label: 'Voir la fiche de la sortie', route: `/events/${culture!.event.id}` } : { label: 'Voir la fiche du lieu', route: `/places/${p.id}` };
    if (!wantsEvent) find('missing', 'Horaires d’ouverture', p.category === 'CINEMA' ? 'Séance et heure exacte inconnues d’UNLIMITED.' : 'Horaires d’ouverture inconnus d’UNLIMITED.', { action: reach });
    const booked = (['ticket', 'pmr_request', 'pmr_confirmed'] as const).map((t) => [t, answered(t)] as const);
    if (booked.some(([, a]) => a)) {
      // Billet, demande de place PMR et place confirmée : trois choses différentes, jamais déduites l'une de l'autre.
      const LINES = { ticket: ['Billet', 'Billet obtenu.', 'Pas de billet.'], pmr_request: ['Demande de place PMR', 'Demande envoyée. Ce n’est pas une confirmation.', 'Demande non envoyée.'], pmr_confirmed: ['Place PMR', 'Place confirmée par le lieu.', 'Place PMR refusée ou indisponible.'] } as const;
      for (const [t, a] of booked) {
        const [topic, yes, no] = LINES[t];
        const v = a?.content.value;
        find(v === 'yes' ? 'uncertain' : v === 'no' && t !== 'pmr_request' ? 'obstacle' : 'missing', topic, v === 'yes' ? yes : v === 'no' ? no : 'Rien de noté.', { source: a ? describeAnswer(a) : null, action: v === 'yes' ? null : reach });
      }
    } else if (p.category !== 'SHOP') find('missing', stay ? 'Chambre' : wantsEvent || p.category === 'CINEMA' ? 'Billets et places PMR' : 'Place sur place', 'Disponibilité non vérifiée : aucune réservation n’est faite par l’application.', { action: reach });
    steps.push({
      id: 'tickets',
      title: wantsEvent ? 'Billets et places PMR' : booking.title,
      status: 'action_required',
      summary: p.category === 'SHOP' ? 'Rien à réserver. Vérifiez que le magasin est ouvert à l’heure prévue.' : 'La réservation reste entre vos mains : UNLIMITED ne contacte personne sans vous.',
      details: ticketDetails,
      userActions: ticketActions,
    });
  }

  // ── Étape 3 : transport ──────────────────────────────────────────────────────
  const prefs = profile.transportPrefs;
  const describe = (j: NonNullable<NonNullable<typeof calc>['outbound']>) =>
    j.legs
      .map((l) =>
        l.kind === 'ride'
          ? `ligne ${l.line} de ${l.from.name} (${hhmm(new Date(l.departure))}) à ${l.to.name} (${hhmm(new Date(l.arrival))})`
          : l.kind === 'walk'
            ? `${l.minutes} min à pied/fauteuil (estimé)`
            : `correspondance à pied vers ${l.to}`,
      )
      .join(', puis ');
  const transportDetails: string[] = [];
  let transportWarning = false;
  if (calc?.outbound) {
    transportDetails.push(
      `Aller calculé : départ de ${calc.homeStop.name} à ${hhmm(stopDeparture!)}, arrivée ${hhmm(new Date(calc.outbound.arrival))} — ${describe(calc.outbound)}.`,
      calc.inbound
        ? `Retour calculé : départ ${hhmm(returnDeparture)}, arrivée ${hhmm(stopArrival!)} — ${describe(calc.inbound)}.`
        : `Retour : ${calc.returnByRoad ? 'sans transport publié.' : (calc.inboundReason ?? 'non calculé')} Arrivée estimée ${hhmm(homeArrival)} ${calc.returnByRoad && door?.tripBackMinutes != null ? `(durée que vous avez donnée : ${backMinutes} min)` : `(forfait ${backMinutes} min)`}.`,
      ...(door?.homeToStopMinutes == null || door.stopToHomeMinutes == null ? [`Le temps ${door?.homeToStopMinutes == null && door?.stopToHomeMinutes == null ? 'entre chez vous et l’arrêt' : door?.homeToStopMinutes == null ? 'de chez vous à l’arrêt' : 'de l’arrêt à chez vous'} ${calc.homeStop.name} n’est pas compté.`] : [`Avec vos temps jusqu’à l’arrêt : départ de chez vous à ${hhmm(departure)}, retour chez vous à ${hhmm(homeArrival)}.`]),
      ...calc.outbound.accessibilityNotes.slice(0, 3),
    );
  } else {
    transportDetails.push(
      `Départ conseillé vers ${hhmm(departure)} (${door?.tripMinutes != null ? `durée que vous avez donnée : ${fixedMinutes} min` : `durée forfaitaire ${fixedMinutes} min, non calculée`}, + ${settle} min de marge pour l'installation).`,
      `Retour : départ vers ${hhmm(returnDeparture)}, arrivée estimée ${hhmm(homeArrival)}.`,
    );
    if (travel?.method === 'fixed_estimate') transportDetails.push(travel.reason);
  }
  const closed = calc ? [...new Set([...(calc.outbound?.declaredInaccessible ?? []), ...(calc.inbound?.declaredInaccessible ?? [])])] : [];
  // Marches et arrêts non accessibles comptent aussi pour qui a déclaré ces besoins sans fauteuil.
  const stepFree = needsStepFree(profile) || wheelchair;
  if (closed.length && stepFree) {
    transportWarning = true;
    confirm(`Trajet déclaré en partie non accessible par la source (${closed.join(', ')}) : prévoyez un transport adapté ou un taxi accessible.`);
  } else if (stepFree && calc?.outbound && [calc.outbound, calc.inbound].some((j) => j && j.accessibility !== 'confirmed')) {
    if (answered('boarding')?.content.value !== 'yes') confirm('Accessibilité du trajet non confirmée par les données publiées : à vérifier avant de partir.');
  }
  if (far && travel?.method === 'fixed_estimate') confirmNew(`Lieu à environ ${distanceKm} km : ${durationLabel(travel.minutes)} de trajet estimées d’après la distance. Train, car ou route à organiser et à vérifier vous-même.`);
  else if (stepFree && travel?.method === 'fixed_estimate') {
    const booked = prefs.includes('adapted_transport') || prefs.includes('taxi');
    confirm(`${door?.tripMinutes != null ? `Durée de trajet que vous avez donnée (${travel.minutes} min)` : `Durée de trajet forfaitaire (${travel.minutes} min), non calculée`} : ${booked ? 'transport adapté ou taxi accessible à réserver, disponibilité non vérifiée' : 'trajet et accessibilité à vérifier'}.`);
  }
  if (travel?.obstacles.length) {
    transportWarning = true;
    confirm(`${plural(travel.obstacles.length, 'obstacle signalé', 'obstacles signalés')} près du trajet : ${[...new Set(travel.obstacles.map((o) => OBSTACLE_LABEL[o.kind] ?? o.kind))].join(', ')}.`);
    transportDetails.push(...travel.obstacles.map((o) => `Obstacle signalé : ${OBSTACLE_LABEL[o.kind] ?? o.kind}${o.description ? ` — ${o.description}` : ''}.`));
  }
  if (returnDeadline && homeArrival.getTime() > returnDeadline.getTime()) {
    transportWarning = true;
    confirm(doorPlan?.state === 'late' ? returnSentence(doorPlan, tz)! : `Retour estimé à ${hhmm(homeArrival)}, après votre heure limite (${hhmm(returnDeadline)}).`);
    transportDetails.push(`Heure limite de retour (${hhmm(returnDeadline)}) dépassée : partez plus tôt ou prévoyez un transport adapté / taxi.`);
  } else if (returnDeadline && (!calc || calc.inbound)) {
    transportDetails.push(`Retour avant votre heure limite (${hhmm(returnDeadline)})${calc ? '' : ', selon la durée forfaitaire'}.`);
  }
  if (doorPlan && (doorPlan.state === 'short' || doorPlan.state === 'unknown')) {
    transportWarning = true;
    confirm(returnSentence(doorPlan, tz)!);
  }
  if (calc && !back && !calc.returnByRoad) {
    transportWarning = true;
    confirm('Pas de retour en transports en commun trouvé : prévoyez une autre solution.');
  } else if (calc?.lastReturn) {
    transportWarning = true;
    confirm(`Dernier retour utilisable : départ à ${hhmm(returnDeparture)}. S’il est manqué, prévoyez un taxi accessible.`);
  }
  if (chosen && prepStart < now) {
    confirm(start <= now ? 'L’horaire de cette sortie est déjà passé.' : `L’heure conseillée pour se préparer (${hhmm(prepStart)}) est déjà passée.`);
  }
  const transportActions: string[] = [];
  if (prefs.includes('adapted_transport')) {
    transportActions.push('Réserver le transport adapté aller et retour, en respectant le délai de réservation de votre service local.');
  }
  if (prefs.includes('public_transport')) {
    transportDetails.push("Transports en commun : vérifiez l'état des ascenseurs des stations sur l'application de votre réseau le jour même.");
    if (!calc?.inbound && (localHour(returnDeparture, tz) >= 23 || localHour(returnDeparture, tz) < 5)) {
      transportDetails.push('Retour tardif : les transports en commun peuvent ne plus circuler. Prévoyez un taxi accessible.');
    }
  }
  if (prefs.includes('car')) {
    const parking = effectiveOf(chosenCandidate?.place.attributes ?? [], 'PMR_PARKING', now);
    transportDetails.push(
      parking.value ? `Stationnement PMR : ${YES_NO[parking.value] ?? parking.value} (${parking.status === 'verified' ? 'vérifié' : 'déclaré'}).` : 'Stationnement PMR à proximité : information inconnue.',
    );
  }
  if (prefs.includes('taxi')) transportActions.push('Réserver un taxi accessible (véhicule adapté si nécessaire) pour l’aller et le retour.');
  if (!prefs.length) transportDetails.push('Aucune préférence de transport renseignée : ajoutez-les dans votre profil pour un plan plus précis.');
  transportActions.push('Garder un numéro de taxi accessible en solution de secours.');
  steps.push({
    id: 'transport',
    title: 'Organisation du transport',
    status: transportWarning ? 'warning' : prefs.includes('adapted_transport') || prefs.includes('taxi') ? 'action_required' : 'info',
    summary: calc?.outbound
      ? `Trajet calculé : départ ${hhmm(stopDeparture!)} de ${calc.homeStop.name}, retour ${back ? `à ${hhmm(homeArrival)}` : 'à organiser'}. Accessibilité du trajet non confirmée.`
      : `Départ vers ${hhmm(departure)}, retour estimé à ${hhmm(homeArrival)} (durées forfaitaires).`,
    details: transportDetails,
    userActions: transportActions,
  });

  if (adj?.withoutCompanion) confirm('Version sans votre accompagnant·e : à valider seulement si vous pouvez faire cette sortie sans cette aide.');
  if (travel) travelFindings(find, { travel, stepFree, prefs, hhmm, departure, homeArrival, returnDeadline, far, distanceKm, start });
  // Embarquement et transport réservé : une note répond au point, sans jamais le dire « vérifié ».
  for (const [topic, about, yes, no] of [['boarding', 'Accessibilité du trajet', 'Montée et descente possibles, selon votre note.', 'Montée ou descente impossible, selon votre note.'], ['transport_booked', 'Transport à réserver', 'Aller et retour réservés, selon votre note.', 'Transport non réservé.']] as const) {
    const a = answered(topic);
    const f = a && findings.find((x) => x.topic === about && x.state !== 'obstacle');
    if (!a || !f || a.content.value === 'partial') continue;
    const ok = a.content.value === 'yes';
    Object.assign(f, { state: ok ? 'uncertain' : topic === 'boarding' ? 'obstacle' : 'missing', text: ok ? yes : no, source: describeAnswer(a), essential: ok ? false : f.essential, action: ok ? null : f.action });
  }
  if (chosen && start <= now) find('obstacle', 'Horaire', 'L’heure de cette sortie est déjà passée.', { essential: true });
  else if (chosen && prepStart < now) find('obstacle', 'Horaire', `L’heure conseillée pour se préparer (${hhmm(prepStart)}) est déjà passée.`);
  if (chosen && profile.sensitive.needsCompanion) find('missing', 'Votre accompagnant·e', 'Présence à confirmer avec la personne : l’application ne la contacte pas.', { source: 'Vous avez indiqué sortir accompagné·e' });

  // ── Étapes 4 et 5 : contraintes horaires et routines ─────────────────────────
  const windowSlot = { startAt: prepStart, endAt: homeArrival };
  const slotsTo = new Date(Math.max(addMin(intent.date, 36 * 60).getTime(), homeArrival.getTime()));
  const agenda = await loadSlots(userId, addMin(intent.date, -6 * 60), slotsTo);
  const own = new Set(agenda.events.filter((e) => e.planId && opts.ignorePlanIds?.includes(e.planId)).map((e) => e.id));
  const slots = agenda.slots.filter((s) => !own.has(s.id));
  const outing: Slot = { id: 'planned-outing', title: `Sortie : ${intent.activityLabel}`, category: 'OUTING', startAt: prepStart, endAt: homeArrival, isFixed: false };
  const clashing = slots.filter((s) => overlaps(s, windowSlot));
  const clashEvents = clashing.filter((s) => !s.virtual);
  const clashRoutines = clashing.filter((s) => s.virtual);
  const conflicts = detectConflicts([...clashEvents, outing], tz).filter((c) => c.a.id === 'planned-outing' || c.b.id === 'planned-outing');

  const timingDetails = clashEvents.map((s) => `${hhmm(s.startAt)}–${hhmm(s.endAt)} « ${s.title} »${isImmovable(s) ? ' — non déplaçable' : ''}`);
  const immovableClash = clashEvents.filter(isImmovable);
  if (immovableClash.length) {
    needsConfirm = true;
    reasons.push('Un engagement non déplaçable chevauche la sortie.');
  }
  steps.push({
    id: 'timing',
    title: 'Contraintes horaires',
    status: immovableClash.length ? 'warning' : clashEvents.length ? 'action_required' : 'ok',
    summary: clashEvents.length ? `${plural(clashEvents.length, 'engagement')} de votre planning ${accord(clashEvents.length, 'chevauche', 'chevauchent')} la sortie.` : 'Aucun conflit avec votre planning.',
    details: [`${timeSource} : ${hhmm(start)}–${hhmm(end)}.`, ...timingDetails],
    userActions: [
      ...conflicts
        .filter((c) => c.proposedSlot && c.proposedSlot.eventId !== 'planned-outing')
        .map((c) => c.suggestion),
      ...immovableClash.map((s) => `« ${s.title} » ne sera pas déplacé par l'application. Si besoin, convenez d'un autre horaire avec les personnes concernées.`),
    ],
  });

  const fixedRoutines = clashRoutines.filter(isImmovable);
  if (fixedRoutines.length) {
    needsConfirm = true;
    reasons.push('Une routine fixe tombe pendant la sortie.');
  }
  steps.push({
    id: 'routines',
    title: 'Coordination avec vos routines',
    status: fixedRoutines.length ? 'warning' : clashRoutines.length ? 'info' : 'ok',
    summary: clashRoutines.length
      ? `${plural(clashRoutines.length, 'routine')} pendant la sortie.`
      : profile.sensitive.routines.length
        ? 'Vos routines sont compatibles avec cette sortie.'
        : 'Aucune routine renseignée dans votre profil.',
    details: [
      `Début de préparation conseillé : ${hhmm(prepStart)} (${prep} min${profile.sensitive.prepTimeMinutes == null ? ', valeur par défaut' : ''}).`,
      ...clashRoutines.map((r) => `${hhmm(r.startAt)}–${hhmm(r.endAt)} « ${r.title} »${r.isFixed ? ' (fixe)' : ''}`),
    ],
    userActions: fixedRoutines.map(
      (r) =>
        `« ${r.title} » est une routine fixe : l'application ne la modifie pas. Choisissez un horaire compatible ou voyez avec la personne ou le service concerné.`,
    ),
  });

  if (chosen) {
    const fixed = immovableClash.length + fixedRoutines.length;
    if (fixed) find('obstacle', 'Votre planning', `${plural(fixed, 'élément non déplaçable', 'éléments non déplaçables')} pendant la sortie. L’application n’y touche pas.`, { source: 'Votre planning et vos routines', action: { label: 'Voir mon planning', route: '/calendar' }, essential: true });
    else if (clashing.length) find('uncertain', 'Votre planning', `${plural(clashing.length, 'élément')} de votre planning ${accord(clashing.length, 'tombe', 'tombent')} pendant la sortie.`, { source: 'Votre planning et vos routines', action: { label: 'Voir mon planning', route: '/calendar' } });
    else find('verified', 'Votre planning', 'Rien d’enregistré ne chevauche cette sortie, trajets et préparation compris.', { source: 'Votre planning dans UNLIMITED' });
  }

  // ── Étape 6 : préparation ──────────────────────────────────────────────────
  const checklist: string[] = [
    ...(wantsEvent ? ['Billets ou confirmation de réservation (format papier ou numérique)'] : chosen ? [BOOKING[chosen.category]?.proof ?? null].filter((x): x is string => !!x) : ['Confirmation de réservation']),
    ...(stay ? ['Affaires pour la nuit, et chargeur de votre matériel si vous en utilisez un'] : []),
    "Carte mobilité inclusion (CMI) ou justificatif, si vous en avez un et si le lieu le demande pour l'accès PMR",
    'Contacts utiles : lieu, transport, personne à prévenir',
    'Téléphone chargé et batterie externe',
  ];
  if (profile.mobilityModes.includes('electric_wheelchair') || profile.mobilityModes.includes('scooter')) checklist.push('Fauteuil ou scooter électrique chargé la veille');
  if (profile.sensitive.needsCompanion) checklist.push("Confirmer la présence de votre accompagnant·e et l'heure de rendez-vous");
  if (intent.withOthers) checklist.push('Partager le plan et le point de rendez-vous avec le groupe');
  checklist.push('Vos affaires habituelles, y compris ce dont vous avez besoin au quotidien, selon vos habitudes');
  steps.push({
    id: 'preparation',
    title: 'À préparer',
    status: 'info',
    summary: `${checklist.length} éléments à prévoir.`,
    details: checklist,
    userActions: [],
  });

  // ── Étape 7 : alternatives ──────────────────────────────────────────────────
  steps.push({
    id: 'alternatives',
    title: 'Plan B en cas d’imprévu',
    status: alternatives.length ? 'ok' : 'info',
    summary: alternatives.length ? `${plural(alternatives.length, 'alternative')} ${accord(alternatives.length, 'compatible')} avec vos besoins connus.` : 'Pas d’alternative référencée pour l’instant.',
    details: [
      ...alternatives.map((a) => `${a.name} — ${LEVEL_LABEL[a.accessLevel]}${a.event ? ` — ${a.event.title}` : ''}${a.isDemo ? ' (démo)' : ''}`),
      'Si l’accès est impossible sur place : demandez l’entrée alternative au personnel, ou basculez sur une alternative ci-dessus.',
      'Si le transport fait défaut : taxi accessible de secours.',
      ...(calc?.outbound ? [`Bus ou tram manqué : relancez le calcul depuis « Freedom Move » pour le départ suivant.`] : []),
      ...(travel ? travel.alternatives.map((a) => `${a.name} : ${a.phone} (source : ${a.source}).`) : []),
    ],
    userActions: [],
  });

  // ── Étape 8 : planning complet ──────────────────────────────────────────────
  const timeline: TimelineItem[] = [
    { time: hhmm(prepStart), iso: prepStart.toISOString(), label: 'Début de la préparation', kind: 'prep' },
    { time: hhmm(departure), iso: departure.toISOString(), label: calc?.outbound ? (door?.homeToStopMinutes != null ? (door.departLabel ? `Départ — ${door.departLabel}` : 'Départ de chez vous') : `Départ — ${calc.homeStop.name}`) : 'Départ (estimation)', kind: 'transport' },
    { time: hhmm(start), iso: start.toISOString(), label: chosen?.event && wantsEvent ? chosen.event.title : `${intent.activityLabel[0].toUpperCase()}${intent.activityLabel.slice(1)}${chosen ? ` — ${chosen.name}` : ''}`, kind: 'activity' },
    { time: hhmm(end), iso: end.toISOString(), label: stay ? `Fin du séjour, ${end.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', timeZone: tz })}` : 'Fin prévue', kind: 'activity' },
    { time: hhmm(returnDeparture), iso: returnDeparture.toISOString(), label: back ? 'Départ retour (horaire calculé)' : 'Départ retour', kind: 'return' },
    { time: hhmm(homeArrival), iso: homeArrival.toISOString(), label: back ? (door?.stopToHomeMinutes != null ? (door.returnLabel ? `Arrivée — ${door.returnLabel}` : 'Arrivée chez vous') : door ? `Arrivée — ${(calc!.returnStop ?? calc!.homeStop).name}` : 'Arrivée calculée') : 'Arrivée estimée', kind: 'return' },
  ];
  steps.push({
    id: 'schedule',
    title: 'Planning complet',
    status: blocked ? 'info' : 'ok',
    summary: blocked ? 'Planning indicatif : choisissez un lieu pour le finaliser.' : 'Validez le plan pour l’ajouter à votre planning.',
    details: timeline.map((t) => `${t.time} · ${t.label}`),
    userActions: [],
  });

  if (chosen?.isDemo) disclaimers.unshift('Ce plan utilise des données de démonstration (lieux et événements fictifs).');

  return {
    version: 1,
    intent: { ...intent, date: intent.date.toISOString() },
    feasibility: blocked ? 'blocked' : needsConfirm ? 'needs_confirmation' : 'ready',
    feasibilityReasons: reasons,
    needReasons,
    newRuleReasons,
    findings,
    headline: trustHeadline(findings),
    ...(adj ? { adjustments: adj } : {}),
    ...(doorPlan ? { door: doorPlan } : {}),
    place: chosen ?? null,
    alternatives,
    steps,
    timeline,
    window: blocked
      ? null
      : { prepStart: prepStart.toISOString(), departure: departure.toISOString(), start: start.toISOString(), end: end.toISOString(), homeArrival: homeArrival.toISOString() },
    disclaimers,
    generatedAt: now.toISOString(),
    timeZone: tz,
    travel,
    cultureEvent: culture?.event ?? null,
    returnDeadline: returnDeadline?.toISOString() ?? null,
    conflictKeys: clashing.map((s) => `${s.virtual ? 'routine' : 'event'}:${s.id}:${s.startAt.toISOString()}:${s.endAt.toISOString()}`).sort(),
  };
}

export const dayLabel = (d: Date, tz?: string) => d.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', timeZone: tz ?? 'Europe/Paris' });

export function planTitle(c: PlanContent) {
  const what = c.place?.event?.title ?? (c.place ? `${c.intent.activityLabel} — ${c.place.name}` : c.intent.activityLabel);
  // « demain » serait faux dès le lendemain : un titre enregistré porte une vraie date.
  const when = /^(aujourd'hui|demain)$/.test(c.intent.dateLabel) ? dayLabel(new Date(c.window?.start ?? c.intent.date), c.timeZone) : c.intent.dateLabel;
  return `${what[0].toUpperCase()}${what.slice(1)} · ${when}`;
}

type Find = (state: FindingState, topic: string, text: string, o?: { source?: string | null; action?: FindingAction | null; essential?: boolean }) => void;
const frDay = (d: Date) => d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit', year: 'numeric', timeZone: 'Europe/Paris' });

/** Ce que l'on sait du lieu, besoin par besoin. « Déclaré » n'est jamais rangé avec « vérifié ». */
function placeFindings(find: Find, o: { place: Candidate['place']; needs: NeedCheck[]; level: AccessLevel; reports: ReportType[]; contested: Set<ReportType>; needMissing: boolean; now: Date }) {
  const { place, needs, level, reports, now } = o;
  const virtual = place.id.startsWith('event-venue:');
  const action: FindingAction | null = place.phone ? { label: 'Appeler le lieu', phone: place.phone } : virtual ? null : { label: 'Voir la fiche du lieu', route: `/places/${place.id}` };
  const origin = (n: { need: string }) => {
    const a = place.attributes.find((x) => x.key === (n.need === 'wide_door' ? 'DOOR_WIDTH_CM' : NEED_KEY[n.need]));
    if (!a) return null;
    const when = a.verifiedAt ? `vérifié le ${frDay(a.verifiedAt)}` : a.collectedAt ? `relevé le ${frDay(a.collectedAt)}` : null;
    return [place.isDemo ? 'Donnée fictive de démonstration' : a.source, when].filter(Boolean).join(', ') || null;
  };
  for (const n of needs) {
    const e = { essential: n.essential, source: n.note ? [n.note.text, n.reason === 'opposed' ? origin(n) : null].filter(Boolean).join('. Autre source : ') : origin(n) };
    if (n.note && n.result === 'met') {
      find('uncertain', n.label, `Oui, selon la réponse que vous avez notée${n.note.access ? ` pour « ${n.note.access} »` : ''}.${n.note.conditions ? ` Conditions : ${n.note.conditions}` : ''}`, { ...e, essential: false });
      continue;
    }
    if (n.note && n.reason === 'partial') {
      find('uncertain', n.label, `En partie seulement, selon la réponse que vous avez notée.${n.note.conditions ? ` Conditions : ${n.note.conditions}` : ''}`, { ...e, action });
      continue;
    }
    if (n.result === 'unmet') find('obstacle', n.label, 'Non, selon les informations du lieu.', { ...e, action });
    else if (n.result === 'met' && n.status === 'VERIFIED') find('verified', n.label, 'Oui, vérifié sur place.', e);
    // Déclaré : utilisable, mais jamais présenté comme sûr.
    else if (n.result === 'met') find('uncertain', n.label, 'Oui selon la source, pas vérifié sur place.', { ...e, essential: false, action });
    else if (n.reason && n.reason !== 'missing') find('uncertain', n.label, `${reasonLabel(n.reason)![0].toUpperCase()}${reasonLabel(n.reason)!.slice(1)}.`, { ...e, action });
    else if (n.status) find('uncertain', n.label, 'Seulement en partie, selon la source.', { ...e, action });
    else find('missing', n.label, 'Aucune information.', { ...e, source: null, action });
  }
  if (!needs.some((n) => n.need === 'step_free_entrance' || (n.need === 'max_step' && n.result === 'met'))) {
    const step = effectiveOf(place.attributes, 'ENTRANCE_STEP_FREE', now, reports);
    if (level === 'not_accessible') find('obstacle', 'Entrée du lieu', 'Marche ou entrée non de plain-pied, selon les informations du lieu.', { action, essential: o.needMissing });
    else if (step.status === 'unknown') find(step.reason === 'missing' ? 'missing' : 'uncertain', 'Entrée du lieu', step.reason === 'missing' ? 'On ne sait pas s’il y a des marches.' : `${reasonLabel(step.reason)![0].toUpperCase()}${reasonLabel(step.reason)!.slice(1)}.`, { action, essential: o.needMissing });
    else find(step.status === 'verified' ? 'verified' : 'uncertain', 'Entrée du lieu', step.value === 'yes' ? (step.status === 'verified' ? 'De plain-pied, vérifié sur place.' : 'De plain-pied selon la source, pas vérifié sur place.') : 'Seulement en partie accessible, selon la source.', { action });
  }
  if (o.needMissing) find('missing', 'Vos besoins', '« Entrée sans marche » n’est pas dans votre profil : les marches ne sont pas vérifiées pour vous.', { action: { label: 'Compléter mes besoins', route: '/profile/needs' }, essential: true });
  for (const r of reports) {
    if (o.contested.has(r)) {
      find('uncertain', 'Signalement', `${REPORT_LABEL[r][0].toUpperCase()}${REPORT_LABEL[r].slice(1)}, signalé puis contredit par une autre personne : à vérifier.`, { source: 'Deux témoignages contraires, non vérifiés', action });
      continue;
    }
    find(BLOCKING_REPORT.has(r) ? 'obstacle' : 'uncertain', 'Signalement', `${REPORT_LABEL[r][0].toUpperCase()}${REPORT_LABEL[r].slice(1)}, signalé récemment.`, { source: 'Signalé par une personne, non vérifié', action });
  }
}

function travelFindings(
  find: Find,
  o: { travel: TravelEstimate; stepFree: boolean; prefs: string[]; hhmm: (d: Date) => string; departure: Date; homeArrival: Date; returnDeadline: Date | null; far: boolean; distanceKm: number; start: Date },
) {
  const { travel: t, hhmm } = o;
  if (t.method === 'calculated') {
    const src = `Horaires ${t.source.network}, valables du ${ymdFr(t.source.validFrom)} au ${ymdFr(t.source.validTo)}`;
    find('uncertain', 'Horaires du trajet', `Aller à ${hhmm(o.departure)}${t.inbound ? `, retour à ${hhmm(new Date(t.inbound.departure))}` : ''}, selon les horaires théoriques : retards et travaux ne sont pas connus.`, { source: src });
    const margin = Math.floor((Date.UTC(+t.source.validTo.slice(0, 4), +t.source.validTo.slice(4, 6) - 1, +t.source.validTo.slice(6, 8)) - o.start.getTime()) / 86400_000);
    if (margin <= EXPIRING_DAYS) find('uncertain', 'Fraîcheur des horaires', `Les horaires connus s’arrêtent le ${ymdFr(t.source.validTo)}, peu après cette sortie : revérifiez-les quelques jours avant.`, { source: src });
    const legs = [t.outbound, t.inbound].filter((j): j is NonNullable<typeof j> => !!j);
    const closed = [...new Set(legs.flatMap((j) => j.declaredInaccessible))];
    if (closed.length && o.stepFree) find('obstacle', 'Accessibilité du trajet', `Déclaré non accessible : ${closed.join(', ')}.`, { source: `Données du réseau ${t.source.network}`, essential: true });
    else if (legs.length && legs.every((j) => j.accessibility === 'confirmed')) find('uncertain', 'Accessibilité du trajet', 'Arrêts et véhicules déclarés accessibles, pas vérifiés sur place.', { source: `Données du réseau ${t.source.network}` });
    else find('missing', 'Accessibilité du trajet', 'Les données publiées ne disent pas si tous les arrêts et véhicules sont accessibles.', { source: `Données du réseau ${t.source.network}`, essential: o.stepFree, action: infoLine(t) });
    if (!t.inbound && !t.lateInbound) find('obstacle', 'Retour', t.inboundReason ?? 'Aucun retour trouvé dans les horaires publiés.', { source: src, essential: true });
    else if (t.inbound && t.lastReturn) find('uncertain', 'Retour', `Départ de ${hhmm(new Date(t.inbound.departure))} : c’est le dernier retour utilisable.`, { source: src });
  } else {
    find('uncertain', 'Durée du trajet', o.far ? `${durationLabel(t.minutes)}, estimées d’après la distance (environ ${o.distanceKm} km).` : `${t.minutes} min forfaitaires, non calculées.`, { source: t.reason, action: t.reason.includes('Déplacements') ? { label: 'Choisir mon arrêt de départ', route: '/profile/mobility' } : null });
    const booked = o.prefs.filter((p) => p === 'adapted_transport' || p === 'taxi');
    if (booked.length) find('missing', 'Transport à réserver', `${booked.map((b) => TRANSPORT_LABEL[b]).join(' ou ').replace(/^./, (c) => c.toUpperCase())} : disponibilité non vérifiée.`, { essential: o.stepFree, action: infoLine(t) });
    else if (o.stepFree) find('missing', 'Accessibilité du trajet', 'Aucun trajet n’a pu être vérifié.', { essential: true, action: infoLine(t) });
    if (hhmm(o.homeArrival) < '05:00' || hhmm(o.homeArrival) >= '23:30') find('uncertain', 'Retour de nuit', `Arrivée estimée à ${hhmm(o.homeArrival)} : les transports peuvent ne plus circuler.`);
  }
  for (const k of new Set(t.obstacles.map((x) => x.kind))) {
    const label = (OBSTACLE_LABEL[k] ?? k).replace(/^./, (c) => c.toUpperCase());
    if (t.obstacles.filter((x) => x.kind === k).every((x) => x.contested)) find('uncertain', 'Près du trajet', `${label}, signalé puis contredit par une autre personne : à vérifier.`, { source: 'Deux témoignages contraires' });
    else find('obstacle', 'Près du trajet', `${label}.`, { source: 'Signalement relu par la modération' });
  }
  if (o.returnDeadline && o.homeArrival > o.returnDeadline) find('obstacle', 'Heure limite de retour', `Retour estimé à ${hhmm(o.homeArrival)}, après ${hhmm(o.returnDeadline)}.`, { source: 'Votre profil', essential: true });
}
const ymdFr = (x: string) => `${x.slice(6, 8)}/${x.slice(4, 6)}/${x.slice(0, 4)}`;
const infoLine = (t: TravelEstimate): FindingAction | null => (t.alternatives[0] ? { label: `Appeler ${t.alternatives[0].name.split(' — ')[0]}`, phone: t.alternatives[0].phone } : null);
