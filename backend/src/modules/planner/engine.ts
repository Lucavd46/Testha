import type { AccessibilityAttribute, Place, VenueEvent } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import type { ReportType } from '@prisma/client';
import { accessLevel, checkNeeds, hasEssentialUnknown, hasEssentialUnmet, isStale, matchScore, reasonLabel, type AccessLevel, type NeedCheck } from '../places/accessibility';
import { demoFilter, OPEN_REPORTS_INCLUDE } from '../places/service';
import type { FullProfile } from '../profile/service';
import { detectConflicts, isImmovable, overlaps, type Slot } from '../calendar/conflicts';
import { loadSlots } from '../calendar/routes';
import { parseIntent, type ParsedIntent } from './intent';
import { addLocalDays, atLocalTime, fmtHm, localHour } from '../../lib/tz';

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
}
export interface PlanContent {
  version: 1;
  intent: Omit<ParsedIntent, 'date'> & { date: string };
  feasibility: 'ready' | 'needs_confirmation' | 'blocked';
  feasibilityReasons: string[];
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
}

/** Hypothèses par défaut, toujours présentées comme des estimations. */
export const DEFAULT_TRAVEL_MIN = 45;
export const ARRIVAL_MARGIN_MIN = 30;

type Candidate = { place: Place & { attributes: AccessibilityAttribute[]; reports: { type: ReportType }[] }; event: VenueEvent | null };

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

