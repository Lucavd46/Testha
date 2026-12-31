import { Router } from 'express';
import { z } from 'zod';
import { EventCategory } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { ah, HttpError, notFound } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { getFullProfile } from '../profile/service';
import { assertNeedsConsent } from '../profile/consent';
import { revealsCare } from '../profile/consentText';
import { addLocalDays, startOfLocalDay } from '../../lib/tz';
import { ALWAYS_FIXED, detectConflicts, expandRoutines, overlaps, type Slot } from './conflicts';
import { expandLifeRoutines } from '../life/recurrence';
import { helpItems } from '../life/agenda';

/** Soins et aide humaine sont toujours non déplaçables, quoi qu'envoie le client. */
const fixedFor = (category: EventCategory, requested?: boolean) => ALWAYS_FIXED.includes(category) || (requested ?? false);

export const calendarRouter = Router();

export const rangeSchema = z.object({ from: z.coerce.date(), to: z.coerce.date() }).refine((r) => r.to > r.from, 'Intervalle invalide')
  .refine((r) => r.to.getTime() - r.from.getTime() <= 62 * 86400_000, 'Intervalle limité à 62 jours');

export async function loadSlots(userId: string, from: Date, to: Date) {
  const [events, profile, lifeRoutines] = await Promise.all([
    prisma.calendarEvent.findMany({
      where: { userId, startAt: { lt: to }, endAt: { gt: from } },
      orderBy: { startAt: 'asc' },
    }),
    getFullProfile(userId),
    prisma.lifeRoutine.findMany({ where: { userId }, include: { exceptions: true } }),
  ]);
  const tz = profile.timeZone;
  const routines = expandRoutines(profile.sensitive.routines, from, to, tz);
  // Phase 3 : les routines Freedom Life (soins prescrits, aides…) sont respectées par le Planner et le Copilot.
  const occurrences = expandLifeRoutines(lifeRoutines, from, to, tz);
  // Aides trouvées (F16) : respectées aussi. Celle prévue pour une sortie ne gêne pas cette sortie.
  const help = (await helpItems(userId, from, to, tz)).filter((h) => !h.forPlanId);
  const slots: Slot[] = [
    ...events.map((e) => ({ id: e.id, title: e.title, category: e.category, startAt: e.startAt, endAt: e.endAt, isFixed: e.isFixed || e.prescribed })),
    ...routines,
    ...occurrences.map((o) => ({ id: o.id, title: o.title, category: o.category, startAt: o.startAt, endAt: o.endAt, isFixed: o.isFixed, virtual: true })),
    ...help.map((h) => ({ id: h.id, title: h.title, category: 'HUMAN_AID' as const, startAt: h.startAt, endAt: h.endAt, isFixed: true, virtual: true })),
  ];
  return { events, routines, occurrences, slots, tz };
}

calendarRouter.get(
  '/',
  ah(async (req, res) => {
    const { from, to } = rangeSchema.parse(req.query);
    const userId = uid(req);
    const { events, routines, occurrences, tz } = await loadSlots(userId, from, to);
    // Les créneaux proposés doivent tenir compte de toute la journée, même hors de l'intervalle demandé.
    const wide = await loadSlots(userId, startOfLocalDay(from, tz), addLocalDays(startOfLocalDay(to, tz), 1, tz));
    const conflicts = detectConflicts(wide.slots, tz, new Date()).filter((c) => overlaps({ startAt: from, endAt: to }, c.a) || overlaps({ startAt: from, endAt: to }, c.b));
    res.json({ events, routines, occurrences, conflicts, timeZone: tz });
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
    // Phase 3 Freedom Life
    prescribed: z.boolean().optional(),
    helperId: z.string().uuid().nullable().optional(),
    prepMinutes: z.number().int().min(0).max(240).optional(),
    reminderMinutes: z.array(z.number().int().min(0).max(10080)).max(5).optional(),
  })
  .refine((e) => e.endAt > e.startAt, { message: 'La fin doit être après le début', path: ['endAt'] });

/** Une aide humaine ne peut être rattachée que si elle appartient au même compte. */
export async function assertOwnHelper(userId: string, helperId: string | null | undefined) {
  if (!helperId) return;
  const h = await prisma.helper.findFirst({ where: { id: helperId, userId }, select: { id: true } });
  if (!h) throw new HttpError(400, 'unknown_helper', 'Aide humaine inconnue');
}

/** Changer l'horaire d'un soin prescrit ou le supprimer exige une confirmation explicite. */
const PRESCRIBED_CONFIRM = 'prescribed';

calendarRouter.post(
  '/',
  ah(async (req, res) => {
    const body = eventSchema.parse(req.body);
    const userId = uid(req);
    await assertOwnHelper(userId, body.helperId);
    if (revealsCare(body)) await assertNeedsConsent(userId);
    const reminderMinutes = body.reminderMinutes ?? (await getFullProfile(userId)).sensitive.life.defaultReminderMinutes;
    const event = await prisma.calendarEvent.create({
      data: { ...body, reminderMinutes, userId, isFixed: fixedFor(body.category, body.isFixed) || !!body.prescribed },
    });
    res.status(201).json(event);
  }),
);

calendarRouter.patch(
  '/:id',
  ah(async (req, res) => {
    const id = z.string().uuid().parse(req.params.id);
    const userId = uid(req);
    const existing = await prisma.calendarEvent.findFirst({ where: { id, userId } });
    if (!existing) throw notFound('Événement');
    const { id: _i, userId: _u, planId: _p, createdAt: _c, updatedAt: _up, source: _s, externalUid: _e, ...editable } = existing;
    const merged = eventSchema.parse({ ...editable, ...req.body });
    await assertOwnHelper(userId, merged.helperId);
    if (revealsCare(merged)) await assertNeedsConsent(userId);
    const timeChanged = merged.startAt.getTime() !== existing.startAt.getTime() || merged.endAt.getTime() !== existing.endAt.getTime();
    if (existing.prescribed && (timeChanged || merged.prescribed === false) && req.query.confirm !== PRESCRIBED_CONFIRM) {
      throw new HttpError(409, 'prescribed_confirmation_required', 'Ce soin est indiqué comme prescrit : confirmez que le changement d’horaire a été convenu avec les soignants.');
    }
    const event = await prisma.calendarEvent.update({ where: { id }, data: { ...merged, isFixed: fixedFor(merged.category, merged.isFixed) || !!merged.prescribed } });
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
    const userId = uid(req);
    const existing = await prisma.calendarEvent.findFirst({ where: { id, userId }, select: { prescribed: true } });
    if (!existing) throw notFound('Événement');
    if (existing.prescribed && req.query.confirm !== PRESCRIBED_CONFIRM) {
      throw new HttpError(409, 'prescribed_confirmation_required', 'Ce soin est indiqué comme prescrit : confirmez sa suppression.');
    }
    const r = await prisma.calendarEvent.deleteMany({ where: { id, userId } });
    if (!r.count) throw notFound('Événement');
    res.status(204).end();
  }),
);
