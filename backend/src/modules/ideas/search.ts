import type { PlaceCategory } from '@prisma/client';
import { z } from 'zod';
import { config } from '../../config';
import { HttpError } from '../../lib/errors';
import { prisma } from '../../lib/prisma';
import { addLocalDays, atLocalTime, fmtDayFr, fmtHm, isoInZone, localDateStr, localWeekday, startOfLocalDay } from '../../lib/tz';
import { isImmovable } from '../calendar/conflicts';
import { loadSlots } from '../calendar/routes';
import { eventVisibility } from '../events/routes';
import { INTEREST_TO_CATEGORY, INTEREST_TO_GENRES } from '../home/routes';
import { helperCovers, loadHelpers } from '../life/agenda';
import { OUTING_COMPANIONS } from '../life/organize';
import { findStop } from '../move/transit';
import { usesWheelchair } from '../places/accessibility';
import { searchPlaces } from '../places/service';
import { afterStart, type DoorSettings } from '../planner/doorToDoor';
import { ARRIVAL_MARGIN_MIN, DEFAULT_TRAVEL_MIN } from '../planner/engine';
import { ACTIVITY, checkOuting, type OutingCheckInput, type Proposal } from '../planner/outingCheck';
import { getFullProfile, type FullProfile } from '../profile/service';
import { budgetOf, cents, costsSchema, euros, publishedCents, type BudgetView } from './budget';
import { openingAt, type Opening } from './hours';
import { readNotes } from './notes';

/**
 * « J'ai du temps maintenant » et « Ce week-end » : au plus trois sorties qui tiennent dans la journée.
 *
 *  - chaque idée est un vrai calcul porte à porte (planner/outingCheck.ts), pas une estimation à part ;
 *  - une idée est « faisable » ou « à vérifier » ; tout ce qui bloque est écarté et compté, filtre par filtre ;
 *  - aucun filtre n'est assoupli seul, et l'accessibilité ne s'assouplit jamais depuis ici ;
 *  - les données fictives sont dans une liste à part, demandée explicitement.
 */
export const hm = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'Heure attendue : HH:MM');
export const FILTERS = ['access', 'engagement', 'closed', 'time', 'departure', 'return', 'trip', 'budget', 'dismissed'] as const;
export type Filter = (typeof FILTERS)[number];
export const ideasSchema = z
  .object({
    window: z.enum(['now', 'weekend']),
    dataset: z.enum(['real', 'demo']).default('real'),
    /** Départ choisi à la main : heure du jour et arrêt. Aucune position n'est lue. */
    departAt: hm.nullable().optional(),
    departStopId: z.string().min(1).max(40).nullable().optional(),
    /** Heure limite de retour, pour cette recherche seulement. */
    returnBy: hm.nullable().optional(),
    budgetCents: cents.nullable().optional(),
    maxTripMinutes: z.number().int().min(5).max(240).nullable().optional(),
    withCompanion: z.boolean().optional(),
    costs: costsSchema.omit({ ticket: true }).optional(),
    includeDismissed: z.boolean().default(false),
  })
  .strict();
export type IdeasInput = z.input<typeof ideasSchema>;

export interface Idea {
  key: string;
  kind: 'place' | 'event' | 'culture';
  placeId: string | null;
  eventId: string | null;
  cultureEventId: string | null;
  title: string;
  venue: string;
  city: string;
  lat: number | null;
  lon: number | null;
  isDemo: boolean;
  favorite: boolean;
  accessLevel: string;
  date: string;
  startTime: string;
  startsAt: string;
  /** Heures chez soi ; null si le temps jusqu'à l'arrêt est inconnu : l'heure à l'arrêt est alors donnée. */
  leaveHome: string | null;
  leaveStop: string | null;
  backAtStop: string | null;
  home: string | null;
  tripMinutes: number | null;
  transport: string;
  verdict: 'ok' | 'to_confirm';
  /** Pourquoi elle convient, avec des faits seulement. */
  reasons: string[];
  toCheck: string[];
  returnText: string | null;
  opening: { state: Opening['state']; text: string };
  budget: BudgetView;
  dismissed: boolean;
}
interface Block {
  filter: Filter;
  text: string;
  /** Réglage qui suffirait pour ce filtre, si la personne le choisit. */
  budgetCents?: number;
  maxTripMinutes?: number;
  returnBy?: string;
}
export interface Candidate {
  key: string;
  kind: Idea['kind'];
  id: string;
  placeId: string | null;
  title: string;
  venue: string;
  city: string;
  lat: number | null;
  lon: number | null;
  isDemo: boolean;
  favorite: boolean;
  liked: boolean;
  category: PlaceCategory;
  priceText: string | null;
  openingHours: string | null;
  /** Événement : début et fin connus. Lieu : null, l'heure est choisie par la recherche. */
  startsAt: Date | null;
  endsAt: Date | null;
}

