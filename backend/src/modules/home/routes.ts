import { addLocalDays, localHour, startOfLocalDay } from '../../lib/tz';
import { Router } from 'express';
import { prisma } from '../../lib/prisma';
import { ah } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { getFullProfile } from '../profile/service';
import { searchPlaces } from '../places/service';
import { loadSlots } from '../calendar/routes';
import { detectConflicts } from '../calendar/conflicts';
import type { PlaceCategory } from '@prisma/client';
import { eventSummary, eventVisibility } from '../events/routes';
import { stopById, transitSnapshot } from '../move/transit';

export const homeRouter = Router();

const INTEREST_TO_GENRES: Record<string, string[]> = {
  concerts: ['Concert', 'Musique'],
  musique: ['Concert', 'Musique'],
  culture: ['Exposition', 'Théâtre', 'Spectacle'],
  theatre: ['Théâtre', 'Spectacle'],
  'vie nocturne': ['Soirée', 'Concert'],
  gastronomie: ['Marché'],
  famille: ['Jeune public'],
};

const INTEREST_TO_CATEGORY: Record<string, PlaceCategory[]> = {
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
    const [today, upcomingPlans, recommended, favoritesCount, nextWeek, events] = await Promise.all([
      loadSlots(userId, dayStart, dayEnd),
      prisma.plan.findMany({ where: { userId, status: { in: ['CONFIRMED', 'DRAFT'] }, date: { gte: dayStart } }, orderBy: { date: 'asc' }, take: 5 }),
      searchPlaces({ city: profile.city ?? undefined, categories: categories.length ? categories : undefined, excludeUnmet: true, limit: 6 }, profile.sensitive),
      prisma.favorite.count({ where: { userId } }),
      loadSlots(userId, now, new Date(now.getTime() + 7 * 86400_000)),
      prisma.cultureEvent.findMany({
        where: { AND: [eventVisibility(now), { startDate: { lt: weekEnd } }, ...(genres.length ? [{ types: { hasSome: genres } }] : [])] },
        orderBy: [{ allDay: 'asc' }, { startDate: 'asc' }],
        take: 6,
      }),
    ]);
    const snap = transitSnapshot();
    const homeStop = snap && profile.sensitive.homeStopId ? stopById(snap, profile.sensitive.homeStopId) : null;
    // Ce qui rend les recommandations plus justes : jamais obligatoire.
    const setup = [
      { id: 'needs', label: 'Besoins d’accessibilité', done: profile.sensitive.accessNeeds.length > 0, route: '/profile/needs' },
      { id: 'essential', label: 'Besoins indispensables', done: profile.sensitive.essentialNeeds !== null && profile.sensitive.accessNeeds.length > 0, route: '/profile/needs' },
      { id: 'mobility', label: 'Arrêt de départ et préférences de trajet', done: !!homeStop, route: '/profile/mobility' },
      { id: 'interests', label: 'Centres d’intérêt', done: profile.interests.length > 0, route: '/onboarding' },
    ];

    const conflicts = detectConflicts(nextWeek.slots, tz, now);
    const reminders: Array<{ kind: string; text: string }> = [];
    for (const p of upcomingPlans.filter((p) => p.status === 'DRAFT')) {
      reminders.push({ kind: 'plan_draft', text: `Plan à valider : ${p.title}` });
    }
    if (conflicts.length) reminders.push({ kind: 'conflict', text: `${conflicts.length} conflit(s) dans votre planning cette semaine` });
    if (!profile.onboardingCompleted) reminders.push({ kind: 'profile', text: 'Complétez votre profil pour des suggestions plus justes' });

    const greetingHour = localHour(now, tz);
    res.json({
      greeting: `${greetingHour < 5 || greetingHour >= 18 ? 'Bonsoir' : 'Bonjour'} ${profile.displayName}`,
      date: now.toISOString(),
      timeZone: tz,
      today: [
        ...today.events.map((e) => ({ id: e.id, title: e.title, category: e.category, startAt: e.startAt, endAt: e.endAt, isFixed: e.isFixed, routine: false })),
        ...today.routines.map((r) => ({ id: r.id, title: r.title, category: 'ROUTINE', startAt: r.startAt, endAt: r.endAt, isFixed: r.isFixed, routine: true })),
      ].sort((a, b) => +new Date(a.startAt) - +new Date(b.startAt)),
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
