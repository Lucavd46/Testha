import type { Prisma } from '@prisma/client';
import { z } from 'zod';
import { nancyOnly } from '../../lib/catalogue';
import { prisma } from '../../lib/prisma';
import { addLocalDays, atLocalTime, fmtHm, fromLocalDateStr, localDateStr, LOCAL_DATE_RE } from '../../lib/tz';
import { eventVisibility } from '../events/routes';
import { euros, publishedCents } from '../ideas/budget';
import type { NeedCheck } from '../places/accessibility';
import { knownCities } from '../places/service';
import { getFullProfile, type FullProfile } from '../profile/service';
import { buildPlan, dayLabel, type PlaceOption } from './engine';
import { parseIntent, type ParsedIntent } from './intent';

/**
 * SEUIL, écrans 1 à 3 : une envie dite ou écrite → ce que l'app a compris → trois choix au plus.
 *
 *  - lecture seule : rien n'est enregistré, le texte n'est ni gardé ni envoyé à un service externe ;
 *  - ce que la personne n'a pas dit est marqué comme supposé, et se corrige ;
 *  - chaque choix montre d'abord son point le plus faible ; un besoin indispensable non satisfait écarte le lieu, même si l'obstacle est seulement déclaré ;
 *  - un lieu sans programme connu ce jour-là le dit. Aucune séance ni aucun concert n'est inventé.
 */
const hm = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'Heure attendue : HH:MM');
export const KINDS = {
  concert: { label: 'concert', text: 'concert' },
  show: { label: 'spectacle', text: 'théâtre' },
  cinema: { label: 'cinéma', text: 'cinéma' },
  restaurant: { label: 'restaurant', text: 'restaurant' },
  bar: { label: 'bar', text: 'bar' },
  museum: { label: 'musée', text: 'musée' },
} as const;
export type Kind = keyof typeof KINDS;
const kinds = Object.keys(KINDS) as [Kind, ...Kind[]];

export const outingIntentSchema = z
  .object({
    text: z.string().trim().min(3, 'Dites ou écrivez votre envie').max(500),
    /** Corrections faites sur l'écran « Voilà ce que j'ai compris ». Une clé absente garde ce qui a été compris ; null retire. */
    kind: z.enum(kinds).optional(),
    date: z.string().regex(LOCAL_DATE_RE).optional(),
    startTime: hm.optional(),
    returnBy: hm.nullable().optional(),
    budgetCents: z.number().int().min(100).max(200_000).nullable().optional(),
  })
  .strict();
export type OutingIntentInput = z.infer<typeof outingIntentSchema>;

const MAX_CHOICES = 3;
/** Regardés quand la personne n'a encore déclaré aucun besoin : la bêta s'adresse aux personnes à mobilité réduite. */
const DEFAULT_NEEDS: FullProfile['sensitive']['accessNeeds'] = ['step_free_entrance', 'accessible_toilet'];
const EVENT_TYPES: Record<string, string[]> = { concert: ['Concert', 'Musique'], spectacle: ['Théâtre', 'Spectacle'], festival: ['Festival'], cinéma: ['Projection'] };

export type Level = 'verified' | 'declared' | 'unknown' | 'unmet';
export interface Fact {
  label: string;
  level: Level;
  essential: boolean;
}
export interface Choice {
  key: string;
  placeId: string | null;
  cultureEventId: string | null;
  title: string;
  venue: string;
  address: string;
  isDemo: boolean;
  startTime: string;
  /** Horaire publié par une source, ou simplement demandé par la personne. */
  schedule: 'published' | 'asked';
  /** Lieu de spectacle sans programme connu ce jour-là : dit en clair. */
  warning: string | null;
  /** Le point le plus faible, toujours affiché en premier. */
  weakest: string;
  facts: Fact[];
  price: string;
  overBudget: boolean;
}

const level = (n: NeedCheck): Level => (n.result === 'unmet' ? 'unmet' : n.result === 'unknown' ? 'unknown' : n.status === 'VERIFIED' ? 'verified' : 'declared');
const WEAK: Record<Level, number> = { unmet: 0, unknown: 1, declared: 2, verified: 3 };

export function factsOf(needs: NeedCheck[]): Fact[] {
  return needs
    .map((n) => ({ label: n.label, level: level(n), essential: n.essential }))
    .sort((a, b) => WEAK[a.level] - WEAK[b.level] || Number(b.essential) - Number(a.essential));
}

