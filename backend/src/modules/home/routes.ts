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

export const homeRouter = Router();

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
    const [today, upcomingPlans, recommended, favoritesCount, nextWeek] = await Promise.all([
      loadSlots(userId, dayStart, dayEnd),
      prisma.plan.findMany({ where: { userId, status: { in: ['CONFIRMED', 'DRAFT'] }, date: { gte: dayStart } }, orderBy: { date: 'asc' }, take: 5 }),
      searchPlaces({ city: profile.city ?? undefined, categories: categories.length ? categories : undefined, excludeUnmet: true, limit: 6 }, profile.sensitive),
      prisma.favorite.count({ where: { userId } }),
      loadSlots(userId, now, new Date(now.getTime() + 7 * 86400_000)),
    ]);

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
      reminders,
      favoritesCount,
      suggestions: [
        'Je veux aller à un concert samedi soir avec mes amis',
        'Trouve-moi un restaurant accessible',
        'Mes rendez-vous cette semaine',
      ],
    });
  }),
);
