import { Router } from 'express';
import { z } from 'zod';
import { EventCategory } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { ah, HttpError, notFound } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { getFullProfile } from '../profile/service';
import { addLocalDays, startOfLocalDay } from '../../lib/tz';
import { ALWAYS_FIXED, detectConflicts, expandRoutines, overlaps, type Slot } from './conflicts';

/** Soins et aide humaine sont toujours non déplaçables, quoi qu'envoie le client. */
const fixedFor = (category: EventCategory, requested?: boolean) => ALWAYS_FIXED.includes(category) || (requested ?? false);

export const calendarRouter = Router();

export const rangeSchema = z.object({ from: z.coerce.date(), to: z.coerce.date() }).refine((r) => r.to > r.from, 'Intervalle invalide')
  .refine((r) => r.to.getTime() - r.from.getTime() <= 62 * 86400_000, 'Intervalle limité à 62 jours');

export async function loadSlots(userId: string, from: Date, to: Date) {
  const [events, profile] = await Promise.all([
    prisma.calendarEvent.findMany({
      where: { userId, startAt: { lt: to }, endAt: { gt: from } },
      orderBy: { startAt: 'asc' },
    }),
    getFullProfile(userId),
  ]);
  const tz = profile.timeZone;
  const routines = expandRoutines(profile.sensitive.routines, from, to, tz);
  const slots: Slot[] = [
    ...events.map((e) => ({ id: e.id, title: e.title, category: e.category, startAt: e.startAt, endAt: e.endAt, isFixed: e.isFixed })),
    ...routines,
  ];
  return { events, routines, slots, tz };
}

calendarRouter.get(
  '/',
  ah(async (req, res) => {
    const { from, to } = rangeSchema.parse(req.query);
    const userId = uid(req);
    const { events, routines, tz } = await loadSlots(userId, from, to);
    // Les créneaux proposés doivent tenir compte de toute la journée, même hors de l'intervalle demandé.
    const wide = await loadSlots(userId, startOfLocalDay(from, tz), addLocalDays(startOfLocalDay(to, tz), 1, tz));
    const conflicts = detectConflicts(wide.slots, tz, new Date()).filter((c) => overlaps({ startAt: from, endAt: to }, c.a) || overlaps({ startAt: from, endAt: to }, c.b));
    res.json({ events, routines, conflicts, timeZone: tz });
  }),
);

export const eventSchema = z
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
      data: { ...body, userId: uid(req), isFixed: fixedFor(body.category, body.isFixed) },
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
    const event = await prisma.calendarEvent.update({ where: { id }, data: { ...merged, isFixed: fixedFor(merged.category, merged.isFixed) } });
    res.json(event);
  }),
);

/** Applique une suggestion de résolution (choix explicite de l'utilisateur). */
calendarRouter.post(
  '/:id/apply-slot',
  ah(async (req, res) => {
    const id = z.string().uuid().parse(req.params.id);
    const { startAt, endAt } = z
      .object({ startAt: z.coerce.date(), endAt: z.coerce.date() })
      .refine((r) => r.endAt > r.startAt, { message: 'La fin doit être après le début', path: ['endAt'] })
      .refine((r) => r.endAt.getTime() - r.startAt.getTime() <= 24 * 3600_000, { message: 'Créneau limité à 24 h', path: ['endAt'] })
      .parse(req.body);
    const userId = uid(req);
    const existing = await prisma.calendarEvent.findFirst({ where: { id, userId } });
    if (!existing) throw notFound('Événement');
    if (existing.isFixed || ALWAYS_FIXED.includes(existing.category)) {
      throw new HttpError(409, 'immovable', 'Cet événement est marqué comme non déplaçable');
    }
    // Le créneau proposé peut être devenu indisponible depuis la suggestion : on revérifie.
    const { slots } = await loadSlots(userId, startAt, endAt);
    const clash = slots.find((s) => s.id !== id && overlaps(s, { startAt, endAt }));
    if (clash) throw new HttpError(409, 'slot_conflict', `Ce créneau chevauche « ${clash.title} »`);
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
