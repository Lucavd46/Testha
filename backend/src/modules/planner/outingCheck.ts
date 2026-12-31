import { createHash } from 'node:crypto';
import type { Plan, PlaceCategory, Prisma } from '@prisma/client';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { HttpError, notFound } from '../../lib/errors';
import { fmtHm, fromLocalDateStr, localDateStr, LOCAL_DATE_RE, startOfLocalDay } from '../../lib/tz';
import { demoFilter } from '../places/service';
import { eventVisibility } from '../events/routes';
import { personalMargin } from '../outing/reviews';
import { getFullProfile, type FullProfile } from '../profile/service';
import { ARRIVAL_MARGIN_MIN, buildPlan, dayLabel, planTitle, type BuildOptions, type PlanAdjustments, type PlanContent } from './engine';
import { doorInZone, returnSentence, type DoorSettings, type DoorToDoor } from './doorToDoor';
import { replacedPlanIds } from './fallback';
import type { ParsedIntent } from './intent';

/**
 * « Vérifier ma sortie » : aller et retour porte à porte, pour le lieu, l'événement ou le plan exact choisi.
 *
 *  - un seul calcul : chaque proposition est un plan complet du Planner (engine.ts), pas une estimation à part ;
 *  - les contraintes impératives d'abord (besoins, heure limite, soins et engagements fixes), les préférences ensuite ;
 *  - rien n'est enregistré par la vérification ; un refus dit pourquoi, et ce que l'on peut essayer.
 */
const hm = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'Heure attendue : HH:MM');
const minutes = (max: number) => z.number().int().min(0).max(max).nullable().optional();
export const doorSchema = z
  .object({
    leaveAt: hm.nullable().optional(),
    homeToStopMinutes: minutes(120),
    stopToHomeMinutes: minutes(120),
    tripMinutes: minutes(24 * 60),
    settleMinutes: minutes(180),
    connectionMinutes: minutes(60),
    comfortMinutes: minutes(180),
    arriveBy: hm.nullable().optional(),
    returnBy: hm.nullable().optional(),
    tripBackMinutes: minutes(24 * 60),
    prepMinutes: minutes(300),
    departStopId: z.string().min(1).max(40).nullable().optional(),
    returnStopId: z.string().min(1).max(40).nullable().optional(),
    departLabel: z.string().trim().min(1).max(60).nullable().optional(),
    returnLabel: z.string().trim().min(1).max(60).nullable().optional(),
  })
  .strict();
const subject = {
  placeId: z.string().uuid().optional(),
  /** Événement d'un lieu UNLIMITED (avec `placeId`). */
  eventId: z.string().uuid().optional(),
  /** Événement importé (Freedom Night). */
  cultureEventId: z.string().uuid().optional(),
  planId: z.string().uuid().optional(),
  date: z.string().regex(LOCAL_DATE_RE).optional(),
  startTime: hm.optional(),
  /** Transport préféré, repris d'une sortie ou d'un modèle : essayé en premier, jamais imposé. */
  transport: z.enum(['public_transport', 'adapted_transport', 'taxi', 'car', 'walking', 'driven_by_relative']).optional(),
  door: doorSchema.default({}),
};
const oneSubject = (b: { placeId?: string; cultureEventId?: string; planId?: string }) => [b.placeId, b.cultureEventId, b.planId].filter(Boolean).length === 1;
export const outingCheckSchema = z.object(subject).strict().refine(oneSubject, 'Choisissez un lieu, un événement ou un plan');
export const outingSaveSchema = z.object({ ...subject, proposalId: z.string().regex(/^[0-9a-f]{12}$/) }).strict().refine(oneSubject, 'Choisissez un lieu, un événement ou un plan');
export type OutingCheckInput = z.infer<typeof outingCheckSchema>;

/** Modification à prévisualiser : l'application la montre dans le formulaire, elle ne l'enregistre pas. */
export interface Change {
  label: string;
  door: DoorSettings;
}
/** Ce qui bloque ou reste à vérifier : lu par la recherche d'idées pour dire quel filtre écarte une sortie. */
export type About = 'return' | 'engagement' | 'access' | 'arrival' | 'departure' | 'transport';
export interface Issue {
  about: About;
  level: 'blocking' | 'warning' | 'missing';
  text: string;
  change: Change | null;
}
export interface Proposal {
  id: string;
  title: string;
  mode: string;
  verdict: 'ok' | 'to_confirm' | 'refused';
  returnText: string | null;
  door: DoorToDoor;
  issues: Issue[];
  /** Autres points à vérifier, dits par le Planner. */
  toConfirm: string[];
  cost: { known: string | null; missing: string };
}
interface Built extends Proposal {
  content: PlanContent;
  options: BuildOptions;
}

