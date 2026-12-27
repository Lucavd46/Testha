import { addLocalDays, fmtHm, localHour, startOfLocalDay } from '../../lib/tz';
import { Router } from 'express';
import { prisma } from '../../lib/prisma';
import { ah } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { getFullProfile, type FullProfile } from '../profile/service';
import { searchPlaces } from '../places/service';
import { loadSlots } from '../calendar/routes';
import { detectConflicts, isImmovable, overlaps } from '../calendar/conflicts';
import type { PlaceCategory } from '@prisma/client';
import { eventSummary, eventVisibility } from '../events/routes';
import { findStop, freshness, missingNetworks } from '../move/transit';
import { plural } from '../../lib/plural';
import { dayLabel, type PlanContent } from '../planner/engine';
import { pendingReview } from '../outing/reviews';
import { placeChanged } from '../planner/changes';

export const homeRouter = Router();

export const INTEREST_TO_GENRES: Record<string, string[]> = {
  concerts: ['Concert', 'Musique'],
  musique: ['Concert', 'Musique'],
  culture: ['Exposition', 'Théâtre', 'Spectacle'],
  theatre: ['Théâtre', 'Spectacle'],
  'vie nocturne': ['Soirée', 'Concert'],
  gastronomie: ['Marché'],
  famille: ['Jeune public'],
};

export const INTEREST_TO_CATEGORY: Record<string, PlaceCategory[]> = {
  concerts: ['CONCERT_VENUE', 'FESTIVAL'],
  musique: ['CONCERT_VENUE', 'FESTIVAL'],
  restaurants: ['RESTAURANT'],
  gastronomie: ['RESTAURANT'],
  bars: ['BAR'],
  'vie nocturne': ['BAR', 'NIGHTCLUB'],
  cinema: ['CINEMA'],
  culture: ['MUSEUM', 'CINEMA'],
  sport: ['SPORT'],
  shopping: ['SHOP'],
  voyage: ['HOTEL'],
};

/** Sorties à venir, celles des sept prochains jours, et ce qui a changé depuis leur validation. En parallèle du reste de l'accueil. */
async function plansOf(userId: string, profile: FullProfile, from: Date, horizon: Date, now: Date) {
  const upcomingPlans = await prisma.plan.findMany({ where: { userId, status: { in: ['CONFIRMED', 'DRAFT'] }, date: { gte: from } }, orderBy: { date: 'asc' }, take: 5 });
  const soon = upcomingPlans
    .map((p) => ({ ...p, c: p.content as unknown as PlanContent }))
    .filter((p) => p.date < horizon && (!p.c.window || new Date(p.c.window.homeArrival) > now));
  const changed = await placeChanged(userId, soon.filter((p) => p.status === 'CONFIRMED' && p.date > now).map((p) => ({ id: p.id, content: p.c })), profile, now);
  return { upcomingPlans, soon, changed };
}

/** Sortie en cours, ou sortie validée du jour à lancer. */
async function outingOf(userId: string, soon: { id: string; status: string; c: PlanContent }[], now: Date) {
  const s = await prisma.outingSession.findFirst({ where: { userId, state: 'ACTIVE' }, select: { id: true, planId: true, content: true } });
  if (s) return { sessionId: s.id, planId: s.planId, place: (s.content as unknown as { place: string }).place, active: true };
  const p = soon.find((x) => x.status === 'CONFIRMED' && x.c.window && x.c.place && startOfLocalDay(new Date(x.c.window.departure), x.c.timeZone) <= now);
  if (!p || (await prisma.outingSession.count({ where: { planId: p.id } }))) return null;
  return { sessionId: null, planId: p.id, place: p.c.place!.name, active: false };
}

