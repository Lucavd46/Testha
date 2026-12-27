import type { Prisma } from '@prisma/client';
import { Router } from 'express';
import { z } from 'zod';
import { requireAuth, uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import { prisma } from '../../lib/prisma';
import { demoFilter } from '../places/service';
import type { DoorSettings } from '../planner/doorToDoor';
import type { PlanContent } from '../planner/engine';

/**
 * F14 : « Refaire cette sortie » et modèles personnels.
 *
 * Un modèle garde des préférences (lieu, heure, durées, transport), jamais un résultat :
 * horaires, tarifs et accessibilité sont recalculés par « Vérifier ma sortie » pour la nouvelle date.
 */
export const outingTemplatesRouter = Router();
outingTemplatesRouter.use(requireAuth);

const MAX_TEMPLATES = 50;
export const KEEP = ['time', 'durations', 'transport'] as const;
const name = z.string().trim().min(1, 'Donnez un nom à ce modèle').max(80);
export const templateSchema = z.object({ planId: z.string().uuid(), name: name.optional(), keep: z.array(z.enum(KEEP)).max(KEEP.length).default([...KEEP]) }).strict();
export const templateNameSchema = z.object({ name }).strict();

const DURATIONS = ['homeToStopMinutes', 'stopToHomeMinutes', 'tripMinutes', 'settleMinutes', 'connectionMinutes', 'comfortMinutes', 'prepMinutes', 'tripBackMinutes'] as const;
export interface TemplateContent {
  name: string;
  placeId: string;
  placeName: string;
  activity: string;
  startTime: string | null;
  door: DoorSettings;
  transport: string | null;
}

/** Ce que l'on ne reprend jamais, dit à la personne. */
const NEVER = ['Réservations et confirmations', 'Horaires de transport, prix et accessibilité : tout est vérifié de nouveau', 'Votes, invitations et liens partagés', 'Réponses du lieu données pour l’ancienne date'];

export function fromPlan(c: PlanContent, keep: readonly (typeof KEEP)[number][] = KEEP): { content: TemplateContent; notes: string[] } {
  const p = c.place;
  if (!p) throw new HttpError(422, 'no_place', 'Ce plan n’a pas de lieu à reprendre');
  if (p.virtualVenue || c.cultureEvent) throw new HttpError(422, 'one_time_event', 'C’était un événement unique : cherchez plutôt une nouvelle idée de sortie');
  const d = c.adjustments?.door ?? {};
  // L'horaire d'une séance passée n'est pas une préférence.
  const event = p.event != null;
  const time = keep.includes('time') && !event;
  const door: DoorSettings = {
    ...(keep.includes('durations') ? Object.fromEntries(DURATIONS.filter((k) => d[k] != null).map((k) => [k, d[k]])) : {}),
    ...(time && d.leaveAt ? { leaveAt: d.leaveAt } : {}),
    ...(time && d.arriveBy ? { arriveBy: d.arriveBy } : {}),
    // Heure limite propre à cette sortie : gardée. Sinon, celle du profil d'aujourd'hui s'applique.
    ...(time && d.returnBy ? { returnBy: d.returnBy } : {}),
  };
  return {
    content: {
      name: p.name,
      placeId: p.placeId,
      placeName: p.name,
      activity: c.intent.activityLabel,
      startTime: time ? c.intent.startTime : null,
      door,
      transport: keep.includes('transport') ? (c.adjustments?.transport ?? null) : null,
    },
    notes: event ? [`« ${p.event!.title} » était un événement daté : choisissez une nouvelle heure.`] : [],
  };
}

async function availability(ids: string[]) {
  const found = await prisma.place.findMany({ where: { id: { in: ids }, ...demoFilter() }, select: { id: true } });
  return new Set(found.map((p) => p.id));
}
const view = (c: TemplateContent, available: boolean, notes: string[] = []) => ({
  ...c, available, notCopied: NEVER,
  notes: available ? notes : [...notes, 'Ce lieu n’est plus dans UNLIMITED : choisissez-en un autre.'],
});
const contentOf = (r: { content: Prisma.JsonValue }) => r.content as unknown as TemplateContent;
const json = (v: unknown) => v as Prisma.InputJsonValue;
const param = (req: { params: Record<string, string> }) => z.string().uuid().parse(req.params.id);
async function planOf(userId: string, id: string) {
  const plan = await prisma.plan.findFirst({ where: { id, userId }, select: { content: true } });
  if (!plan) throw notFound('Plan');
  return plan.content as unknown as PlanContent;
}

/** « Refaire cette sortie » : rien n'est enregistré, la nouvelle date reste à choisir. */
outingTemplatesRouter.get('/from-plan/:id', ah(async (req, res) => {
  const { content, notes } = fromPlan(await planOf(uid(req), param(req)));
  res.json(view(content, (await availability([content.placeId])).has(content.placeId), notes));
}));
outingTemplatesRouter.get('/', ah(async (req, res) => {
  const rows = await prisma.outingTemplate.findMany({ where: { userId: uid(req) }, orderBy: { updatedAt: 'desc' } });
  const ok = await availability(rows.map((r) => contentOf(r).placeId));
  res.json({ items: rows.map((r) => ({ id: r.id, ...view(contentOf(r), ok.has(contentOf(r).placeId)) })) });
}));
outingTemplatesRouter.post('/', ah(async (req, res) => {
  const userId = uid(req);
  const b = templateSchema.parse(req.body);
  const { content, notes } = fromPlan(await planOf(userId, b.planId), b.keep);
  if ((await prisma.outingTemplate.count({ where: { userId } })) >= MAX_TEMPLATES) throw new HttpError(409, 'too_many_templates', `Vous avez déjà ${MAX_TEMPLATES} modèles : effacez-en un d’abord`);
  const saved = { ...content, name: b.name ?? content.name };
  const r = await prisma.outingTemplate.create({ data: { userId, content: json(saved) } });
  res.status(201).json({ id: r.id, ...view(saved, (await availability([saved.placeId])).has(saved.placeId), notes) });
}));
outingTemplatesRouter.patch('/:id', ah(async (req, res) => {
  const where = { id: param(req), userId: uid(req) };
  const { name: n } = templateNameSchema.parse(req.body);
  const r = await prisma.outingTemplate.findFirst({ where });
  if (!r) throw notFound('Modèle');
  const content = { ...contentOf(r), name: n };
  await prisma.outingTemplate.updateMany({ where, data: { content: json(content) } });
  res.json({ id: r.id, ...view(content, (await availability([content.placeId])).has(content.placeId)) });
}));
outingTemplatesRouter.delete('/:id', ah(async (req, res) => {
  const r = await prisma.outingTemplate.deleteMany({ where: { id: param(req), userId: uid(req) } });
  if (!r.count) throw notFound('Modèle');
  res.status(204).end();
}));