export const ACTIVITY: Partial<Record<PlaceCategory, { label: string; minutes: number }>> = {
  RESTAURANT: { label: 'restaurant', minutes: 120 },
  BAR: { label: 'bar', minutes: 150 },
  NIGHTCLUB: { label: 'soirée en club', minutes: 240 },
  CONCERT_VENUE: { label: 'concert', minutes: 180 },
  FESTIVAL: { label: 'festival', minutes: 300 },
  CINEMA: { label: 'cinéma', minutes: 150 },
  MUSEUM: { label: 'musée', minutes: 120 },
  SHOP: { label: 'shopping', minutes: 120 },
  SPORT: { label: 'activité sportive', minutes: 120 },
};
const MODE_TITLE: Record<string, string> = {
  public_transport: 'En transports en commun',
  adapted_transport: 'En transport adapté',
  taxi: 'En taxi accessible',
  car: 'En voiture',
  walking: 'À pied ou en fauteuil',
  driven_by_relative: 'Conduit·e par un proche',
};
const MAX_PROPOSALS = 3;

interface Subject {
  options: BuildOptions;
  text: string;
  plan: Plan | null;
  /** Tarif tel que publié par la source, sinon null. */
  price: string | null;
  /** L'horaire vient d'un événement : la personne ne le choisit pas. */
  fixedTime: boolean;
  endKnown: boolean;
}

async function readSubject(userId: string, input: OutingCheckInput, profile: FullProfile, now: Date): Promise<Subject> {
  const tz = profile.timeZone;
  if (input.planId) {
    const plan = await prisma.plan.findFirst({ where: { id: input.planId, userId } });
    if (!plan) throw notFound('Plan');
    const c = plan.content as unknown as PlanContent;
    if (plan.status === 'CANCELLED') throw new HttpError(409, 'cancelled', 'Ce plan a été annulé');
    if (!c.place) throw new HttpError(422, 'plan_blocked', 'Ce plan n’a pas encore de lieu : reformulez votre envie');
    const fixedTime = !!c.cultureEvent || (!!c.place.event && c.window?.start === c.place.event.startsAt);
    const intent: ParsedIntent = { ...c.intent, date: new Date(c.intent.date) };
    if (!fixedTime) moveIntent(intent, input, tz);
    return {
      plan,
      text: plan.intent,
      price: c.cultureEvent ? ((await prisma.cultureEvent.findUnique({ where: { id: c.cultureEvent.id }, select: { priceText: true } }))?.priceText ?? null) : null,
      fixedTime,
      endKnown: false,
      options: {
        intent,
        ignorePlanIds: [plan.id, ...(await replacedPlanIds(userId, plan))],
        ...(c.cultureEvent ? { cultureEventId: c.cultureEvent.id } : { forcePlaceId: c.place.placeId, forceEventId: c.place.event?.id ?? null }),
        adjustments: { issues: [], ...c.adjustments, arriveBy: undefined, leaveAfter: undefined },
      },
    };
  }
  if (input.cultureEventId) {
    const e = await prisma.cultureEvent.findFirst({ where: { id: input.cultureEventId, ...eventVisibility(now) }, select: { title: true, priceText: true, allDay: true, endDate: true } });
    if (!e) throw notFound('Événement');
    return { plan: null, text: `Organiser ma sortie : ${e.title}`, price: e.priceText, fixedTime: true, endKnown: !!e.endDate && !e.allDay, options: { cultureEventId: input.cultureEventId } };
  }
  const place = await prisma.place.findFirst({ where: { id: input.placeId, ...demoFilter() }, select: { id: true, name: true, city: true, category: true, venueEvents: input.eventId ? { where: { id: input.eventId } } : false } });
  if (!place) throw notFound('Lieu');
  const event = input.eventId ? (place.venueEvents as { title: string; startsAt: Date; endsAt: Date | null }[])?.[0] : null;
  if (input.eventId && !event) throw notFound('Événement');
  const a = ACTIVITY[place.category] ?? { label: 'sortie', minutes: 120 };
  if (!event && (!input.date || !input.startTime)) throw new HttpError(422, 'time_needed', 'Choisissez le jour et l’heure de votre sortie');
  const date = event ? startOfLocalDay(event.startsAt, tz) : fromLocalDateStr(input.date!, tz);
  const intent: ParsedIntent = {
    // Une séance ou un concert connu : son horaire fait foi, quel que soit le type de lieu.
    categories: event ? ['CONCERT_VENUE'] : [place.category],
    activityLabel: a.label,
    date,
    dateLabel: dayLabel(date, tz),
    dateExplicit: true,
    startTime: event ? fmtHm(event.startsAt, tz) : input.startTime!,
    timeExplicit: true,
    durationMinutes: a.minutes,
    withOthers: false,
    companionsLabel: null,
    city: place.city,
    keywords: [],
  };
  return { plan: null, text: `Sortie : ${event?.title ?? place.name}`, price: null, fixedTime: !!event, endKnown: !!event?.endsAt, options: { intent, forcePlaceId: place.id, forceEventId: input.eventId ?? null } };
}

