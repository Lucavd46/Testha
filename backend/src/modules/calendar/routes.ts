import { Router } from 'express';
import { z } from 'zod';
import { EventCategory } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { ah, HttpError, notFound } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { getFullProfile } from '../profile/service';
import { ALWAYS_FIXED, detectConflicts, expandRoutines, type Slot } from './conflicts';

export const calendarRouter = Router();

const rangeSchema = z.object({ from: z.coerce.date(), to: z.coerce.date() }).refine((r) => r.to > r.from, 'Intervalle invalide')
  .refine((r) => r.to.getTime() - r.from.getTime() <= 62 * 86400_000, 'Intervalle limité à 62 jours');

export async function loadSlots(userId: string, from: Date, to: Date) {
  const [events, profile] = await Promise.all([
    prisma.calendarEvent.findMany({
      where: { userId, startAt: { lt: to }, endAt: { gt: from } },
      orderBy: { startAt: 'asc' },
    }),
    getFullProfile(userId),
  ]);
  const routines = expandRoutines(profile.sensitive.routines, from, to);
  const slots: Slot[] = [
    ...events.map((e) => ({ id: e.id, title: e.title, category: e.category, startAt: e.startAt, endAt: e.endAt, isFixed: e.isFixed })),
    ...routines,
  ];
  return { events, routines, slots };
}

calendarRouter.get(
  '/',
  ah(async (req, res) => {
    const { from, to } = rangeSchema.parse(req.query);
    const { events, routines, slots } = await loadSlots(uid(req), from, to);
    res.json({ events, routines, conflicts: detectConflicts(slots) });
  }),
);

const eventSchema = z
  .object({
    title: z.string().trim().min(1).max(120),
    category: z.nativeEnum(EventCategory),
    startAt: z.coerce.date(),
    endAt: z.coerce.date(),
    location: z.string().trim().max(200).nullable().optional(),
    notes: z.string().trim().max(2000).nullable().optional(),
    isFixed: z.boolean().optional(),
  })
  .refine((e) => e.endAt > e.startAt, { message: 'La fin doit être après le début', path: ['endAt'] });

calendarRouter.post(
  '/',
  ah(async (req, res) => {
    const body = eventSchema.parse(req.body);
    const event = await prisma.calendarEvent.create({
      data: { ...body, userId: uid(req), isFixed: body.isFixed ?? ALWAYS_FIXED.includes(body.category) },
    });
    res.status(201).json(event);
  }),
);

calendarRouter.patch(
  '/:id',
  ah(async (req, res) => {
    const id = z.string().uuid().parse(req.params.id);
    const existing = await prisma.calendarEvent.findFirst({ where: { id, userId: uid(req) } });
    if (!existing) throw notFound('Événement');
    const merged = eventSchema.parse({ ...existing, ...req.body });
    const event = await prisma.calendarEvent.update({ where: { id }, data: merged });
    res.json(event);
  }),
);

/** Applique une suggestion de résolution (choix explicite de l'utilisateur). */
calendarRouter.post(
  '/:id/apply-slot',
  ah(async (req, res) => {
    const id = z.string().uuid().parse(req.params.id);
    const { startAt, endAt } = z.object({ startAt: z.coerce.date(), endAt: z.coerce.date() }).parse(req.body);
    const existing = await prisma.calendarEvent.findFirst({ where: { id, userId: uid(req) } });
    if (!existing) throw notFound('Événement');
    if (existing.isFixed || ALWAYS_FIXED.includes(existing.category)) {
      throw new HttpError(409, 'immovable', 'Cet événement est marqué comme non déplaçable');
    }
    res.json(await prisma.calendarEvent.update({ where: { id }, data: { startAt, endAt } }));
  }),
);

calendarRouter.delete(
  '/:id',
  ah(async (req, res) => {
    const id = z.string().uuid().parse(req.params.id);
    const r = await prisma.calendarEvent.deleteMany({ where: { id, userId: uid(req) } });
    if (!r.count) throw notFound('Événement');
    res.status(204).end();
  }),
);
