import { Router } from 'express';
import { z } from 'zod';
import type { Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { ah, HttpError, notFound } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { getFullProfile } from '../profile/service';
import { buildPlan, planTitle, type PlanContent } from './engine';

export const plannerRouter = Router();

const serialize = (p: { id: string; intent: string; status: string; title: string; date: Date; content: unknown; createdAt: Date }) => ({
  id: p.id,
  intent: p.intent,
  status: p.status,
  title: p.title,
  date: p.date,
  createdAt: p.createdAt,
  content: p.content as PlanContent,
});

export async function createPlan(userId: string, intent: string, forcePlaceId?: string) {
  const profile = await getFullProfile(userId);
  const content = await buildPlan(userId, intent, profile, { forcePlaceId });
  const plan = await prisma.plan.create({
    data: {
      userId,
      intent,
      title: planTitle(content),
      date: new Date(content.window?.start ?? content.intent.date),
      content: content as unknown as Prisma.InputJsonValue,
    },
  });
  return serialize(plan);
}

plannerRouter.post(
  '/plans',
  ah(async (req, res) => {
    const { intent } = z.object({ intent: z.string().trim().min(3, 'Décrivez votre envie').max(500) }).parse(req.body);
    res.status(201).json(await createPlan(uid(req), intent));
  }),
);

plannerRouter.get(
  '/plans',
  ah(async (req, res) => {
    const plans = await prisma.plan.findMany({ where: { userId: uid(req), status: { not: 'CANCELLED' } }, orderBy: { date: 'asc' }, take: 50 });
    res.json({ items: plans.map(serialize) });
  }),
);

async function own(userId: string, id: string) {
  const plan = await prisma.plan.findFirst({ where: { id, userId } });
  if (!plan) throw notFound('Plan');
  return plan;
}

plannerRouter.get('/plans/:id', ah(async (req, res) => res.json(serialize(await own(uid(req), z.string().uuid().parse(req.params.id))))));

/** Recalcule le plan avec un autre lieu (alternative choisie par l'utilisateur). */
plannerRouter.post(
  '/plans/:id/replan',
  ah(async (req, res) => {
    const userId = uid(req);
    const plan = await own(userId, z.string().uuid().parse(req.params.id));
    if (plan.status !== 'DRAFT') throw new HttpError(409, 'not_draft', 'Seul un brouillon peut être recalculé');
    const { placeId } = z.object({ placeId: z.string().uuid() }).parse(req.body);
    const profile = await getFullProfile(userId);
    const content = await buildPlan(userId, plan.intent, profile, { forcePlaceId: placeId });
    const updated = await prisma.plan.update({
      where: { id: plan.id },
      data: { content: content as unknown as Prisma.InputJsonValue, title: planTitle(content), date: new Date(content.window?.start ?? content.intent.date) },
    });
    res.json(serialize(updated));
  }),
);

/**
 * Validation explicite par l'utilisateur : ajoute la sortie et les trajets à son planning.
 * Aucune réservation ni contact externe n'est effectué.
 */
plannerRouter.post(
  '/plans/:id/confirm',
  ah(async (req, res) => {
    const userId = uid(req);
    const plan = await own(userId, z.string().uuid().parse(req.params.id));
    if (plan.status !== 'DRAFT') throw new HttpError(409, 'not_draft', 'Ce plan a déjà été traité');
    const c = plan.content as unknown as PlanContent;
    if (!c.window || !c.place) throw new HttpError(422, 'plan_blocked', 'Ce plan ne peut pas être ajouté : aucun lieu retenu');
    const w = c.window;
    const location = `${c.place.name}, ${c.place.address}`;
    const [updated] = await prisma.$transaction([
      prisma.plan.update({ where: { id: plan.id }, data: { status: 'CONFIRMED' } }),
      prisma.calendarEvent.createMany({
        data: [
          { userId, planId: plan.id, category: 'TRANSPORT', title: `Trajet aller — ${c.place.name}`, startAt: new Date(w.departure), endAt: new Date(w.start), location },
          { userId, planId: plan.id, category: 'OUTING', title: plan.title, startAt: new Date(w.start), endAt: new Date(w.end), location, notes: 'Créé par Freedom Planner' },
          { userId, planId: plan.id, category: 'TRANSPORT', title: 'Trajet retour', startAt: new Date(w.end), endAt: new Date(w.homeArrival) },
        ],
      }),
    ]);
    res.json(serialize(updated));
  }),
);

plannerRouter.post(
  '/plans/:id/cancel',
  ah(async (req, res) => {
    const userId = uid(req);
    const plan = await own(userId, z.string().uuid().parse(req.params.id));
    const [updated] = await prisma.$transaction([
      prisma.plan.update({ where: { id: plan.id }, data: { status: 'CANCELLED' } }),
      prisma.calendarEvent.deleteMany({ where: { planId: plan.id, userId } }),
    ]);
    res.json(serialize(updated));
  }),
);