export function weakestOf(facts: Fact[], venueKnown: boolean): string {
  if (!venueKnown) return 'Accessibilité de la salle inconnue : à demander avant de réserver.';
  const w = facts[0];
  if (!w) return 'Accessibilité inconnue.';
  const topic = w.label;
  switch (w.level) {
    case 'unmet':
      return `${topic} : non, d’après la source.`;
    case 'unknown':
      return `${topic} : inconnu, à vérifier.`;
    case 'declared':
      return `${topic} : déclaré, jamais vérifié sur place.`;
    default:
      return 'Vos besoins sont vérifiés pour ce lieu. Le trajet reste à vérifier.';
  }
}

const priceOf = (text: string | null, cap: number | null) => {
  // « 35 EUR (Adultes, plein tarif) » : un seul montant publié, donc comparable. Une fourchette ne l'est pas.
  const amounts = text?.match(/\d+(?:[.,]\d+)?(?= ?(?:€|eur))/gi) ?? [];
  const c = publishedCents(text) ?? (amounts.length === 1 ? Math.round(Number(amounts[0].replace(',', '.')) * 100) : null);
  const over = c != null && cap != null && c > cap;
  if (!text) return { price: 'Prix inconnu', over: false };
  return { price: `Prix publié : ${text.replace(/\bEUR\b/g, '€')}${over ? `, au-dessus de vos ${euros(cap!)}` : ''}`, over };
};