const MAX_IDEAS = 3;
const MAX_EVENTS = 8;
const MAX_PLACES = 8;
const MIN_STAY = 45;
const OUTINGS: PlaceCategory[] = ['MUSEUM', 'CINEMA', 'RESTAURANT', 'BAR', 'SPORT', 'SHOP'];
/** Heure proposée le week-end, par type de lieu ; affichée et modifiable ensuite. */
const USUAL_TIME: Partial<Record<PlaceCategory, string>> = { MUSEUM: '14:30', CINEMA: '17:00', RESTAURANT: '12:30', BAR: '18:00', SPORT: '15:00', SHOP: '15:00' };
const MIN = 60_000;
const add = (d: Date, m: number) => new Date(d.getTime() + m * MIN);
export const pretty = (d: Date, tz: string) => fmtHm(d, tz).replace(':', ' h ');
export const norm = (s: string) => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-z0-9]+/g, ' ').trim();

export async function searchIdeas(userId: string, raw: IdeasInput, now = new Date(), known?: FullProfile) {
  const input = ideasSchema.parse(raw);
  const saved = known ?? (await getFullProfile(userId));
  const tz = saved.timeZone;
  if (!saved.city) throw new HttpError(422, 'city_needed', 'Indiquez votre ville pour trouver des idées près de vous');
  if (input.departStopId && !findStop(input.departStopId)) throw new HttpError(422, 'stop_unknown', 'Cet arrêt n’est plus connu : choisissez-en un autre');
  // Départ et heure limite choisis à la main : pour cette recherche, rien n'est écrit dans le profil.
  const profile: FullProfile = {
    ...saved,
    sensitive: { ...saved.sensitive, ...(input.departStopId ? { homeStopId: input.departStopId } : {}), ...(input.returnBy !== undefined ? { returnBy: input.returnBy } : {}) },
  };
  const { settings, notes } = await readNotes(userId);
  const cap = input.budgetCents !== undefined ? input.budgetCents : settings.budgetCents;
  const maxTrip = input.maxTripMinutes !== undefined ? input.maxTripMinutes : settings.maxTripMinutes;
  const withCompanion = input.withCompanion ?? profile.sensitive.needsCompanion;
  const usual = { ...settings.costs, ...input.costs };

  // ── Fenêtre ──
  const today = startOfLocalDay(now, tz);
  let from = now;
  let to: Date;
  if (input.window === 'now') {
    if (input.departAt) {
      from = atLocalTime(today, input.departAt, tz);
      if (from < add(now, -5)) throw new HttpError(422, 'departure_passed', 'Cette heure de départ est déjà passée');
      if (from < now) from = now;
    }
    to = atLocalTime(addLocalDays(today, 1, tz), '04:00', tz);
  } else {
    const wd = localWeekday(now, tz);
    const saturday = addLocalDays(today, wd === 0 ? -1 : 6 - wd, tz);
    from = saturday > now ? saturday : now;
    to = atLocalTime(addLocalDays(saturday, 2, tz), '04:00', tz);
  }
  const { slots } = await loadSlots(userId, from, to);
  const fixed = slots.filter((s) => isImmovable(s) || !s.virtual).sort((a, b) => +a.startAt - +b.startAt);
  // Un engagement en cours : on part de sa fin.
  if (input.window === 'now') for (const s of fixed) if (s.startAt <= from && s.endAt > from) from = s.endAt;
  const next = input.window === 'now' ? (fixed.find((s) => s.startAt > from) ?? null) : null;

  const candidates = await gatherCandidates({ userId, saved, dataset: input.dataset, from, to, now });
  const favoriteHelpers = withCompanion ? (await loadHelpers(userId)).filter((h) => OUTING_COMPANIONS.has(h.role)) : [];

  // ── Calcul ──
  const judged: { c: Candidate; idea: Idea | null; blocks: Block[]; rank: number[] }[] = [];
  for (let i = 0; i < candidates.length; i += 4) judged.push(...(await Promise.all(candidates.slice(i, i + 4).map(judge))));

  const order = (a: number[], b: number[]) => a.map((x, i) => x - b[i]).find((d) => d !== 0) ?? 0;
  const free = judged.filter((j) => j.idea && !j.blocks.length).sort((a, b) => order(a.rank, b.rank) || a.idea!.startsAt.localeCompare(b.idea!.startsAt) || a.c.title.localeCompare(b.c.title));
  const seen = new Set<string>();
  const ideas = free
    .filter((j) => {
      // Un même lieu, ou la même séance venue de deux sources, ne compte qu'une fois.
      const keys = [`${norm(j.c.title)}|${j.idea!.date}`, `${norm(j.c.venue)}|${norm(j.c.city)}`];
      if (keys.some((k) => seen.has(k))) return false;
      keys.forEach((k) => seen.add(k));
      return true;
    })
    .slice(0, MAX_IDEAS)
    .map((j) => j.idea!);
  const out = judged.filter((j) => j.blocks.length);

  return {
    window: { kind: input.window, from: from.toISOString(), to: (next?.startAt ?? to).toISOString() },
    timeZone: tz,
    city: saved.city,
    dataset: input.dataset,
    /** Proposer la liste d'exemples fictifs, à part. */
    demoAvailable: config.SHOW_DEMO_DATA,
    until: next ? { title: next.title, at: isoInZone(next.startAt.toISOString(), tz) } : null,
    departStop: findStop(profile.sensitive.homeStopId)?.stop.name ?? null,
    applied: { budgetCents: cap, reserveCents: settings.reserveCents, maxTripMinutes: maxTrip, withCompanion, returnBy: profile.sensitive.returnBy, costs: usual },
    ideas,
    considered: judged.length,
    excluded: out.slice(0, 12).map((j) => ({ key: j.c.key, title: j.c.title, venue: j.c.venue, isDemo: j.c.isDemo, reasons: j.blocks.map((b) => ({ filter: b.filter, text: b.text })) })),
    blockers: blockers(),
    note: 'Rien n’est réservé ni ajouté à votre planning. Les horaires et les prix viennent des sources citées ou de vous.',
  };

  /** Ce que chaque filtre écarte, et ce que la personne peut choisir de changer. */
  function blockers() {
    return FILTERS.map((filter) => {
      const hit = out.filter((j) => j.blocks.some((b) => b.filter === filter));
      if (!hit.length) return null;
      const only = hit.filter((j) => new Set(j.blocks.map((b) => b.filter)).size === 1);
      // Aucune idée bloquée par ce seul filtre : le changement est proposé quand même, `aloneCount: 0` dit qu'il ne suffira pas.
      const alone = (only.length ? only : hit).flatMap((j) => j.blocks.filter((b) => b.filter === filter));
      const least = (k: 'budgetCents' | 'maxTripMinutes') => {
        const list = alone.map((b) => b[k]).filter((x): x is number => x != null);
        return list.length ? Math.min(...list) : null;
      };
      let relax: { label: string; change: Partial<IdeasInput> } | null = null;
      const budget = filter === 'budget' ? least('budgetCents') : null;
      const trip = filter === 'trip' ? least('maxTripMinutes') : null;
      const back = filter === 'return' && !next ? alone.map((b) => b.returnBy).filter((x): x is string => !!x).sort((a, b) => (a < '12:00' ? 1 : 0) - (b < '12:00' ? 1 : 0) || a.localeCompare(b))[0] : null;
      if (budget != null) relax = { label: `Monter le budget à ${euros(budget)}`, change: { budgetCents: budget } };
      if (trip != null) relax = { label: `Accepter ${trip} min de trajet`, change: { maxTripMinutes: trip } };
      if (back) relax = { label: `Rentrer jusqu’à ${back.replace(':', ' h ')} cette fois`, change: { returnBy: back } };
      if (filter === 'dismissed' && alone.length) relax = { label: 'Revoir les idées écartées', change: { includeDismissed: true } };
      return { filter, label: FILTER_LABEL[filter], count: hit.length, aloneCount: only.length, relax, fixedText: FIXED[filter] ?? null };
    }).filter((x) => x !== null);
  }

  async function judge(c: Candidate): Promise<{ c: Candidate; idea: Idea | null; blocks: Block[]; rank: number[] }> {
    const none = (filter: Filter, text: string) => ({ c, idea: null, blocks: [{ filter, text }], rank: [] });
    const note = notes.get(c.key);
    if (note?.dismissed && !input.includeDismissed) return none('dismissed', 'Vous avez écarté cette idée.');
    if (c.kind !== 'place') return one(null);
    const settle = ARRIVAL_MARGIN_MIN;
    if (input.window === 'now') {
      const quarter = 15 * MIN;
      const earliest = add(from, (profile.sensitive.prepTimeMinutes ?? 30) + Math.min(maxTrip ?? DEFAULT_TRAVEL_MIN, DEFAULT_TRAVEL_MIN) + settle);
      return one(new Date(Math.ceil(earliest.getTime() / quarter) * quarter));
    }
    // Samedi puis dimanche, à l'heure habituelle du type de lieu : le premier jour qui convient.
    let first: Awaited<ReturnType<typeof one>> | null = null;
    for (const day of [startOfLocalDay(from, tz), addLocalDays(startOfLocalDay(from, tz), 1, tz)]) {
      const at = atLocalTime(day, USUAL_TIME[c.category] ?? '15:00', tz);
      if (at <= now || at >= to) continue;
      const r = await one(at);
      if (!r.blocks.length) return r;
      first ??= r;
    }
    return first ?? none('time', 'Plus de créneau à l’heure habituelle ce week-end.');

    async function one(at: Date | null) {
      const start = at ?? c.startsAt!;
      if (at && next && at >= next.startAt) return none('engagement', `Pas assez de temps avant « ${next.title} », à ${pretty(next.startAt, tz)}.`);
      const door: DoorSettings = {};
      const deadline = (s: Date) => (profile.sensitive.returnBy ? afterStart(profile.sensitive.returnBy, s, tz) : null);
      const bound = (s: Date) => {
        const d = deadline(s);
        // Rentrer avant le prochain engagement, ou avant l'heure limite si elle vient plus tôt.
        if (next && next.startAt > s && (!d || next.startAt < d)) door.returnBy = fmtHm(next.startAt, tz);
      };
      bound(start);
      const base: Partial<OutingCheckInput> = c.kind === 'culture' ? { cultureEventId: c.id } : c.kind === 'event' ? { placeId: c.placeId!, eventId: c.id } : { placeId: c.id, date: localDateStr(start, tz), startTime: fmtHm(start, tz) };
      const run = (d: DoorSettings) => checkOuting(userId, { ...base, door: d } as OutingCheckInput, now > from ? now : from, profile);
      let r: Awaited<ReturnType<typeof run>>;
      try {
        r = await run(door);
      } catch (e) {
        if (e instanceof HttpError && ['plan_expired', 'not_found', 'place_gone'].includes(e.code)) return none('time', 'Déjà commencé, passé ou retiré de la source.');
        throw e;
      }
      const startsAt = new Date(r.answer.startsAt);
      if (startsAt < from || startsAt >= to) return none('time', `Le ${fmtDayFr(startsAt, tz)} à ${pretty(startsAt, tz)} : hors du temps choisi.`);
      if (next && startsAt >= next.startAt) return none('engagement', `Commence à ${pretty(startsAt, tz)}, après « ${next.title} ».`);
      let p = pick(r.built);
      // Lieu sans horaire imposé : une visite plus courte plutôt qu'un refus, si elle reste utile. L'heure de sortie est affichée.
      if (c.kind === 'place' && p?.verdict === 'refused') {
        const shorter = p.issues.find((i) => i.level === 'blocking' && i.about === 'return' && i.change)?.change?.door.leaveAt;
        if (shorter && (+afterStart(shorter, startsAt, tz) - +startsAt) / MIN >= MIN_STAY) {
          r = await run({ ...door, leaveAt: shorter });
          p = pick(r.built) ?? p;
        }
      }
      if (!p) return none('return', 'Aucun trajet ni retour calculable.');
      return build(p, r.answer, startsAt);
    }

    function pick(list: Proposal[]): Proposal | undefined {
      return list.find((p) => p.verdict !== 'refused' && (maxTrip == null || (tripOf(p) ?? 0) <= maxTrip)) ?? list[0];
    }

    function build(p: Proposal, a: Awaited<ReturnType<typeof checkOuting>>['answer'], startsAt: Date) {
      const blocks: Block[] = [];
      const block = (b: Block) => blocks.push(b);
      const d = p.door;
      const toCheck: string[] = [];
      for (const i of p.issues) {
        if (i.level !== 'blocking') toCheck.push(i.text);
        else if (i.about === 'return') {
          // Au-delà d'un engagement, rentrer plus tard n'est pas un choix proposé.
          const known = d.home ?? d.backAtStop;
          const later = known && !next && profile.sensitive.returnBy ? fmtHm(new Date(Math.ceil(new Date(known).getTime() / (5 * MIN)) * 5 * MIN), tz) : undefined;
          block({ filter: next ? 'engagement' : 'return', text: next ? `${i.text} « ${next.title} » commence à ${pretty(next.startAt, tz)}.` : i.text, returnBy: later });
        } else block({ filter: i.about === 'access' ? 'access' : i.about === 'engagement' ? 'engagement' : i.about === 'departure' ? 'departure' : 'time', text: i.text });
      }
      if (a.place.accessLevel === 'not_accessible' && usesWheelchair(profile.mobilityModes) && !blocks.some((b) => b.filter === 'access')) block({ filter: 'access', text: 'Non accessible en fauteuil selon les informations connues.' });
      toCheck.push(...p.toConfirm);

      const trip = tripOf(p);
      if (maxTrip != null && trip != null && trip > maxTrip) block({ filter: 'trip', text: `${trip} min de trajet à l’aller, pour ${maxTrip} acceptées.`, maxTripMinutes: Math.ceil(trip / 5) * 5 });
      if (trip == null) toCheck.push('Durée du trajet inconnue.');

      // Un événement a son propre horaire : l'ouverture habituelle du lieu ne dit rien de lui.
      const arrive = new Date(Math.max(d.arriveVenue ? +new Date(d.arriveVenue) : 0, +add(startsAt, -ARRIVAL_MARGIN_MIN)));
      const o: Opening = c.kind === 'place' ? openingAt(c.openingHours, startsAt, new Date(d.leaveVenue), tz)
        : c.endsAt && c.kind === 'culture' && c.endsAt <= arrive ? { state: 'closed', until: c.endsAt } : { state: 'open', until: null };
      const opening = {
        state: o.state,
        text: c.kind !== 'place' ? 'Horaire publié par l’organisateur, à revérifier avant de partir.'
          : o.state === 'open' ? (o.until ? `Ouvert jusqu’à ${pretty(o.until, tz)}, selon la source.` : 'Ouvert en continu, selon la source.')
            : o.state === 'closes_during' ? `Ferme à ${pretty(o.until!, tz)}, avant la fin prévue.`
              : o.state === 'closed' ? 'Fermé à l’heure d’arrivée, selon la source.' : 'Horaires d’ouverture inconnus : à vérifier.',
      };
      if (o.state === 'closed') block({ filter: 'closed', text: c.kind === 'place' ? opening.text : 'Terminé avant votre arrivée.' });
      if (o.state === 'unknown' || o.state === 'closes_during') toCheck.push(opening.text);

      const budget = budgetOf({ capCents: cap, reserveCents: settings.reserveCents, withCompanion, own: note?.costs, usual, ticketPublished: publishedCents(c.priceText) });
      if (budget.state === 'over') block({ filter: 'budget', text: `Budget : ${budget.text}`, budgetCents: budget.knownCents });
      if (budget.state === 'incomplete') toCheck.push(c.priceText && budget.lines[0].cents == null ? `${budget.text} Tarif publié : ${c.priceText}` : budget.text);

      const reasons: string[] = [];
      let helper = 0;
      if (withCompanion) {
        const span = { startAt: new Date(d.leaveHome ?? d.arriveVenue ?? startsAt), endAt: new Date(d.home ?? d.leaveVenue) };
        const states = favoriteHelpers.map((h) => [h.name, helperCovers(h, span, tz)] as const);
        const ok = states.find(([, s]) => s === 'ok');
        if (ok) reasons.push(`${ok[0]} est disponible d’après ses horaires déclarés. À demander, rien n’est envoyé.`);
        else {
          helper = 1;
          toCheck.push(states.length && states.every(([, s]) => s !== 'unknown') ? 'Aucune aide déclarée n’est disponible à ce moment.' : 'Accompagnement à confirmer : disponibilités inconnues.');
        }
      }
      const prep = profile.sensitive.prepTimeMinutes ?? 30;
      const leave = d.leaveHome ?? d.leaveStop;
      if (leave && +new Date(leave) - prep * MIN < +from && !blocks.some((b) => b.filter === 'departure')) toCheck.push(`Départ à ${pretty(new Date(leave), tz)} : moins que vos ${prep} min de préparation.`);
      if (c.favorite) reasons.push('Dans vos favoris.');
      else if (c.liked) reasons.push('Correspond à vos centres d’intérêt.');
      if (p.returnText && d.state === 'ok') reasons.push(p.returnText);
      if (next) reasons.push(`Avant « ${next.title} », à ${pretty(next.startAt, tz)}.`);

      const checks = [...new Set(toCheck)];
      const verdict = p.verdict === 'ok' && !checks.length ? 'ok' : 'to_confirm';
      const local = (x: string | null) => x && isoInZone(x, tz);
      const idea: Idea = {
        key: c.key, kind: c.kind, placeId: c.placeId, eventId: c.kind === 'event' ? c.id : null, cultureEventId: c.kind === 'culture' ? c.id : null,
        title: c.title, venue: c.venue, city: c.city, lat: c.lat, lon: c.lon, isDemo: c.isDemo || a.place.isDemo, favorite: c.favorite, accessLevel: a.place.accessLevel,
        date: a.date, startTime: a.startTime, startsAt: isoInZone(startsAt.toISOString(), tz), leaveHome: local(d.leaveHome), leaveStop: local(d.leaveStop), backAtStop: local(d.backAtStop), home: local(d.home), tripMinutes: trip, transport: p.title,
        verdict, reasons, toCheck: checks, returnText: p.returnText, opening, budget, dismissed: !!note?.dismissed,
      };
      const rank = [
        verdict === 'ok' ? 0 : 1,
        // Retour connu avant retour à organiser, puis prix, horaires, aide : ce qui manque fait reculer.
        d.home || d.backAtStop ? 0 : 1,
        d.state === 'short' ? 1 : 0,
        helper,
        o.state === 'closes_during' ? 2 : o.state === 'unknown' ? 1 : 0,
        budget.state === 'incomplete' ? 1 : 0,
        c.favorite ? 0 : 1,
        c.liked ? 0 : 1,
        trip ?? 999,
      ];
      // Un lieu fictif ne peut pas se glisser dans la liste réelle, même lié à un événement réel.
      if (input.dataset === 'real' && idea.isDemo) return none('time', 'Donnée fictive.');
      return { c, idea, blocks, rank };
    }
  }
}

