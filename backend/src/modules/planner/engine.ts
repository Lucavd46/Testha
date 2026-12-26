import type { AccessibilityAttribute, Place, VenueEvent } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import type { ReportType } from '@prisma/client';
import { ACCESS_KEY_LABELS, accessLevel, checkNeeds, effectiveOf, hasEssentialUnknown, hasEssentialUnmet, isStale, matchScore, reasonLabel, needsStepFree, saysWheelchair, usesWheelchair, type AccessLevel, type NeedCheck } from '../places/accessibility';
import { demoFilter, knownCities, OPEN_REPORTS_INCLUDE } from '../places/service';
import type { FullProfile } from '../profile/service';
import { detectConflicts, isImmovable, overlaps, type Slot } from '../calendar/conflicts';
import { loadSlots } from '../calendar/routes';
import { parseIntent, type ParsedIntent } from './intent';
import { addLocalDays, atLocalTime, fmtHm, localHour, localParts, startOfLocalDay } from '../../lib/tz';
import { eventVisibility } from '../events/routes';
import { estimateTravel, type TravelEstimate } from '../move/service';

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
}

/** Hypothèses par défaut, toujours présentées comme des estimations. */
export const DEFAULT_TRAVEL_MIN = 45;
export const ARRIVAL_MARGIN_MIN = 30;

type Candidate = { place: Place & { attributes: AccessibilityAttribute[]; reports: { type: ReportType }[] }; event: VenueEvent | null };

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
const YES_NO: Record<string, string> = { yes: 'oui', no: 'non', partial: 'partiel' };
const addMin = (d: Date, m: number) => new Date(d.getTime() + m * 60_000);
const LEVEL_LABEL: Record<AccessLevel, string> = {
  verified_accessible: 'Accessibilité vérifiée',
  declared_accessible: 'Accessibilité déclarée (non vérifiée)',
  partial: 'Accessibilité partielle',
  not_accessible: 'Non accessible selon les informations disponibles',
  unknown: 'Accessibilité inconnue',
};

function toOption(c: Candidate, profile: FullProfile, now: Date): PlaceOption {
  const reports = c.place.reports.map((r) => r.type);
  const needs = checkNeeds(c.place.attributes, profile.sensitive, now, reports);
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
function deadlineFor(returnBy: string, start: Date, tz: string) {
  const evening = localHour(start, tz) < 5 ? addLocalDays(start, -1, tz) : start;
  const t = atLocalTime(evening, returnBy, tz);
  return t <= start && returnBy < '12:00' ? atLocalTime(addLocalDays(evening, 1, tz), returnBy, tz) : t;
}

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
      reports: OPEN_REPORTS_INCLUDE,
      venueEvents: { where: { startsAt: { gte: intent.date, lt: dayEnd } }, orderBy: { startsAt: 'asc' } },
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
}