/** Tableau de bord : tout ce qui compte aujourd'hui, en une requête. */
homeRouter.get(
  '/',
  ah(async (req, res) => {
    const userId = uid(req);
    const profile = await getFullProfile(userId);
    const now = new Date();
    const tz = profile.timeZone;
    const dayStart = startOfLocalDay(now, tz);
    const dayEnd = addLocalDays(dayStart, 1, tz);

    const categories = [...new Set(profile.interests.flatMap((i) => INTEREST_TO_CATEGORY[i.toLowerCase()] ?? []))];
    const genres = [...new Set(profile.interests.flatMap((i) => INTEREST_TO_GENRES[i.toLowerCase()] ?? []))];
    const weekEnd = addLocalDays(dayStart, 8, tz);
    const horizon = new Date(now.getTime() + 7 * 86400_000);
    const [week, { upcomingPlans, soon, changed }, recommended, favoritesCount, events] = await Promise.all([
      // Une seule lecture du planning, du début de la journée à sept jours.
      loadSlots(userId, dayStart, horizon),
      plansOf(userId, profile, dayStart, horizon, now),
      searchPlaces({ city: profile.city ?? undefined, categories: categories.length ? categories : undefined, excludeUnmet: true, limit: 6 }, profile.sensitive),
      prisma.favorite.count({ where: { userId } }),
      prisma.cultureEvent.findMany({
        where: { AND: [eventVisibility(now), { startDate: { lt: weekEnd } }, ...(genres.length ? [{ types: { hasSome: genres } }] : [])] },
        orderBy: [{ allDay: 'asc' }, { startDate: 'asc' }],
        take: 6,
      }),
    ]);
    const homeStop = findStop(profile.sensitive.homeStopId)?.stop ?? null;
    // Ce qui rend les recommandations plus justes : jamais obligatoire.
    const setup = [
      { id: 'needs', label: 'Besoins d’accessibilité', done: profile.sensitive.accessNeeds.length > 0, route: '/profile/needs' },
      { id: 'essential', label: 'Besoins indispensables', done: profile.sensitive.essentialNeeds !== null && profile.sensitive.accessNeeds.length > 0, route: '/profile/needs' },
      { id: 'mobility', label: 'Arrêt de départ et préférences de trajet', done: !!homeStop, route: '/profile/mobility' },
      { id: 'interests', label: 'Centres d’intérêt', done: profile.interests.length > 0, route: '/onboarding' },
    ];

    const startsToday = { startAt: dayStart, endAt: dayEnd };
    const items = [
      ...week.events.map((e) => ({ id: e.id, title: e.title, category: e.category as string, startAt: e.startAt, endAt: e.endAt, isFixed: e.isFixed, routine: false, planId: e.planId, helperId: e.helperId, location: e.location })),
      ...week.occurrences.map((o) => ({ id: o.id, title: o.title, category: o.category as string, startAt: o.startAt, endAt: o.endAt, isFixed: o.isFixed, routine: true, planId: null, helperId: o.helperId, location: o.location })),
      ...week.routines.map((r) => ({ id: r.id, title: r.title, category: 'ROUTINE', startAt: r.startAt, endAt: r.endAt, isFixed: r.isFixed, routine: true, planId: null, helperId: null, location: null })),
    ].sort((a, b) => +a.startAt - +b.startAt);

    const conflicts = detectConflicts(week.slots.filter((s) => s.endAt > now), tz, now);

    // ── « Ensuite » : la prochaine chose qui compte. Une sortie compte dès son heure de départ. ──
    const planOf = new Map(soon.filter((p) => p.status === 'CONFIRMED').map((p) => [p.id, p.c]));
    const upNext = items
      .filter((i) => i.endAt > now && !(i.planId && i.category === 'TRANSPORT') && (i.category !== 'ROUTINE' || i.isFixed))
      .map((i) => ({ ...i, w: i.planId && i.category === 'OUTING' ? (planOf.get(i.planId)?.window ?? null) : null }))
      .map((i) => ({ ...i, from: i.w ? new Date(i.w.departure) : i.startAt }))
      .sort((a, b) => +a.from - +b.from);
    // Une activité en cours ne cache pas la suivante, sauf si rien d'autre n'est prévu aujourd'hui.
    const coming = upNext.find((i) => i.startAt > now);
    const n = coming && coming.from < dayEnd ? coming : (upNext.find((i) => i.startAt <= now) ?? coming);
    const next = n
      ? {
          id: n.id,
          title: n.title,
          category: n.category,
          startAt: n.startAt,
          endAt: n.endAt,
          ongoing: n.startAt <= now,
          prepAt: n.w && new Date(n.w.prepStart) > now ? n.w.prepStart : null,
          departAt: n.w && new Date(n.w.departure) > now ? n.w.departure : null,
          location: n.planId ? (planOf.get(n.planId)?.place?.name ?? n.location) : n.location,
          planId: n.planId,
          route: n.planId ? `/plans/${n.planId}` : '/calendar',
        }
      : null;

    // ── « À confirmer avant de partir » ──
    const toConfirm: Array<{ kind: string; text: string; detail: string | null; route: string; planId: string | null }> = [];
    const task = (kind: string, text: string, route: string, o: { detail?: string | null; planId?: string } = {}) => toConfirm.push({ kind, text, detail: o.detail ?? null, route, planId: o.planId ?? null });
    for (const p of soon) {
      const o = { planId: p.id };
      const where = p.c.place?.name ?? p.title;
      const route = `/plans/${p.id}`;
      if (changed.has(p.id)) task('plan_changed', `${where} : changé depuis votre validation`, route, { ...o, detail: changed.get(p.id) });
      if (p.status === 'DRAFT') task('plan_draft', p.c.feasibility === 'blocked' ? 'Brouillon à reprendre' : 'Brouillon à relire et à valider', route, { ...o, detail: p.title });
      else if (p.c.feasibilityReasons.length && p.date > now) {
        task('plan_open', `${where}, ${dayLabel(p.date, tz)} : ${plural(p.c.feasibilityReasons.length, 'point')} à confirmer`, route, { ...o, detail: p.c.headline ?? p.c.feasibilityReasons[0] });
      }
      if (p.status === 'CONFIRMED' && p.date > now && profile.sensitive.needsCompanion && !p.c.adjustments?.withoutCompanion) {
        task('companion', `Accompagnement à confirmer pour ${dayLabel(p.date, tz)}`, route, { ...o, detail: 'L’application ne contacte personne à votre place.' });
      }
    }
    if (conflicts.length) {
      const c = conflicts[0];
      task('conflict', `${plural(conflicts.length, 'conflit')} dans votre planning cette semaine`, '/calendar', { detail: `${dayLabel(c.b.startAt, tz)}, ${fmtHm(c.b.startAt, tz)}${isImmovable(c.a) && isImmovable(c.b) ? ' : rien n’est déplaçable par l’application' : ''}` });
    }
    const unassigned = items.filter((i) => i.category === 'HUMAN_AID' && !i.helperId && i.startAt > now);
    if (unassigned.length) {
      task('helper', `${plural(unassigned.length, 'passage d’aide', 'passages d’aide')} sans personne indiquée`, '/calendar', { detail: `Le premier : ${dayLabel(unassigned[0].startAt, tz)}, ${fmtHm(unassigned[0].startAt, tz)}` });
    }
    if (!profile.onboardingCompleted) task('profile', 'Complétez votre profil pour des suggestions plus justes', '/profile/needs');

    // Horaires de transport : périmés, bientôt périmés, ou absents pour la ville de la personne.
    const stopFreshness = homeStop ? freshness(findStop(homeStop.id)!.snapshot, now) : null;
    const missing = missingNetworks().find((m) => m.city.toLowerCase() === profile.city?.toLowerCase());
    const transit = stopFreshness ? { state: stopFreshness.state, label: stopFreshness.label } : missing ? { state: 'missing', label: missing.label } : null;
    const reminders: Array<{ kind: string; text: string }> = [];
    for (const p of upcomingPlans.filter((p) => p.status === 'DRAFT')) {
      reminders.push({ kind: 'plan_draft', text: `Plan à valider : ${p.title}` });
    }
    if (conflicts.length) reminders.push({ kind: 'conflict', text: `${plural(conflicts.length, 'conflit')} dans votre planning cette semaine` });
    if (!profile.onboardingCompleted) reminders.push({ kind: 'profile', text: 'Complétez votre profil pour des suggestions plus justes' });

    const greetingHour = localHour(now, tz);
    res.json({
      greeting: `${greetingHour < 5 || greetingHour >= 18 ? 'Bonsoir' : 'Bonjour'} ${profile.displayName}`,
      date: now.toISOString(),
      timeZone: tz,
      next,
      outing: await outingOf(userId, soon, now),
      /** Sortie récente dont on peut faire le bilan ; null si la personne ne veut plus être sollicitée. */
      review: await pendingReview(userId, now),
      toConfirm,
      transit,
      today: items.filter((i) => overlaps(i, startsToday)).map(({ planId: _p, helperId: _h, location: _l, ...i }) => i),
      upcomingPlans: upcomingPlans.map((p) => ({ id: p.id, title: p.title, date: p.date, status: p.status })),
      recommended: recommended.items,
      upcomingEvents: events.map((e) => eventSummary(e)),
      mobility: homeStop ? { homeStop: { id: homeStop.id, name: homeStop.name }, returnBy: profile.sensitive.returnBy } : null,
      setup,
      reminders,
      favoritesCount,
      // Formulations courtes : affichées en entier sur les petits écrans.
      suggestions: ['Concerts ce week-end', 'Restaurant accessible', 'Ma semaine', 'Sortie samedi soir'],
    });
  }),
);