function moveIntent(intent: ParsedIntent, input: OutingCheckInput, tz: string) {
  if (input.date) {
    intent.date = fromLocalDateStr(input.date, tz);
    intent.dateLabel = dayLabel(intent.date, tz);
  }
  if (input.startTime) intent.startTime = input.startTime;
}

/** Durées habituelles, relues dans le dernier plan vérifié : la personne ne les ressaisit pas. */
export async function usualDurations(userId: string, marginResetAt: Date | null = null): Promise<DoorSettings | null> {
  const plans = await prisma.plan.findMany({ where: { userId, status: { not: 'CANCELLED' } }, orderBy: { updatedAt: 'desc' }, take: 10, select: { content: true, updatedAt: true } });
  const from = plans.map((p) => ({ at: p.updatedAt, door: (p.content as unknown as PlanContent).adjustments?.door })).find((p) => p.door);
  if (!from?.door) return null;
  // Marge remise à zéro : celle d'une ancienne sortie ne revient pas par ce chemin.
  const last = marginResetAt && from.at < marginResetAt ? { ...from.door, comfortMinutes: undefined } : from.door;
  const keep = ['homeToStopMinutes', 'stopToHomeMinutes', 'settleMinutes', 'connectionMinutes', 'comfortMinutes'] as const;
  const found = keep.filter((k) => last[k] != null);
  return found.length ? Object.fromEntries(found.map((k) => [k, last[k]])) : null;
}

const OWN = ['tripBackMinutes', 'prepMinutes', 'departStopId', 'returnStopId', 'departLabel', 'returnLabel'] as const;
const MISSING_TEXT = {
  homeToStopMinutes: 'Combien de temps faut-il de chez vous à votre arrêt ?',
  stopToHomeMinutes: 'Combien de temps faut-il de votre arrêt à chez vous ?',
  tripBackMinutes: 'Combien de temps dure le retour ?',
  tripMinutes: 'Combien de temps dure le trajet, de porte à porte ?',
  leaveAt: 'À quelle heure pensez-vous sortir ?',
  homeStop: 'Quel est votre arrêt habituel ?',
} as const;
export type Question = { field: keyof typeof MISSING_TEXT; text: string; route: string | null };