/** Candidat construit à partir d'un événement Freedom Night (lieu UNLIMITED lié, sinon lieu de l'événement sans données d'accessibilité). */
async function cultureCandidate(eventId: string, tz: string, now: Date): Promise<{ candidate: Candidate; intent: ParsedIntent; event: CultureEventRef } | null> {
  const e = await prisma.cultureEvent.findFirst({ where: { id: eventId, ...eventVisibility(now) } });
  if (!e) return null;
  const linked = e.placeId
    ? await prisma.place.findFirst({ where: { id: e.placeId, ...demoFilter() }, include: { attributes: true, reports: OPEN_REPORTS_INCLUDE } })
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

export async function buildPlan(userId: string, text: string, profile: FullProfile, opts: BuildOptions = {}): Promise<PlanContent> {
  const now = opts.now ?? new Date();
  const cities = await knownCities();
  const tz = profile.timeZone;
  const hhmm = (d: Date) => fmtHm(d, tz);
  const culture = opts.cultureEventId ? await cultureCandidate(opts.cultureEventId, tz, now) : null;
  const intent = culture && !opts.intent ? culture.intent : (opts.intent ?? parseIntent(text, now, cities, tz));
  const city = intent.city ?? profile.city ?? null;
  const disclaimers: string[] = [
    'Les durées de trajet sont des estimations par défaut : aucun calcul d’itinéraire en temps réel n’est connecté.',
    'La disponibilité des billets et des places PMR n’est pas vérifiée en temps réel : aucune billetterie n’est connectée.',
  ];

  // 1. Candidats, classés selon les besoins déclarés ; les événements du jour sont prioritaires pour concerts/festivals.
  // Pas de repli silencieux vers une autre ville : la ville cherchée est toujours celle annoncée.
  const candidates = culture ? [culture.candidate] : opts.cultureEventId ? [] : await findCandidates(intent, city, tz);
  // Le lieu imposé est lu à part : il ne doit jamais dépendre de la ville, du type ou du nombre de lieux.
  const forced = opts.forcePlaceId && !opts.cultureEventId ? await findCandidates(intent, null, tz, opts.forcePlaceId) : [];
  if (forced.length) candidates.unshift(...forced.filter((f) => !candidates.some((c) => c.place.id === f.place.id)));
  const otherCities =
    !culture && !opts.forcePlaceId && !candidates.length && city && intent.categories.length
      ? [...new Set((await findCandidates(intent, null, tz)).map((c) => c.place.city))].filter((c) => c.toLowerCase() !== city.toLowerCase())
      : [];
  const wantsEvent = intent.categories.some((c) => c === 'CONCERT_VENUE' || c === 'FESTIVAL');
  const options = candidates
    .map((c) => toOption(c, profile, now))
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
  const end = chosenCandidate?.event?.endsAt && wantsEvent ? chosenCandidate.event.endsAt : addMin(start, intent.durationMinutes);
  const prep = profile.sensitive.prepTimeMinutes ?? 30;
  // Heure limite de retour (profil) : « 01:00 » s'entend la nuit suivante.
  const returnDeadline = profile.sensitive.returnBy ? deadlineFor(profile.sensitive.returnBy, start, tz) : null;
  const chosenPlace = chosenCandidate?.place;
  const travel: TravelEstimate | undefined = chosenPlace
    ? await estimateTravel(
        profile,
        { lat: chosenPlace.latitude ?? null, lon: chosenPlace.longitude ?? null, name: chosenPlace.name },
        addMin(start, -ARRIVAL_MARGIN_MIN),
        addMin(end, 15),
        returnDeadline,
        DEFAULT_TRAVEL_MIN,
      )
    : undefined;
  const calc = travel?.method === 'calculated' ? travel : null;
  const departure = calc?.outbound ? new Date(calc.outbound.departure) : addMin(start, -(DEFAULT_TRAVEL_MIN + ARRIVAL_MARGIN_MIN));
  const prepStart = addMin(departure, -prep);
  const returnDeparture = calc?.inbound ? new Date(calc.inbound.departure) : addMin(end, 15);
  const homeArrival = calc?.inbound ? new Date(calc.inbound.arrival) : addMin(returnDeparture, DEFAULT_TRAVEL_MIN);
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

  // ── Étape 1 : accessibilité ────────────────────────────────────────────────
  if (!chosen || !chosenCandidate) {
    blocked = true;
    if (forcedGone) reasons.push('Ce lieu n’est plus disponible dans UNLIMITED : choisissez-en un autre.');
    else if (opts.cultureEventId) reasons.push('Cet événement n’est plus disponible (passé ou retiré de la source).');
    else reasons.push(intent.categories.length ? `Aucun lieu de type « ${intent.activityLabel} » trouvé${city ? ` à ${city}` : ''}.` : 'Type de sortie non reconnu.');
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
      reasons.push(`${unmet.length - essentialUnmet.length} besoin(s) secondaire(s) non satisfait(s) selon les données du lieu.`);
    }
    if (unknown.length || chosen.accessLevel === 'unknown' || chosen.accessLevel === 'partial' || noEntry) needsConfirm = true;
    if (hasEssentialUnknown(chosen.needs)) reasons.push('Un besoin indispensable n’est pas confirmé : à vérifier avant de partir.');
    if (unknown.length) reasons.push(`${unknown.length} information(s) d'accessibilité à confirmer.`);
    if (noEntry && !essentialUnmet.length) reasons.push(`${p.name} : non accessible selon les informations disponibles (marche ou entrée non de plain-pied).`);
    if (chosen.accessLevel === 'unknown' && !unknown.length) reasons.push('Accessibilité inconnue : à confirmer auprès du lieu.');
    if (chosen.accessLevel === 'partial' && !unknown.length) reasons.push('Accessibilité partielle ou incomplète : à confirmer auprès du lieu.');
    needReasons.push(...reasons);
    if (needMissing) confirm('Vous êtes en fauteuil, mais « Entrée sans marche » n’est pas dans vos besoins : les marches ne sont pas vérifiées pour vous. Complétez Profil › Besoins et routines.');
    if (placeReports.length) confirm(`Signalement(s) en cours sur ce lieu, non vérifié(s) : ${placeReports.map((r) => REPORT_LABEL[r]).join(', ')}.`);
    if (opts.forceEventId && !culture && chosen.event?.id !== opts.forceEventId) confirm('L’événement choisi n’est plus programmé dans ce lieu.');
    if (profile.sensitive.needsCompanion && /^(no|non)\b/i.test(effectiveOf(p.attributes, 'COMPANION_POLICY', now).value ?? '')) confirm('Accompagnant·e non accepté·e selon les informations du lieu.');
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
    const ticketActions = [
      ev || wantsEvent
        ? `Réserver ${profile.sensitive.needsCompanion ? 'votre place PMR et celle de votre accompagnant·e' : intent.withOthers ? 'les places pour le groupe' : 'votre place'}${contact ? ` (contact : ${contact})` : ''}.`
        : `Réserver une table${intent.withOthers ? ' pour le groupe' : ''}${profile.sensitive.needsCompanion ? ', accompagnant·e compris·e,' : ''} en précisant vos besoins${contact ? ` (contact : ${contact})` : ''}.`,
    ];
    steps.push({
      id: 'tickets',
      title: wantsEvent ? 'Billets et places PMR' : 'Réservation',
      status: 'action_required',
      summary: 'La réservation reste entre vos mains : UNLIMITED ne contacte personne sans vous.',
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
      `Aller calculé : départ de ${calc.homeStop.name} à ${hhmm(departure)}, arrivée ${hhmm(new Date(calc.outbound.arrival))} — ${describe(calc.outbound)}.`,
      calc.inbound
        ? `Retour calculé : départ ${hhmm(returnDeparture)}, arrivée ${hhmm(homeArrival)} — ${describe(calc.inbound)}.`
        : `Retour : ${calc.inboundReason ?? 'non calculé'} Arrivée estimée ${hhmm(homeArrival)} (forfait ${DEFAULT_TRAVEL_MIN} min).`,
      `Le temps pour rejoindre l’arrêt ${calc.homeStop.name} depuis chez vous n’est pas compté.`,
      ...calc.outbound.accessibilityNotes.slice(0, 3),
    );
  } else {
    transportDetails.push(
      `Départ conseillé vers ${hhmm(departure)} (durée forfaitaire ${DEFAULT_TRAVEL_MIN} min, non calculée, + ${ARRIVAL_MARGIN_MIN} min de marge pour l'installation).`,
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
    confirm('Accessibilité du trajet non confirmée par les données publiées : à vérifier avant de partir.');
  }
  if (stepFree && travel?.method === 'fixed_estimate') {
    const booked = prefs.includes('adapted_transport') || prefs.includes('taxi');
    confirm(`Durée de trajet forfaitaire (${travel.minutes} min), non calculée : ${booked ? 'transport adapté ou taxi accessible à réserver, disponibilité non vérifiée' : 'trajet et accessibilité à vérifier'}.`);
  }
  if (travel?.obstacles.length) {
    transportWarning = true;
    confirm(`${travel.obstacles.length} obstacle(s) signalé(s) près du trajet : ${[...new Set(travel.obstacles.map((o) => OBSTACLE_LABEL[o.kind] ?? o.kind))].join(', ')}.`);
    transportDetails.push(...travel.obstacles.map((o) => `Obstacle signalé : ${OBSTACLE_LABEL[o.kind] ?? o.kind}${o.description ? ` — ${o.description}` : ''}.`));
  }
  if (returnDeadline && homeArrival.getTime() > returnDeadline.getTime()) {
    transportWarning = true;
    confirm(`Retour estimé à ${hhmm(homeArrival)}, après votre heure limite (${hhmm(returnDeadline)}).`);
    transportDetails.push(`Heure limite de retour (${hhmm(returnDeadline)}) dépassée : partez plus tôt ou prévoyez un transport adapté / taxi.`);
  } else if (returnDeadline && (!calc || calc.inbound)) {
    transportDetails.push(`Retour avant votre heure limite (${hhmm(returnDeadline)})${calc ? '' : ', selon la durée forfaitaire'}.`);
  }
  if (calc && !calc.inbound) {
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
      ? `Trajet calculé : départ ${hhmm(departure)} de ${calc.homeStop.name}, retour ${calc.inbound ? `à ${hhmm(homeArrival)}` : 'à organiser'}. Accessibilité du trajet non confirmée.`
      : `Départ vers ${hhmm(departure)}, retour estimé à ${hhmm(homeArrival)} (durées forfaitaires).`,
    details: transportDetails,
    userActions: transportActions,
  });

  // ── Étapes 4 et 5 : contraintes horaires et routines ─────────────────────────
  const windowSlot = { startAt: prepStart, endAt: homeArrival };
  const { slots } = await loadSlots(userId, addMin(intent.date, -6 * 60), addMin(intent.date, 36 * 60));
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
    summary: clashEvents.length ? `${clashEvents.length} engagement(s) de votre planning chevauchent la sortie.` : 'Aucun conflit avec votre planning.',
    details: [`${timeSource} : ${hhmm(start)}–${hhmm(end)}.`, ...timingDetails],
    userActions: [
      ...conflicts
        .filter((c) => c.proposedSlot && c.proposedSlot.eventId !== 'planned-outing')
        .map((c) => c.suggestion),
      ...immovableClash.map((s) => `« ${s.title} » ne sera pas déplacé par l'application. Si besoin, convenez d'un autre horaire avec les personnes concernées.`),
    ],
  });

  const fixedRoutines = clashRoutines.filter((r) => r.isFixed);
  if (fixedRoutines.length) {
    needsConfirm = true;
    reasons.push('Une routine fixe tombe pendant la sortie.');
  }
  steps.push({
    id: 'routines',
    title: 'Coordination avec vos routines',
    status: fixedRoutines.length ? 'warning' : clashRoutines.length ? 'info' : 'ok',
    summary: clashRoutines.length
      ? `${clashRoutines.length} routine(s) pendant la sortie.`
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

  // ── Étape 6 : préparation ──────────────────────────────────────────────────
  const checklist: string[] = [
    wantsEvent ? 'Billets ou confirmation de réservation (format papier ou numérique)' : 'Confirmation de réservation',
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
    summary: alternatives.length ? `${alternatives.length} alternative(s) compatible(s) avec vos besoins connus.` : 'Pas d’alternative référencée pour l’instant.',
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
    { time: hhmm(departure), iso: departure.toISOString(), label: calc?.outbound ? `Départ — ${calc.homeStop.name}` : 'Départ (estimation)', kind: 'transport' },
    { time: hhmm(start), iso: start.toISOString(), label: chosen?.event && wantsEvent ? chosen.event.title : `${intent.activityLabel[0].toUpperCase()}${intent.activityLabel.slice(1)}${chosen ? ` — ${chosen.name}` : ''}`, kind: 'activity' },
    { time: hhmm(end), iso: end.toISOString(), label: 'Fin prévue', kind: 'activity' },
    { time: hhmm(returnDeparture), iso: returnDeparture.toISOString(), label: calc?.inbound ? 'Départ retour (horaire calculé)' : 'Départ retour', kind: 'return' },
    { time: hhmm(homeArrival), iso: homeArrival.toISOString(), label: calc?.inbound ? 'Arrivée calculée' : 'Arrivée estimée', kind: 'return' },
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

export function planTitle(c: PlanContent) {
  const what = c.place?.event?.title ?? (c.place ? `${c.intent.activityLabel} — ${c.place.name}` : c.intent.activityLabel);
  return `${what[0].toUpperCase()}${what.slice(1)} · ${c.intent.dateLabel}`;
}