export async function understand(userId: string, input: OutingIntentInput, now = new Date(), known?: FullProfile) {
  const profile = known ?? (await getFullProfile(userId));
  const tz = profile.timeZone;
  const said = parseIntent(input.text, now, await knownCities(), tz);
  // Un type choisi à l'écran apporte ses durées et son heure habituelle, sans toucher au jour ni à l'heure déjà dits.
  const chosen = input.kind ? parseIntent(KINDS[input.kind].text, now, [], tz) : null;
  const date = input.date ? fromLocalDateStr(input.date, tz) : said.date;
  const base = chosen ?? said;
  const intent: ParsedIntent = {
    ...said,
    categories: base.categories,
    activityLabel: base.activityLabel,
    durationMinutes: chosen ? chosen.durationMinutes : said.durationMinutes,
    date,
    dateLabel: input.date ? dayLabel(date, tz) : said.dateLabel,
    startTime: input.startTime ?? (said.timeExplicit ? said.startTime : base.startTime),
    // Le catalogue de la bêta : Nancy seule. Dit à l'écran, jamais remplacé en silence.
    city: nancyOnly() ? 'Nancy' : (said.city ?? profile.city ?? null),
  };
  const limit = input.returnBy === undefined ? (said.returnBy ?? profile.sensitive.returnBy ?? null) : input.returnBy;
  if (limit) intent.returnBy = limit;
  else delete intent.returnBy;
  const budgetCents = input.budgetCents === undefined ? (said.budgetCents ?? null) : input.budgetCents;

  const understood = {
    activity: base.categories.length ? base.activityLabel : null,
    date: localDateStr(date, tz),
    dateLabel: intent.dateLabel,
    startTime: intent.startTime,
    companions: said.companionsLabel,
    city: intent.city,
    returnBy: limit,
    budgetCents,
    /** Ce que la personne n'a pas dit : montré comme supposé. */
    assumed: [
      ...(input.date || said.dateExplicit ? [] : ['date']),
      ...(input.startTime || said.timeExplicit ? [] : ['startTime']),
      ...(input.returnBy === undefined && !said.returnBy && limit ? ['returnBy'] : []),
    ],
  };
  const declared = profile.sensitive.accessNeeds.length > 0 || profile.sensitive.minDoorWidthCm != null || profile.sensitive.maxStepCm != null;
  const answer = (choices: Choice[], message: string | null, later: Later[] = []) => ({
    understood,
    kinds: kinds.map((id) => ({ id, label: KINDS[id].label })),
    choices,
    later,
    message,
    needsDeclared: declared,
    note: 'Rien n’est réservé ni enregistré.',
  });
  if (!base.categories.length) return answer([], 'Je n’ai pas reconnu le type de sortie. Choisissez-en un.');
  if (date < addLocalDays(now, -1, tz) || atLocalTime(date, intent.startTime, tz) <= now) return answer([], 'Cette heure est déjà passée. Changez le jour ou l’heure.');

  const lens: FullProfile = declared ? profile : { ...profile, sensitive: { ...profile.sensitive, accessNeeds: DEFAULT_NEEDS } };
  const types = EVENT_TYPES[base.activityLabel] ?? [];
  const choices: Choice[] = [];

  const from = date > now ? date : now;
  const events = types.length
    ? await prisma.cultureEvent.findMany({ where: { ...onDay(from, atLocalTime(addLocalDays(date, 1, tz), '05:00', tz), types, now), ...inCity(intent.city) }, orderBy: [{ startDate: 'asc' }, { title: 'asc' }], take: 12 })
    : [];
  const seen = new Set<string>();
  for (const e of events) {
    if (choices.length === MAX_CHOICES) break;
    const same = `${e.title}|${e.venueName}|${e.startDate.toISOString()}`;
    if (seen.has(same)) continue;
    seen.add(same);
    const place = (await buildPlan(userId, input.text, lens, { now, cultureEventId: e.id, onlyForced: true })).place;
    if (!place?.compatible || place.accessLevel === 'not_accessible') continue;
    const facts = place.virtualVenue ? [] : factsOf(place.needs);
    const cost = priceOf(e.priceText, budgetCents);
    choices.push({
      key: `event:${e.id}`, placeId: place.virtualVenue ? null : place.placeId, cultureEventId: e.id, title: e.title, venue: place.name, address: place.address, isDemo: e.isDemo,
      startTime: fmtHm(e.startDate, tz), schedule: 'published', warning: null, weakest: weakestOf(facts, !place.virtualVenue), facts, price: cost.price, overBudget: cost.over,
    });
  }
  if (choices.length < MAX_CHOICES) {
    const plan = await buildPlan(userId, input.text, lens, { now, intent });
    const places = [plan.place, ...plan.alternatives].filter((p): p is PlaceOption => !!p);
    for (const p of places) {
      if (choices.length === MAX_CHOICES) break;
      if (!p.compatible || p.accessLevel === 'not_accessible' || choices.some((c) => c.placeId === p.placeId)) continue;
      const facts = factsOf(p.needs);
      choices.push({
        key: `place:${p.placeId}`, placeId: p.placeId, cultureEventId: null, title: p.name, venue: p.name, address: p.address, isDemo: p.isDemo,
        startTime: intent.startTime, schedule: 'asked', warning: types.length ? 'Aucun programme connu ici ce jour-là : vérifiez avant de réserver.' : null, weakest: weakestOf(facts, true), facts, price: 'Prix inconnu', overBudget: false,
      });
    }
  }
  // Dans le budget d'abord, sans jamais cacher le reste. L'ordre est stable : événement publié, puis lieu.
  choices.sort((a, b) => Number(a.overBudget) - Number(b.overBudget));
  // Rien de publié ce jour-là : les prochaines dates connues, plutôt qu'un programme supposé.
  const later = types.length && !choices.some((c) => c.cultureEventId) ? await nextDates(intent.city, types, now, tz) : [];
  return answer(choices, choices.length ? null : `Aucun lieu connu ne convient pour « ${base.activityLabel} »${intent.city ? ` à ${intent.city}` : ''}.`, later);
}

interface Later { cultureEventId: string; title: string; venue: string; date: string; dateLabel: string; startTime: string }

const inCity = (city: string | null): Prisma.CultureEventWhereInput => (city ? { city: { equals: city, mode: 'insensitive' } } : {});
/** Horaire publié seulement : un événement « toute la journée » n'a pas d'heure de début à annoncer. */
const onDay = (from: Date, to: Date, types: string[], now: Date): Prisma.CultureEventWhereInput => ({ AND: [eventVisibility(now), { allDay: false, startDate: { gt: from, lt: to }, types: { hasSome: types } }, { NOT: { types: { hasSome: ['Atelier', 'Jeune public'] } } }] });

async function nextDates(city: string | null, types: string[], now: Date, tz: string): Promise<Later[]> {
  const rows = await prisma.cultureEvent.findMany({ where: { ...onDay(now, addLocalDays(now, 45, tz), types, now), ...inCity(city) }, orderBy: [{ startDate: 'asc' }, { title: 'asc' }], take: MAX_CHOICES });
  return rows.map((e) => ({ cultureEventId: e.id, title: e.title, venue: e.venueName ?? 'Lieu non communiqué', date: localDateStr(e.startDate, tz), dateLabel: dayLabel(e.startDate, tz), startTime: fmtHm(e.startDate, tz) }));
}
