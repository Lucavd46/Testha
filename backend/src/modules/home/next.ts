import { prisma } from '../../lib/prisma';
import { loadSlots } from '../calendar/routes';
import { revealsCare } from '../profile/consentText';
import type { PlanContent } from '../planner/engine';

/** Ce qui compte pour la suite, pour l'accueil et pour le widget d'Android : une seule règle. */
type Week = Pick<Awaited<ReturnType<typeof loadSlots>>, 'events' | 'occurrences' | 'routines'>;
type PlanLike = { id: string; status: string; c: PlanContent };

export const weekItems = (week: Week) =>
  [
    ...week.events.map((e) => ({ id: e.id, title: e.title, category: e.category as string, startAt: e.startAt, endAt: e.endAt, isFixed: e.isFixed, prescribed: e.prescribed, routine: false, planId: e.planId, helperId: e.helperId, location: e.location })),
    ...week.occurrences.map((o) => ({ id: o.id, title: o.title, category: o.category as string, startAt: o.startAt, endAt: o.endAt, isFixed: o.isFixed, prescribed: o.prescribed, routine: true, planId: null, helperId: o.helperId, location: o.location })),
    ...week.routines.map((r) => ({ id: r.id, title: r.title, category: 'ROUTINE', startAt: r.startAt, endAt: r.endAt, isFixed: r.isFixed, prescribed: false, routine: true, planId: null, helperId: null, location: null })),
  ].sort((a, b) => +a.startAt - +b.startAt);

/** Du plus proche au plus lointain. Une sortie compte dès son heure de départ. */
export function comingUp(items: ReturnType<typeof weekItems>, plans: PlanLike[], now: Date) {
  const planOf = new Map(plans.filter((p) => p.status === 'CONFIRMED').map((p) => [p.id, p.c]));
  return items
    .filter((i) => i.endAt > now && !(i.planId && i.category === 'TRANSPORT') && (i.category !== 'ROUTINE' || i.isFixed))
    .map((i) => ({ ...i, w: i.planId && i.category === 'OUTING' ? (planOf.get(i.planId)?.window ?? null) : null }))
    .map((i) => ({ ...i, from: i.w ? new Date(i.w.departure) : i.startAt }))
    .sort((a, b) => +a.from - +b.from)
    .map((n) => ({
      care: revealsCare(n),
      id: n.id, title: n.title, category: n.category, startAt: n.startAt, endAt: n.endAt, from: n.from,
      ongoing: n.startAt <= now,
      prepAt: n.w && new Date(n.w.prepStart) > now ? n.w.prepStart : null,
      departAt: n.w && new Date(n.w.departure) > now ? n.w.departure : null,
      location: n.planId ? (planOf.get(n.planId)?.place?.name ?? n.location) : n.location,
      planId: n.planId,
      route: n.planId ? `/plans/${n.planId}` : '/calendar',
    }));
}

/** Prochaines étapes gardées par le téléphone pour son widget. Un soin ou une aide y porte un nom neutre, sans lieu. */
export async function nextSteps(userId: string, now = new Date()) {
  const horizon = new Date(now.getTime() + 7 * 86400_000);
  const week = await loadSlots(userId, now, horizon);
  const ids = [...new Set(week.events.flatMap((e) => (e.planId ? [e.planId] : [])))];
  const plans = ids.length ? await prisma.plan.findMany({ where: { userId, id: { in: ids } }, select: { id: true, status: true, content: true } }) : [];
  const steps = comingUp(weekItems(week), plans.map((p) => ({ ...p, c: p.content as unknown as PlanContent })), now).slice(0, 8);
  return { at: now, timeZone: week.tz, items: steps.map(({ id, title, location, startAt, endAt, departAt, planId, care }) => ({ id, title: care ? 'Rendez-vous' : title, location: care ? null : location, startAt, endAt, departAt, planId })) };
}