async function findCandidates(intent: ParsedIntent, city: string | null, tz: string): Promise<Candidate[]> {
  if (!intent.categories.length) return [];
  // Jusqu'à 6 h le lendemain, calculé sur le calendrier local (robuste aux changements d'heure).
  const dayEnd = atLocalTime(addLocalDays(intent.date, 1, tz), '06:00', tz);
  const places = await prisma.place.findMany({
    where: {
      ...demoFilter(),
      category: { in: intent.categories },
      ...(city ? { city: { equals: city, mode: 'insensitive' } } : {}),
    },
    include: {
      attributes: true,
      reports: OPEN_REPORTS_INCLUDE,
      venueEvents: { where: { startsAt: { gte: intent.date, lt: dayEnd } }, orderBy: { startsAt: 'asc' } },
    },
    take: 200,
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
}

export async function buildPlan(userId: string, text: string, profile: FullProfile, opts: BuildOptions = {}): Promise<PlanContent> {
  const now = opts.now ?? new Date();
  const cities = (await prisma.place.findMany({ distinct: ['city'], select: { city: true } })).map((c) => c.city);
  const tz = profile.timeZone;
  const hhmm = (d: Date) => fmtHm(d, tz);
  const intent = opts.intent ?? parseIntent(text, now, cities, tz);
  const city = intent.city ?? profile.city ?? null;
  const disclaimers: string[] = [
    'Les durées de trajet sont des estimations par défaut : aucun calcul d’itinéraire en temps réel n’est connecté.',
    'La disponibilité des billets et des places PMR n’est pas vérifiée en temps réel : aucune billetterie n’est connectée.',
  ];

  // 1. Candidats, classés selon les besoins déclarés ; les événements du jour sont prioritaires pour concerts/festivals.
  // Pas de repli silencieux vers une autre ville : la ville cherchée est toujours celle annoncée.
  const candidates = await findCandidates(intent, city, tz);
  const otherCities =
    !candidates.length && city && intent.categories.length
      ? [...new Set((await findCandidates(intent, null, tz)).map((c) => c.place.city))].filter((c) => c.toLowerCase() !== city.toLowerCase())
      : [];
  const wantsEvent = intent.categories.some((c) => c === 'CONCERT_VENUE' || c === 'FESTIVAL');
  const options = candidates
    .map((c) => toOption(c, profile, now))
    .sort((a, b) => Number(!!b.event && wantsEvent) - Number(!!a.event && wantsEvent) || b.score - a.score || a.name.localeCompare(b.name));

  let chosen = opts.forcePlaceId
    ? (options.find((o) => o.placeId === opts.forcePlaceId && (opts.forceEventId === undefined || (o.event?.id ?? null) === opts.forceEventId)) ??
      options.find((o) => o.placeId === opts.forcePlaceId))
    : undefined;
  if (!chosen) chosen = options.find((o) => o.compatible && o.accessLevel !== 'not_accessible') ?? options[0];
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
  const departure = addMin(start, -(DEFAULT_TRAVEL_MIN + ARRIVAL_MARGIN_MIN));
  const prepStart = addMin(departure, -prep);
  const returnDeparture = addMin(end, 15);
  const homeArrival = addMin(returnDeparture, DEFAULT_TRAVEL_MIN);

  const steps: PlanStep[] = [];
  const reasons: string[] = [];
  let blocked = false;
  let needsConfirm = false;

  // ── Étape 1 : accessibilité ────────────────────────────────────────────────
  if (!chosen || !chosenCandidate) {
    blocked = true;
    reasons.push(intent.categories.length ? `Aucun lieu de type « ${intent.activityLabel} » trouvé${city ? ` à ${city}` : ''}.` : 'Type de sortie non reconnu.');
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
    const status: StepStatus = unmet.length ? 'warning' : unknown.length || chosen.accessLevel === 'unknown' ? 'action_required' : 'ok';
    // Un besoin indispensable incompatible n'est jamais compensé : le plan n'est pas réalisable en l'état.
    if (essentialUnmet.length) {
      blocked = true;
      reasons.push(`Besoin indispensable non satisfait : ${essentialUnmet.map((n) => n.label.toLowerCase()).join(', ')}.`);
    }
    if (unmet.length > essentialUnmet.length) {
      needsConfirm = true;
      reasons.push(`${unmet.length - essentialUnmet.length} besoin(s) secondaire(s) non satisfait(s) selon les données du lieu.`);
    }
    if (unknown.length || chosen.accessLevel === 'unknown' || chosen.accessLevel === 'partial') needsConfirm = true;
    if (hasEssentialUnknown(chosen.needs)) reasons.push('Un besoin indispensable n’est pas confirmé : à vérifier avant de partir.');
    if (unknown.length) reasons.push(`${unknown.length} information(s) d'accessibilité à confirmer.`);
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
        ...stale.map((a) => `Information vérifiée il y a plus de 18 mois : ${a.key}. À revérifier.`),
        ...(p.isDemo ? ['Lieu de démonstration : informations fictives.'] : []),
      ],
      userActions: unknown.length
        ? [`Confirmer auprès du lieu${p.phone ? ` (${p.phone})` : ''} : ${unknown.map((u) => u.label.toLowerCase()).join(', ')}.`]
        : [],
    });

    // ── Étape 2 : billets et places PMR ───────────────────────────────────────
    const seat = p.attributes.find((a) => a.key === 'PMR_SEATING');
    const companion = p.attributes.find((a) => a.key === 'COMPANION_POLICY');
    const ev = chosenCandidate.event;
    const ticketDetails: string[] = [];
    if (ev) ticketDetails.push(`Événement : ${ev.title}${ev.isDemo ? ' (démonstration)' : ''}.`);
    ticketDetails.push(
      seat && seat.status !== 'UNKNOWN' && seat.value
        ? `Places PMR : ${seat.value === 'yes' ? 'oui' : seat.value === 'no' ? 'non' : seat.value} (${seat.status === 'VERIFIED' ? 'vérifié' : 'déclaré'}).`
        : 'Places PMR : information inconnue.',
    );
    if (ev?.pmrInfo) ticketDetails.push(`Infos organisateur : ${ev.pmrInfo}`);
    ticketDetails.push(
      companion && companion.status !== 'UNKNOWN' && companion.value
        ? `Accompagnement : ${companion.value} (${companion.status === 'VERIFIED' ? 'vérifié' : 'déclaré'}).`
        : "Conditions d'accompagnement : information inconnue.",
    );
    const contact = ev?.organizerContact ?? p.phone ?? p.website;
    const ticketActions = [
      ev || wantsEvent
        ? `Réserver ${profile.sensitive.needsCompanion ? 'votre place PMR et celle de votre accompagnant·e' : intent.withOthers ? 'les places pour le groupe' : 'votre place'}${contact ? ` (contact : ${contact})` : ''}.`
        : `Réserver une table${intent.withOthers ? ' pour le groupe' : ''} en précisant vos besoins${contact ? ` (contact : ${contact})` : ''}.`,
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
  const transportDetails: string[] = [
    `Départ conseillé vers ${hhmm(departure)} (trajet estimé ${DEFAULT_TRAVEL_MIN} min + ${ARRIVAL_MARGIN_MIN} min de marge pour l'installation).`,
    `Retour : départ vers ${hhmm(returnDeparture)}, arrivée estimée ${hhmm(homeArrival)}.`,
  ];
  const transportActions: string[] = [];
  if (prefs.includes('adapted_transport')) {
    transportActions.push('Réserver le transport adapté aller et retour, en respectant le délai de réservation de votre service local.');
  }
  if (prefs.includes('public_transport')) {
    transportDetails.push("Transports en commun : vérifiez l'état des ascenseurs des stations sur l'application de votre réseau le jour même.");
    if (localHour(returnDeparture, tz) >= 23 || localHour(returnDeparture, tz) < 5) {
      transportDetails.push('Retour tardif : les transports en commun peuvent ne plus circuler. Prévoyez un taxi accessible.');
    }
  }
  if (prefs.includes('car')) {
    const parking = chosenCandidate?.place.attributes.find((a) => a.key === 'PMR_PARKING');
    transportDetails.push(
      parking && parking.status !== 'UNKNOWN' ? `Stationnement PMR : ${parking.value} (${parking.status === 'VERIFIED' ? 'vérifié' : 'déclaré'}).` : 'Stationnement PMR à proximité : information inconnue.',
    );
  }
  if (prefs.includes('taxi')) transportActions.push('Réserver un taxi accessible (véhicule adapté si nécessaire) pour l’aller et le retour.');
  if (!prefs.length) transportDetails.push('Aucune préférence de transport renseignée : ajoutez-les dans votre profil pour un plan plus précis.');
  transportActions.push('Garder un numéro de taxi accessible en solution de secours.');
  steps.push({
    id: 'transport',
    title: 'Organisation du transport',
    status: prefs.includes('adapted_transport') || prefs.includes('taxi') ? 'action_required' : 'info',
    summary: `Départ vers ${hhmm(departure)}, retour estimé à ${hhmm(homeArrival)}.`,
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
    ],
    userActions: [],
  });

  // ── Étape 8 : planning complet ──────────────────────────────────────────────
  const timeline: TimelineItem[] = [
    { time: hhmm(prepStart), iso: prepStart.toISOString(), label: 'Début de la préparation', kind: 'prep' },
    { time: hhmm(departure), iso: departure.toISOString(), label: 'Départ (estimation)', kind: 'transport' },
    { time: hhmm(start), iso: start.toISOString(), label: chosen?.event && wantsEvent ? chosen.event.title : `${intent.activityLabel[0].toUpperCase()}${intent.activityLabel.slice(1)}${chosen ? ` — ${chosen.name}` : ''}`, kind: 'activity' },
    { time: hhmm(end), iso: end.toISOString(), label: 'Fin prévue', kind: 'activity' },
    { time: hhmm(returnDeparture), iso: returnDeparture.toISOString(), label: 'Départ retour', kind: 'return' },
    { time: hhmm(homeArrival), iso: homeArrival.toISOString(), label: 'Arrivée estimée', kind: 'return' },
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
    conflictKeys: clashing.map((s) => `${s.virtual ? 'routine' : 'event'}:${s.id}:${s.startAt.toISOString()}:${s.endAt.toISOString()}`).sort(),
  };
}

export function planTitle(c: PlanContent) {
  const what = c.place?.event?.title ?? (c.place ? `${c.intent.activityLabel} — ${c.place.name}` : c.intent.activityLabel);
  return `${what[0].toUpperCase()}${what.slice(1)} · ${c.intent.dateLabel}`;
}