/** Calcule et compare. `now` est injectable pour les scénarios de test. */
export async function checkOuting(userId: string, input: OutingCheckInput, now = new Date(), known?: FullProfile) {
  const profile = known ?? (await getFullProfile(userId));
  const tz = profile.timeZone;
  const s = await readSubject(userId, input, profile, now);
  const previous = s.options.adjustments;
  const personal = await personalMargin(userId);
  const usual = previous?.door ? null : await usualDurations(userId, personal?.marginResetAt);
  const margin = personal?.marginMinutes ?? null;
  const door: DoorSettings = { ...usual, ...(margin == null ? {} : { comfortMinutes: margin }), ...previous?.door, ...input.door };
  const marginApplied = margin != null && door.comfortMinutes === margin && input.door.comfortMinutes === undefined && previous?.door?.comfortMinutes === undefined;
  const prefs = profile.transportPrefs;
  const build = (d: DoorSettings, transport?: string) => {
    const adjustments: PlanAdjustments = { issues: [], ...previous, door: d, ...(transport ? { transport } : {}) };
    const options: BuildOptions = { ...s.options, now, onlyForced: true, adjustments };
    return buildPlan(userId, s.text, profile, options).then((content) => ({ content, options }));
  };

  const gone = new Set(previous?.unavailableTransport);
  const favourite = input.transport ?? previous?.transport;
  const wanted = favourite ? [favourite, ...prefs.filter((m) => m !== favourite)] : prefs.length ? prefs : ['public_transport'];
  // Sans préférence, les transports en commun sont essayés d'abord ; un trajet non calculé n'est jamais présenté comme un bus.
  const modes = wanted.filter((m) => !gone.has(m));
  const first = await Promise.all((modes.length ? modes : ['public_transport']).slice(0, 5).map(async (mode) => ({ mode, ...(await build(door, mode)) })));
  const sample = first[0].content;
  if (!sample.place) throw new HttpError(409, 'place_gone', sample.feasibilityReasons[0] ?? 'Ce lieu n’est plus disponible');
  const startAt = new Date(sample.window?.start ?? sample.timeline.find((t) => t.kind === 'activity')!.iso);
  if (startAt <= now) throw new HttpError(409, 'plan_expired', 'Cette sortie a déjà commencé ou est passée');

  const list: Built[] = [];
  const seen = new Set<string>();
  let noTransit: string | null = null;
  const add = (mode: string, content: PlanContent, options: BuildOptions, title = MODE_TITLE[mode] ?? 'Trajet') => {
    const calculated = content.travel?.method === 'calculated';
    if (mode === 'public_transport' && !calculated) {
      // Aucun horaire publié : on le dit, on n'invente pas de bus.
      noTransit = content.travel?.method === 'fixed_estimate' ? content.travel.reason : null;
      return;
    }
    if (!content.door) return;
    const key = JSON.stringify([calculated ? 'transit' : mode, content.door.segments.filter((x) => x.kind === 'ride').map((x) => [x.label, x.from]), content.door.leaveVenue]);
    if (seen.has(key)) return;
    seen.add(key);
    list.push(judge(mode, title, content, options));
  };
  for (const f of first) add(f.mode, f.content, f.options);
  // Rester plus longtemps, ou partir plus tôt : seulement avec un retour réellement publié, et autre que le premier.
  const transit = first.find((f) => f.mode === 'public_transport' && f.content.travel?.method === 'calculated');
  if (transit?.content.door?.latestExit) {
    const last = fmtHm(new Date(transit.content.door.latestExit), tz);
    const planned = new Date(transit.content.door.leaveVenue);
    if (new Date(transit.content.door.latestExit).getTime() - planned.getTime() >= 10 * 60_000) {
      const later = await build({ ...door, leaveAt: last }, 'public_transport');
      add('public_transport', later.content, later.options, `Rester jusqu’à ${pretty(last)}`);
    }
  }
  if (!list.length) {
    // Rien de calculable : une seule carte, « trajet à organiser », sans mode supposé.
    const any = first.find((f) => f.content.door);
    if (any) list.push(judge('other', 'Trajet à organiser vous-même', any.content, any.options));
  }
  const rank = { ok: 0, to_confirm: 1, refused: 2 };
  const order = (m: string) => (wanted.includes(m) ? wanted.indexOf(m) : wanted.length);
  const ranked = [...list].sort((a, b) => rank[a.verdict] - rank[b.verdict] || order(a.mode) - order(b.mode) || (b.door.marginMinutes ?? -1) - (a.door.marginMinutes ?? -1));
  const kept = ranked.slice(0, MAX_PROPOSALS);

  // Questions : seulement ce qui change le résultat d'une proposition montrée.
  const questions: Question[] = [];
  const ask = (field: Question['field'], route: string | null = null) => questions.push({ field, text: MISSING_TEXT[field], route });
  if (kept.some((p) => p.door.leaveStop && !p.door.leaveHome)) ask('homeToStopMinutes');
  if (kept.some((p) => p.door.backAtStop && !p.door.home)) ask('stopToHomeMinutes');
  if (kept.some((p) => !p.door.leaveStop && !p.door.leaveHome)) ask('tripMinutes');
  if (door.tripBackMinutes === null && kept.some((p) => !p.door.home && !p.door.backAtStop)) ask('tripBackMinutes');
  if (!door.leaveAt && !s.endKnown) ask('leaveAt');
  if (noTransit && !profile.sensitive.homeStopId && wanted.includes('public_transport')) ask('homeStop', '/profile/mobility');

  const access = (sample.findings ?? []).filter((f) => f.essential && f.state !== 'verified' && !['Retour', 'Heure limite de retour'].includes(f.topic));
  return {
    built: kept,
    subject: s,
    answer: {
      title: sample.place.event?.title ?? sample.place.name,
      place: { id: sample.place.placeId, name: sample.place.name, city: sample.place.city, accessLevel: sample.place.accessLevel, isDemo: sample.place.isDemo, virtualVenue: !!sample.place.virtualVenue },
      eventId: sample.place.event?.id ?? null,
      cultureEventId: sample.cultureEvent?.id ?? null,
      planId: s.plan?.id ?? null,
      planStatus: s.plan?.status ?? null,
      date: localDateStr(startAt, tz),
      startsAt: startAt.toISOString(),
      startTime: fmtHm(startAt, tz),
      fixedTime: s.fixedTime,
      timeZone: tz,
      /** Réglages appliqués. Une clé à null est inconnue ; 0 est une réponse. */
      settings: {
        leaveAt: door.leaveAt ?? null,
        homeToStopMinutes: door.homeToStopMinutes ?? null,
        stopToHomeMinutes: door.stopToHomeMinutes ?? null,
        tripMinutes: door.tripMinutes ?? null,
        settleMinutes: door.settleMinutes ?? null,
        connectionMinutes: door.connectionMinutes ?? null,
        comfortMinutes: door.comfortMinutes ?? null,
        arriveBy: door.arriveBy ?? null,
        // Propres à cette sortie : absentes quand la personne ne les a pas données.
        ...Object.fromEntries(OWN.filter((k) => door[k] !== undefined).map((k) => [k, door[k]])),
        returnBy: door.returnBy === undefined ? profile.sensitive.returnBy : door.returnBy,
        returnByFromProfile: door.returnBy === undefined && profile.sensitive.returnBy != null,
        /** Durées reprises de la dernière vérification gardée : à dire à l'écran. */
        reused: !!usual && Object.keys(usual).some((k) => !(k in input.door)),
        /** Marge personnelle acceptée après plusieurs bilans, appliquée ici. */
        marginApplied,
        defaultSettleMinutes: ARRIVAL_MARGIN_MIN,
        assumedLeaveAt: door.leaveAt ? null : fmtHm(new Date((kept[0]?.door ?? sample.door)!.leaveVenue), tz),
      },
      questions,
      proposals: kept.map(({ content: _c, options: _o, ...p }) => ({ ...p, door: doorInZone(p.door, tz) })),
      noTransit,
      headline: sample.headline ?? null,
      access: access.map((f) => ({ topic: f.topic, state: f.state, text: f.text, source: f.source, action: f.action })),
      note: 'Rien n’est enregistré ni réservé. Vos routines, vos soins et vos aides ne sont jamais déplacés.',
    },
  };

  function judge(mode: string, title: string, content: PlanContent, options: BuildOptions): Built {
    const d = content.door!;
    const issues: Issue[] = [];
    const earlier = (): Change | null => {
      if (!d.latestExit || new Date(d.latestExit) >= new Date(d.leaveVenue)) return null;
      const t = fmtHm(new Date(d.latestExit), tz);
      return { label: `Voir en sortant à ${pretty(t)}`, door: { ...door, leaveAt: t } };
    };
    const sentence = returnSentence(d, tz);
    if (d.state === 'late') issues.push({ about: 'return', level: 'blocking', text: sentence!, change: earlier() });
    if (d.state === 'short') issues.push({ about: 'return', level: 'warning', text: sentence!, change: earlier() ?? { label: `Voir avec ${d.marginMinutes} min de marge`, door: { ...door, comfortMinutes: d.marginMinutes! } } });
    const care = content.steps.filter((x) => (x.id === 'timing' || x.id === 'routines') && x.status === 'warning');
    for (const c of care) issues.push({ about: 'engagement', level: 'blocking', text: `${c.summary} Un soin, une aide ou un engagement fixe n’est jamais déplacé : choisissez une autre heure.`, change: null });
    if (content.feasibility === 'blocked') for (const r of content.feasibilityReasons.filter((r) => /indispensable non satisfait|plus disponible/.test(r))) issues.push({ about: 'access', level: 'blocking', text: r, change: null });
    const t = content.travel;
    if (t?.method === 'calculated' && !t.inbound && !t.lateInbound && !t.returnByRoad) issues.push({ about: 'return', level: 'blocking', text: t.inboundReason ?? 'Aucun retour trouvé dans les horaires publiés.', change: earlier() });
    if (d.arriveVenue && content.window && new Date(d.arriveVenue) > new Date(content.window.start)) issues.push({ about: 'arrival', level: 'blocking', text: 'Arrivée après le début.', change: null });
    if (d.leaveHome && new Date(d.leaveHome) <= now) issues.push({ about: 'departure', level: 'blocking', text: `Il faudrait déjà être parti·e (${pretty(fmtHm(new Date(d.leaveHome), tz))}).`, change: null });
    for (const f of content.findings ?? []) {
      if (f.topic === 'Accessibilité du trajet' && f.essential) issues.push({ about: 'access', level: f.state === 'obstacle' ? 'blocking' : 'missing', text: f.text, change: null });
      if (f.topic === 'Transport à réserver') issues.push({ about: 'transport', level: 'missing', text: f.text, change: null });
      if (f.topic === 'Près du trajet') issues.push({ about: 'access', level: 'warning', text: `Signalé près du trajet : ${f.text}`, change: null });
    }
    // Le besoin indispensable inconnu (une rampe, par exemple) reste « à confirmer » même si les horaires passent.
    const unknownNeed = content.headline != null || content.feasibility !== 'ready';
    const verdict = issues.some((x) => x.level === 'blocking') ? 'refused' : issues.length || unknownNeed || d.state === 'unknown' || !d.home ? 'to_confirm' : 'ok';
    const id = createHash('sha256').update(JSON.stringify([mode, content.place!.placeId, d.segments.map((x) => [x.kind, x.from, x.minutes]), d.leaveVenue, d.deadline])).digest('hex').slice(0, 12);
    return {
      id,
      title,
      mode,
      verdict,
      returnText: sentence,
      door: d,
      issues,
      toConfirm: [...new Set(content.feasibilityReasons)].filter((r) => r !== sentence && !issues.some((x) => x.text === r)),
      cost: { known: s.price ? `Entrée, tarif publié : ${s.price}` : null, missing: s.price ? 'Prix du trajet : non connu d’UNLIMITED.' : 'Prix de l’entrée et du trajet : non connus d’UNLIMITED.' },
      content,
      options,
    };
  }
}

