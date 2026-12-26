import { z } from 'zod';
import { plural } from '../../lib/plural';
import type { PlaceCategory, Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { HttpError } from '../../lib/errors';
import { fmtDayFr, fmtHm } from '../../lib/tz';
import { getFullProfile, type FullProfile } from '../profile/service';
import { knownCities, placeDetail, searchPlaces } from '../places/service';
import { buildPlan, planTitle, type PlanContent } from '../planner/engine';
import { createPlan } from '../planner/routes';
import { parseIntent } from '../planner/intent';
import { eventSummary, eventWhere } from '../events/routes';
import { earliestArrival, latestDepartureBefore, OutOfValidityError, findStop, type Journey } from '../move/transit';
import { journeyOptions, obstaclesNear } from '../move/service';
import { usesWheelchair } from '../places/accessibility';
import { proposeOrganization } from '../life/organize';
import { daySummary } from '../life/summary';

/**
 * Outils métier typés du Freedom Copilot.
 *
 * Chaque outil a un schéma d'entrée Zod (validé, et exporté en JSON Schema pour un modèle externe),
 * une exécution déterministe et deux sorties :
 *  - `text` / `payload` : affichés à l'utilisateur ;
 *  - `forModel` : version minimisée envoyée à un modèle externe (jamais les besoins, routines ou planning).
 *
 * Aucun outil ne réserve, ne paie, ne contacte un tiers, ne valide un plan ni ne modifie le planning :
 * les plans créés sont des BROUILLONS que l'utilisateur relit et valide lui-même.
 */
export interface ToolContext {
  userId: string;
  profile: FullProfile;
  now: Date;
}

export type CopilotPayload =
  | { type: 'places'; places: Array<{ id: string; name: string; accessLevel: string; city: string; isDemo: boolean; compatibility: string }> }
  | { type: 'events'; events: Array<{ id: string; title: string; startDate: string; allDay: boolean; city: string | null; venueName: string | null; hasBookingLink: boolean }>; total: number }
  | { type: 'plan'; planId: string; feasibility: string; title: string }
  | { type: 'scenarios'; scenarios: Array<{ index: number; placeId: string; name: string; feasibility: string; departure: string | null; homeArrival: string | null; travel: string; accessLevel: string; compatible: boolean }> }
  | { type: 'score'; placeId: string; name: string; compatibility: string; compatibilityScore: number | null; confidence: number; factors: Array<{ label: string; explanation: string }> }
  | { type: 'journey'; journey: Journey | null; from: string; to: string; reason?: string }
  | { type: 'schedule'; from: string; to: string; conflictCount: number }
  | { type: 'question'; question: string; quickReplies: string[] }
  | { type: 'safety'; category: string }
  | { type: 'info'; sources: Array<{ label: string; url: string }> }
  | { type: 'action'; label: string; route: string }
  | { type: 'organization'; proposals: Array<{ index: number; startAt: string; endAt: string; prepStartAt: string; companion: string; companionName: string | null }> }
  | { type: 'day'; date: string; lines: string[]; conflictCount: number };

export interface ToolResult {
  text: string;
  payload: CopilotPayload | null;
  forModel: unknown;
  /** Références pour les messages suivants (« le deuxième », « celui-là »). */
  refs?: { places?: { id: string; name: string }[]; events?: { id: string; title: string }[]; planId?: string; scenarios?: { placeId: string; name: string }[]; proposals?: { planRequest: string }[] };
}

export interface CopilotTool<S extends z.ZodType = z.ZodType> {
  name: string;
  description: string;
  input: S;
  /** true : jamais proposé à un modèle externe (données personnelles en sortie). */
  localOnly?: boolean;
  run(ctx: ToolContext, input: z.infer<S>): Promise<ToolResult>;
}

const LEVEL: Record<string, string> = {
  verified_accessible: 'accessibilité vérifiée',
  declared_accessible: 'accessibilité déclarée',
  partial: 'accessibilité partielle',
  not_accessible: 'non accessible selon les données',
  unknown: 'accessibilité inconnue',
};
const COMPAT: Record<string, string> = { compatible: 'compatible avec vos besoins', uncertain: 'compatibilité incertaine', incompatible: 'incompatible', no_needs: 'sans besoin déclaré' };
const CATS = ['BAR', 'NIGHTCLUB', 'RESTAURANT', 'CONCERT_VENUE', 'FESTIVAL', 'CINEMA', 'SHOP', 'HOTEL', 'SPORT', 'TOILET', 'MUSEUM', 'OTHER'] as const;

const tool = <S extends z.ZodType>(t: CopilotTool<S>) => t;

export const searchPlacesTool = tool({
  name: 'search_places',
  description: 'Rechercher des lieux réels (accessibilité vérifiée / déclarée / inconnue), classés selon les besoins de la personne.',
  input: z.object({
    query: z.string().max(80).optional(),
    categories: z.array(z.enum(CATS)).max(4).optional(),
    city: z.string().max(80).optional(),
    limit: z.number().int().min(1).max(8).default(5),
  }),
  async run(ctx, input) {
    // En fauteuil sans besoin coché : l'entrée sans marche est exigée pour cette recherche, et c'est dit.
    const mine = ctx.profile.sensitive;
    const assumed = usesWheelchair(ctx.profile.mobilityModes) && !mine.accessNeeds.includes('step_free_entrance');
    const needs = assumed
      ? { ...mine, accessNeeds: [...mine.accessNeeds, 'step_free_entrance' as const], essentialNeeds: mine.essentialNeeds && [...mine.essentialNeeds, 'step_free_entrance' as const] }
      : mine;
    const note = assumed ? ['Vous êtes en fauteuil : j’ai exigé une entrée sans marche. Largeur de porte, toilettes et ascenseur ne sont vérifiés que si vous les ajoutez dans Profil › Besoins et routines.'] : [];
    const { items } = await searchPlaces(
      { q: input.query, categories: input.categories as PlaceCategory[] | undefined, city: input.city, excludeUnmet: true, limit: input.limit },
      needs,
    );
    if (!items.length) {
      return {
        text: [`Je n'ai trouvé aucun lieu correspondant${input.city ? ` à ${input.city}` : ''} qui ne contredise pas vos besoins déclarés.`, ...note].join('\n'),
        payload: { type: 'places', places: [] },
        forModel: { places: [] },
      };
    }
    const places = items.map((p) => ({ id: p.id, name: p.name, accessLevel: p.accessLevel, city: p.city, isDemo: p.isDemo, compatibility: p.freedomScore.compatibility }));
    return {
      text: [
        `Voici ${items.length > 1 ? `${items.length} lieux` : 'un lieu'}${input.city ? ` à ${input.city}` : ''}${needs.accessNeeds.length ? ', classés selon vos besoins' : '. Aucun besoin dans votre profil : rien n’est vérifié pour vous'} :`,
        ...note,
        ...items.map((p, i) => {
          const unknown = p.needs.filter((n) => n.result === 'unknown').length;
          return `${i + 1}. ${p.name} — ${LEVEL[p.accessLevel]}${unknown ? `, ${plural(unknown, 'point')} à confirmer` : ''}${p.isDemo ? ' (démo)' : ''}`;
        }),
      ].join('\n'),
      payload: { type: 'places', places },
      // Pour un modèle externe : ni besoins ni score personnel.
      forModel: { places: items.map((p, i) => ({ ref: i + 1, id: p.id, name: p.name, city: p.city, category: p.category, accessibility: LEVEL[p.accessLevel], demo: p.isDemo })) },
      refs: { places: items.map((p) => ({ id: p.id, name: p.name })) },
    };
  },
});

export const explainScoreTool = tool({
  name: 'explain_score',
  description: 'Expliquer le Freedom Score d’un lieu (compatibilité avec les besoins + confiance dans les informations).',
  input: z.object({ placeId: z.string().uuid() }),
  localOnly: true,
  async run(ctx, input) {
    let d: Awaited<ReturnType<typeof placeDetail>>;
    try {
      d = await placeDetail(input.placeId, ctx.userId, ctx.profile.sensitive);
    } catch {
      throw new HttpError(404, 'not_found', 'Lieu introuvable');
    }
    const s = d.freedomScore;
    const lines = [
      `Freedom Score de ${d.name} : ${s.summary}`,
      s.compatibilityScore != null ? `Compatibilité : ${s.compatibilityScore}/100 (${COMPAT[s.compatibility]}).` : 'Compatibilité : pas de score, car aucun besoin n’est déclaré dans votre profil (je ne devine pas).',
      `Confiance dans les informations : ${s.confidence}/100 (${s.confidenceLabel}).`,
      ...s.factors.map((f) => `• ${f.explanation}`),
      'La compatibilité et la confiance ne sont jamais fusionnées : un besoin indispensable non satisfait rend le lieu incompatible, quels que soient les autres points.',
    ];
    return {
      text: lines.join('\n'),
      payload: { type: 'score', placeId: d.id, name: d.name, compatibility: s.compatibility, compatibilityScore: s.compatibilityScore, confidence: s.confidence, factors: s.factors.map((f) => ({ label: f.label, explanation: f.explanation })) },
      forModel: { name: d.name, note: 'Explication personnelle affichée localement uniquement.' },
      refs: { places: [{ id: d.id, name: d.name }] },
    };
  },
});

export const searchEventsTool = tool({
  name: 'search_events',
  description: 'Rechercher des concerts, spectacles et soirées réels (source DATAtourisme) par artiste, ville, genre et dates. Ne jamais inventer d’événement, de tarif ou de billet.',
  input: z.object({
    query: z.string().max(80).optional(),
    city: z.string().max(80).optional(),
    genre: z.string().max(60).optional(),
    from: z.string().datetime({ offset: true }).optional(),
    to: z.string().datetime({ offset: true }).optional(),
    limit: z.number().int().min(1).max(8).default(5),
  }),
  async run(ctx, input) {
    const where = eventWhere({ q: input.query, city: input.city, genre: input.genre, from: input.from ? new Date(input.from) : undefined, to: input.to ? new Date(input.to) : undefined, page: 1, pageSize: input.limit }, ctx.now);
    const [total, rows] = await Promise.all([
      prisma.cultureEvent.count({ where }),
      prisma.cultureEvent.findMany({ where, orderBy: [{ startDate: 'asc' }], take: input.limit }),
    ]);
    const tz = ctx.profile.timeZone;
    const when = (e: (typeof rows)[number]) => `${fmtDayFr(e.startDate, tz)}${e.allDay ? '' : ` à ${fmtHm(e.startDate, tz)}`}`;
    if (!rows.length) {
      return {
        text: "Je n'ai trouvé aucun événement correspondant dans les données ouvertes importées (DATAtourisme, Grand Nancy). Je n'invente pas d'événement : essayez d'élargir les dates ou la ville.",
        payload: { type: 'events', events: [], total: 0 },
        forModel: { events: [] },
      };
    }
    return {
      text: [
        `${plural(total, 'événement trouvé', 'événements trouvés')}${total > rows.length ? `, voici les ${rows.length} premiers` : ''} (source : DATAtourisme) :`,
        ...rows.map((e, i) => `${i + 1}. ${e.title} — ${when(e)}${e.venueName ? `, ${e.venueName}` : ''}${e.city ? ` (${e.city})` : ''}`),
        ...(rows.some((e) => e.accessibilityText || e.accessibilityLabels.length) ? [] : ['Accessibilité et places PMR : non communiquées par la source, à demander à l’organisateur.']),
        'Disponibilité des billets non vérifiée : seul le lien officiel publié fait foi.',
      ].join('\n'),
      payload: { type: 'events', events: rows.map((e) => ({ ...eventSummary(e), startDate: e.startDate.toISOString() })), total },
      forModel: { total, events: rows.map((e, i) => ({ ref: i + 1, id: e.id, title: e.title, when: when(e), venue: e.venueName, city: e.city, types: e.types, bookingLinkPublished: !!e.bookingUrl })) },
      refs: { events: rows.map((e) => ({ id: e.id, title: e.title })) },
    };
  },
});

function planText(c: PlanContent, tz: string) {
  const head = c.feasibility === 'blocked' ? "Je n'ai pas pu construire de plan complet." : c.feasibility === 'ready' ? 'Votre brouillon de plan est prêt.' : "J'ai préparé un brouillon de plan, avec des points à confirmer.";
  return [
    `${head}${c.place ? ` Lieu : ${c.place.name} (${LEVEL[c.place.accessLevel]}${c.place.isDemo ? ', démo' : ''}).` : ''}`,
    ...c.feasibilityReasons.map((x) => `• ${x}`),
    c.window
      ? `Départ ${c.travel?.method === 'calculated' && c.travel.outbound ? 'calculé' : 'estimé'} vers ${fmtHm(new Date(c.window.departure), tz)}, retour ${c.travel?.method === 'calculated' && c.travel.inbound ? 'calculé' : 'estimé'} vers ${fmtHm(new Date(c.window.homeArrival), tz)}.`
      : '',
    'Ouvrez le plan pour relire les étapes et le valider vous-même. Rien n’est réservé.',
  ]
    .filter(Boolean)
    .join('\n');
}

export const createPlanDraftTool = tool({
  name: 'create_plan_draft',
  description: 'Créer un BROUILLON de plan Freedom Planner (jamais validé ni réservé automatiquement) depuis une envie, un lieu ou un événement réel.',
  input: z
    .object({ request: z.string().min(3).max(500).optional(), placeId: z.string().uuid().optional(), cultureEventId: z.string().uuid().optional() })
    .refine((x) => x.request || x.cultureEventId, 'request ou cultureEventId requis'),
  async run(ctx, input) {
    let plan;
    if (input.cultureEventId) {
      const e = await prisma.cultureEvent.findUnique({ where: { id: input.cultureEventId }, select: { title: true } });
      if (!e) throw new HttpError(404, 'not_found', 'Événement introuvable');
      plan = await createPlan(ctx.userId, `Organiser ma sortie : ${e.title}`, undefined, input.cultureEventId);
    } else {
      plan = await createPlan(ctx.userId, input.request!, input.placeId);
    }
    const c = plan.content;
    return {
      text: planText(c, ctx.profile.timeZone),
      payload: { type: 'plan', planId: plan.id, feasibility: c.feasibility, title: plan.title },
      forModel: { planId: plan.id, title: plan.title, feasibility: c.feasibility, status: 'DRAFT', note: 'Détails personnels affichés localement.' },
      refs: { planId: plan.id, places: c.alternatives.map((a) => ({ id: a.placeId, name: a.name })) },
    };
  },
});

export const modifyPlanDraftTool = tool({
  name: 'modify_plan_draft',
  description: 'Modifier un brouillon de plan : changer de lieu (placeId) ou de jour/heure (newRequest). Un plan validé ou annulé n’est jamais modifié.',
  input: z.object({ planId: z.string().uuid(), placeId: z.string().uuid().optional(), newRequest: z.string().min(2).max(300).optional() }).refine((x) => x.placeId || x.newRequest, 'placeId ou newRequest requis'),
  async run(ctx, input) {
    const plan = await prisma.plan.findFirst({ where: { id: input.planId, userId: ctx.userId } });
    if (!plan) throw new HttpError(404, 'not_found', 'Plan introuvable');
    if (plan.status !== 'DRAFT') {
      return { text: 'Ce plan est déjà validé ou annulé : je ne le modifie pas. Je peux en préparer un nouveau.', payload: null, forModel: { error: 'not_draft' } };
    }
    const shown = plan.content as unknown as PlanContent;
    if (shown.cultureEvent && input.placeId) {
      return { text: 'Un plan d’événement garde le lieu de l’événement. Je peux préparer un autre plan si vous voulez changer de sortie.', payload: null, forModel: { error: 'event_plan' } };
    }
    const intentText = input.newRequest ? `${plan.intent} ${input.newRequest}` : plan.intent;
    const content = await buildPlan(ctx.userId, intentText, ctx.profile, {
      forcePlaceId: input.placeId ?? (input.newRequest ? (shown.place?.virtualVenue ? undefined : shown.place?.placeId) : undefined),
      cultureEventId: shown.cultureEvent?.id,
    });
    const r = await prisma.plan.updateMany({
      where: { id: plan.id, userId: ctx.userId, status: 'DRAFT', updatedAt: plan.updatedAt },
      data: { intent: intentText, content: content as unknown as Prisma.InputJsonValue, title: planTitle(content), date: new Date(content.window?.start ?? content.intent.date) },
    });
    if (!r.count) return { text: 'Le plan a changé entre-temps : rouvrez-le avant de le modifier.', payload: null, forModel: { error: 'plan_changed' } };
    return {
      text: `Brouillon modifié.\n${planText(content, ctx.profile.timeZone)}`,
      payload: { type: 'plan', planId: plan.id, feasibility: content.feasibility, title: planTitle(content) },
      forModel: { planId: plan.id, title: planTitle(content), feasibility: content.feasibility, status: 'DRAFT' },
      refs: { planId: plan.id, places: content.alternatives.map((a) => ({ id: a.placeId, name: a.name })) },
    };
  },
});

export const proposeScenariosTool = tool({
  name: 'propose_scenarios',
  description: 'Comparer jusqu’à 3 scénarios de sortie (lieux différents) pour une envie, sans rien enregistrer ni réserver.',
  input: z.object({ request: z.string().min(3).max(500) }),
  async run(ctx, input) {
    const base = await buildPlan(ctx.userId, input.request, ctx.profile, { now: ctx.now });
    const options = [base.place, ...base.alternatives].filter((x): x is NonNullable<typeof x> => !!x).slice(0, 3);
    if (!options.length) {
      return { text: base.feasibilityReasons.join('\n') || 'Aucun scénario possible avec les données actuelles.', payload: { type: 'scenarios', scenarios: [] }, forModel: { scenarios: [] } };
    }
    const tz = ctx.profile.timeZone;
    const intent = { ...base.intent, date: new Date(base.intent.date) };
    const built = await Promise.all(
      options.map((o, i) => (i === 0 ? Promise.resolve(base) : buildPlan(ctx.userId, input.request, ctx.profile, { now: ctx.now, forcePlaceId: o.placeId, intent }))),
    );
    const scenarios = built.map((c, i) => ({
      index: i + 1,
      placeId: options[i].placeId,
      name: options[i].name,
      feasibility: c.feasibility,
      departure: c.window?.departure ?? null,
      homeArrival: c.window?.homeArrival ?? null,
      travel: c.travel?.method === 'calculated' && c.travel.outbound ? `trajet calculé (horaires ${c.travel.source.network})` : 'durée forfaitaire',
      accessLevel: options[i].accessLevel,
      compatible: options[i].compatible,
    }));
    const feas = { ready: 'prêt', needs_confirmation: 'à confirmer', blocked: 'bloqué' } as Record<string, string>;
    return {
      text: [
        `${plural(scenarios.length, 'scénario')} pour « ${base.intent.activityLabel} », ${base.intent.dateLabel} :`,
        ...scenarios.map(
          (s) =>
            `${s.index}. ${s.name} — ${LEVEL[s.accessLevel]}, ${feas[s.feasibility]}${s.departure ? `, départ ${fmtHm(new Date(s.departure), tz)}, retour ${fmtHm(new Date(s.homeArrival!), tz)}` : ''} (${s.travel})`,
        ),
        scenarios.length > 1 ? `Dites « le scénario ${Math.min(2, scenarios.length)} » pour en faire un brouillon de plan.` : 'Dites « le scénario 1 » pour en faire un brouillon de plan.',
      ].join('\n'),
      payload: { type: 'scenarios', scenarios },
      forModel: { scenarios: scenarios.map((s) => ({ ref: s.index, placeId: s.placeId, name: s.name, feasibility: s.feasibility, travel: s.travel })) },
      refs: { scenarios: scenarios.map((s) => ({ placeId: s.placeId, name: s.name })), places: scenarios.map((s) => ({ id: s.placeId, name: s.name })) },
    };
  },
});

export const planJourneyTool = tool({
  name: 'plan_journey',
  description: 'Calculer un trajet en transports en commun (horaires théoriques réels du réseau de la personne) depuis l’arrêt habituel vers un lieu ou un événement. L’accessibilité n’est jamais supposée.',
  input: z.object({ placeId: z.string().uuid().optional(), cultureEventId: z.string().uuid().optional(), arriveBy: z.string().datetime({ offset: true }).optional(), departAt: z.string().datetime({ offset: true }).optional() }),
  localOnly: true,
  async run(ctx, input) {
    const found = findStop(ctx.profile.sensitive.homeStopId);
    if (!found) {
      return {
        text: 'Pour calculer un trajet réel, choisissez d’abord votre arrêt de départ habituel dans Profil › Déplacements.',
        payload: { type: 'action', label: 'Choisir mon arrêt', route: '/profile/mobility' },
        forModel: { error: 'home_stop_missing' },
      };
    }
    const { snapshot: snap, stop: home } = found;
    let dest: { lat: number; lon: number; label: string } | null = null;
    if (input.placeId) {
      const p = await prisma.place.findUnique({ where: { id: input.placeId }, select: { name: true, latitude: true, longitude: true } });
      if (p) dest = { lat: p.latitude, lon: p.longitude, label: p.name };
    } else if (input.cultureEventId) {
      const e = await prisma.cultureEvent.findUnique({ where: { id: input.cultureEventId } });
      if (e?.lat != null && e.lon != null) dest = { lat: e.lat, lon: e.lon, label: e.venueName ?? e.title };
    }
    if (!dest) return { text: 'Je ne connais pas la position de cette destination.', payload: null, forModel: { error: 'no_destination' } };
    const opts = journeyOptions(ctx.profile);
    const origin = { lat: home.lat, lon: home.lon, label: home.name };
    let j: Journey | null = null;
    try {
      j = input.arriveBy
        ? latestDepartureBefore(snap, origin, dest, new Date(new Date(input.arriveBy).getTime() - 3 * 3600_000), new Date(input.arriveBy), opts)
        : earliestArrival(snap, origin, dest, input.departAt ? new Date(input.departAt) : ctx.now, opts);
    } catch (e) {
      if (!(e instanceof OutOfValidityError)) throw e;
      return { text: `Cette date est hors de la période des horaires publiés par le réseau ${snap.network.short}.`, payload: { type: 'journey', journey: null, from: home.name, to: dest.label, reason: 'outside_timetable' }, forModel: { error: 'outside_timetable' } };
    }
    const tz = ctx.profile.timeZone;
    if (!j) return { text: `Aucun trajet trouvé depuis ${home.name} (marche maximale ${opts.maxWalkMinutes} min).`, payload: { type: 'journey', journey: null, from: home.name, to: dest.label, reason: 'none' }, forModel: { error: 'none' } };
    const steps = j.legs.map((l) =>
      l.kind === 'ride' ? `Ligne ${l.line} (${l.headsign}) : ${l.from.name} ${fmtHm(new Date(l.departure), tz)} → ${l.to.name} ${fmtHm(new Date(l.arrival), tz)}` : l.kind === 'walk' ? `${l.minutes} min à pied/fauteuil (estimé) vers ${l.to}` : `Correspondance vers ${l.to} (${l.minutes} min)`,
    );
    const obstacles = await obstaclesNear([origin, dest, ...j.legs.flatMap((l) => (l.kind === 'ride' ? [l.from, l.to] : []))]);
    return {
      text: [`Trajet calculé de ${home.name} à ${dest.label} : départ ${fmtHm(new Date(j.departure), tz)}, arrivée ${fmtHm(new Date(j.arrival), tz)} (${j.durationMinutes} min).`, ...steps.map((s) => `• ${s}`), ...j.accessibilityNotes.slice(0, 2), ...(obstacles.length ? [`Attention : ${obstacles.length} obstacle(s) signalé(s) près de ce trajet, à voir dans l’écran Déplacements ou dans un plan.`] : [])].join('\n'),
      payload: { type: 'journey', journey: j, from: home.name, to: dest.label },
      forModel: { note: 'Trajet affiché localement.' },
    };
  },
});

export const organizeAroundWishTool = tool({
  name: 'organize_around_wish',
  description: 'Proposer des créneaux pour une envie en respectant le planning (soins prescrits, aides humaines, préparation, heures choisies). Ne modifie rien.',
  input: z.object({ request: z.string().min(3).max(500) }),
  localOnly: true,
  async run(ctx, input) {
    const r = await proposeOrganization(ctx.userId, input.request, ctx.now);
    return {
      text: r.text,
      payload: {
        type: 'organization',
        proposals: r.proposals.map((p) => ({ index: p.index, startAt: p.startAt.toISOString(), endAt: p.endAt.toISOString(), prepStartAt: p.prepStartAt.toISOString(), companion: p.companion.status, companionName: p.companion.name })),
      },
      forModel: { note: 'Créneaux personnels affichés localement.' },
      refs: { proposals: r.proposals.map((p) => ({ planRequest: p.planRequest })) },
    };
  },
});

export const daySummaryTool = tool({
  name: 'day_summary',
  description: 'Résumer une journée du planning (engagements, soins, passages d’aides, préparation, conflits, moments libres).',
  input: z.object({ date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional() }),
  localOnly: true,
  async run(ctx, input) {
    const d = await daySummary(ctx.userId, input.date, ctx.now);
    return {
      text: d.lines.join('\n'),
      payload: { type: 'day', date: d.date, lines: d.lines, conflictCount: d.counts.conflicts },
      forModel: { note: 'Résumé personnel affiché localement.' },
    };
  },
});

export const TOOLS = [searchPlacesTool, explainScoreTool, searchEventsTool, createPlanDraftTool, modifyPlanDraftTool, proposeScenariosTool, planJourneyTool, organizeAroundWishTool, daySummaryTool] as CopilotTool[];

/** Outils exposables à un modèle externe (sorties minimisées), au format JSON Schema. */
export function toolSchemasForModel() {
  return TOOLS.filter((t) => !t.localOnly).map((t) => {
    const schema = z.toJSONSchema(t.input, { io: 'input', unrepresentable: 'any' }) as Record<string, unknown>;
    delete schema.$schema;
    return { name: t.name, description: t.description, input_schema: schema };
  });
}

export async function runTool(name: string, rawInput: unknown, ctx: ToolContext): Promise<ToolResult> {
  const t = TOOLS.find((x) => x.name === name);
  if (!t) throw new HttpError(400, 'unknown_tool', `Outil inconnu : ${name}`);
  const input = t.input.parse(rawInput);
  return t.run(ctx, input);
}

export async function toolContext(userId: string, now = new Date()): Promise<ToolContext> {
  return { userId, profile: await getFullProfile(userId), now };
}

export { knownCities, parseIntent };