/** Lieux et événements de la ville, favoris et centres d'intérêt d'abord. Une source ou une séance en double ne compte qu'une fois. */
export async function gatherCandidates({ userId, saved, dataset, from, to, now }: { userId: string; saved: FullProfile; dataset: 'real' | 'demo'; from: Date; to: Date; now: Date }): Promise<Candidate[]> {
  const tz = saved.timeZone;
  const demo = dataset === 'demo';
  if (demo && !config.SHOW_DEMO_DATA) return [];
  const city = saved.city!;
  const liked = new Set(saved.interests.flatMap((i) => INTEREST_TO_CATEGORY[i.toLowerCase()] ?? []));
  const genres = new Set(saved.interests.flatMap((i) => INTEREST_TO_GENRES[i.toLowerCase()] ?? []));
  const kinds = liked.size ? OUTINGS.filter((c) => liked.has(c)) : OUTINGS;
  const inCity = { equals: city, mode: 'insensitive' as const };
  const [culture, venue, places, favPlaces, favEvents] = await Promise.all([
    prisma.cultureEvent.findMany({
      where: { AND: [eventVisibility(now), { isDemo: demo, city: inCity, startDate: { lt: to } }, { OR: [{ startDate: { gte: startOfLocalDay(from, tz) } }, { endDate: { gte: from } }] }] },
      orderBy: { startDate: 'asc' }, take: 60, include: { place: { select: { openingHours: true, category: true } } },
    }),
    prisma.venueEvent.findMany({ where: { isDemo: demo, startsAt: { gte: from, lt: to }, place: { isDemo: demo, city: inCity } }, orderBy: { startsAt: 'asc' }, take: 40, include: { place: true } }),
    searchPlaces({ city, categories: kinds.length ? kinds : OUTINGS, dataset, limit: 24 }, saved.sensitive),
    prisma.favorite.findMany({ where: { userId, place: { isDemo: demo, city: inCity } }, include: { place: true } }),
    prisma.eventFavorite.findMany({ where: { userId }, select: { eventId: true } }),
  ]);
  const fav = new Set(favPlaces.map((f) => f.placeId));
  const favEvent = new Set(favEvents.map((f) => f.eventId));
  const events: Candidate[] = [
    ...culture.map((e): Candidate => ({
      key: `culture:${e.id}`, kind: 'culture', id: e.id, placeId: e.placeId, title: e.title, venue: e.venueName ?? e.city ?? city, city: e.city ?? city, lat: e.lat, lon: e.lon, isDemo: e.isDemo,
      favorite: favEvent.has(e.id), liked: e.types.some((t) => genres.has(t)), category: e.place?.category ?? 'CONCERT_VENUE', priceText: e.priceText, openingHours: null, startsAt: e.startDate, endsAt: e.endDate,
    })),
    ...venue.map((e): Candidate => ({
      key: `event:${e.id}`, kind: 'event', id: e.id, placeId: e.placeId, title: e.title, venue: e.place.name, city: e.place.city, lat: e.place.latitude, lon: e.place.longitude, isDemo: e.isDemo,
      favorite: fav.has(e.placeId), liked: liked.has(e.place.category), category: e.place.category, priceText: null, openingHours: null, startsAt: e.startsAt, endsAt: e.endsAt,
    })),
  ].sort((a, b) => Number(b.favorite) - Number(a.favorite) || Number(b.liked) - Number(a.liked) || +a.startsAt! - +b.startsAt!);
  const hours = new Map((await prisma.place.findMany({ where: { id: { in: places.items.map((p) => p.id) } }, select: { id: true, openingHours: true } })).map((p) => [p.id, p.openingHours]));
  const spots: Candidate[] = [
    ...favPlaces.filter((f) => OUTINGS.includes(f.place.category)).map((f) => ({ ...f.place, openingHours: f.place.openingHours })),
    ...places.items.filter((p) => !fav.has(p.id)).map((p) => ({ ...p, openingHours: hours.get(p.id) ?? null })),
  ].map((p) => ({ key: `place:${p.id}`, kind: 'place', id: p.id, placeId: p.id, title: p.name, venue: p.name, city: p.city, lat: p.latitude, lon: p.longitude, isDemo: p.isDemo, favorite: fav.has(p.id), liked: liked.has(p.category), category: p.category, priceText: null, openingHours: p.openingHours, startsAt: null, endsAt: null }));
  // Deux sources pour la même séance : une seule.
  const once = new Set<string>();
  const unique = events.filter((e) => {
    const k = `${norm(e.title)}|${e.startsAt!.toISOString()}`;
    return once.has(k) ? false : !!once.add(k);
  });
  return [...unique.slice(0, MAX_EVENTS), ...spots.slice(0, MAX_PLACES)];
}

export function tripOf(p: Proposal): number | null {
  const d = p.door;
  const from = d.leaveHome ?? d.leaveStop;
  return from && d.arriveVenue ? Math.round((+new Date(d.arriveVenue) - +new Date(from)) / MIN) : null;
}

const FILTER_LABEL: Record<Filter, string> = {
  access: 'Accessibilité', engagement: 'Vos engagements, soins et aides', closed: 'Horaires d’ouverture', time: 'Moment choisi', departure: 'Heure de départ',
  return: 'Retour chez vous', trip: 'Durée du trajet', budget: 'Budget', dismissed: 'Idées écartées',
};
const FIXED: Partial<Record<Filter, string>> = {
  access: 'Vos besoins d’accès ne sont jamais assouplis par la recherche. Ils se modifient seulement dans votre profil.',
  engagement: 'Un soin, une aide ou un engagement fixe n’est jamais déplacé.',
};