const pretty = (t: string) => t.replace(':', ' h ');

/** Enregistre la proposition choisie dans un brouillon, à relire et à valider comme tout plan. */
export async function saveOuting(userId: string, input: z.infer<typeof outingSaveSchema>) {
  const { proposalId, ...check } = input;
  const { built, subject } = await checkOuting(userId, check);
  const p = built.find((x) => x.id === proposalId);
  if (!p) throw new HttpError(409, 'proposal_gone', 'Cette proposition a changé : relisez la vérification à jour');
  if (p.verdict === 'refused') throw new HttpError(422, 'proposal_refused', 'Cette proposition ne respecte pas une de vos contraintes', { reasons: p.issues.filter((i) => i.level === 'blocking').map((i) => i.text) });
  // Recalcul complet : le brouillon montre aussi ses alternatives.
  const content = await buildPlan(userId, subject.text, await getFullProfile(userId), { ...p.options, now: undefined, onlyForced: false });
  const data = { title: planTitle(content), date: new Date(content.window?.start ?? content.intent.date), content: content as unknown as Prisma.InputJsonValue };
  const plan = subject.plan;
  if (plan?.status === 'DRAFT') {
    const r = await prisma.plan.updateMany({ where: { id: plan.id, userId, status: 'DRAFT', updatedAt: plan.updatedAt }, data });
    if (!r.count) throw new HttpError(409, 'plan_changed', 'Le plan a été modifié entre-temps : rechargez-le');
    return prisma.plan.findUniqueOrThrow({ where: { id: plan.id } });
  }
  // Plan déjà validé : il ne change pas tant que ce brouillon n'est pas validé à son tour.
  const [, draft] = await prisma.$transaction([
    prisma.plan.deleteMany({ where: plan ? { userId, replacesId: plan.id, status: 'DRAFT' } : { id: { in: [] } } }),
    prisma.plan.create({ data: { userId, intent: subject.text, ...data, replacesId: plan?.id ?? null } }),
  ]);
  return draft;
}
