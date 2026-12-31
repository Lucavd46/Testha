import type { Prisma } from '@prisma/client';
import { Router } from 'express';
import { z } from 'zod';
import { requireAuth, uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import { prisma } from '../../lib/prisma';
import { localDateStr } from '../../lib/tz';
import type { PlanContent } from '../planner/engine';
import type { Live } from './live';

/**
 * F14 : bilan facultatif d'une sortie, privé par défaut.
 *
 *  - trois gestes : ce qui a marché, un obstacle éventuel, le temps de trajet ; chacun peut rester vide ;
 *  - rien n'est publié d'ici : « Signaler une information » est une autre action, avec son propre aperçu ;
 *  - la marge personnelle n'existe qu'avec accord, après trois réponses, et la personne la valide.
 */
export const outingReviewsRouter = Router();
outingReviewsRouter.use(requireAuth);

const DAY = 86_400_000;
/** On propose un bilan pendant une semaine, pas plus. */
const ASK_DAYS = 7;
export const MARGIN_MIN_REVIEWS = 3;
const MARGIN_MAX_REVIEWS = 10;
const MARGIN_MAX_MINUTES = 60;

export const WORKED = ['place', 'access', 'toilet', 'transport', 'company', 'timing'] as const;
export const OBSTACLES = ['none', 'access', 'toilet', 'transport', 'crowd', 'fatigue', 'other'] as const;
export const reviewSchema = z
  .object({
    worked: z.array(z.enum(WORKED)).max(WORKED.length).optional(),
    obstacle: z.enum(OBSTACLES).nullable().optional(),
    /** Minutes de trajet en plus ; 0 : comme prévu ; null : pas de réponse. */
    extraMinutes: z.number().int().min(0).max(240).nullable().optional(),
    note: z.string().trim().max(1000).nullable().optional(),
  })
  .strict();
export const reviewSettingsSchema = z.object({ askReview: z.boolean().optional(), marginConsent: z.boolean().optional() }).strict();
export const marginSchema = z.object({ minutes: z.number().int().min(5).max(MARGIN_MAX_MINUTES) }).strict();

interface ReviewContent {
  place: string;
  day: string;
  worked: (typeof WORKED)[number][];
  obstacle: (typeof OBSTACLES)[number] | null;
  extraMinutes: number | null;
  note: string | null;
}
const json = (v: unknown) => v as Prisma.InputJsonValue;

/** Sortie validée et terminée : la sienne, déjà rentrée ou close. */
async function finished(userId: string, planId: string, now: Date) {
  const plan = await prisma.plan.findFirst({ where: { id: planId, userId }, include: { outingSession: { select: { state: true, content: true } } } });
  if (!plan) throw notFound('Plan');
  const c = plan.content as unknown as PlanContent;
  const over = plan.outingSession?.state === 'ENDED' || (c.window && new Date(c.window.homeArrival) <= now);
  if (plan.status !== 'CONFIRMED' || !c.window || !c.place || !over) throw new HttpError(409, 'not_finished', 'Le bilan se fait après une sortie validée');
  return { plan, c, live: plan.outingSession?.content as unknown as (Live & { arrivalGapMinutes?: number }) | undefined };
}
const headOf = (c: PlanContent) => ({ place: c.place!.name, day: localDateStr(new Date(c.window!.start), c.timeZone ?? 'Europe/Paris') });

export async function pendingReview(userId: string, now = new Date()) {
  const settings = await prisma.outingSettings.findUnique({ where: { userId } });
  if (settings && !settings.askReview) return null;
  const rows = await prisma.plan.findMany({
    where: { userId, status: 'CONFIRMED', outingReview: null, date: { gte: new Date(now.getTime() - ASK_DAYS * DAY), lte: now } },
    orderBy: { date: 'desc' }, take: 5, include: { outingSession: { select: { state: true } } },
  });
  for (const p of rows) {
    const c = p.content as unknown as PlanContent;
    if (!c.window || !c.place) continue;
    if (p.outingSession?.state === 'ENDED' || (p.outingSession?.state !== 'ACTIVE' && new Date(c.window.homeArrival) <= now)) return { planId: p.id, ...headOf(c) };
  }
  return null;
}

/** Écart mesuré à l'arrivée, seulement avec accord : des minutes, jamais une heure ni un lieu. */
export async function arrivalGap(userId: string, plannedHome: string | null, now: Date) {
  if (!plannedHome) return null;
  const s = await prisma.outingSettings.findUnique({ where: { userId }, select: { marginConsentAt: true } });
  if (!s?.marginConsentAt) return null;
  const gap = Math.round((now.getTime() - new Date(plannedHome).getTime()) / 60_000);
  // Dernière étape cochée le lendemain : ce n'est pas un retard.
  return gap > 240 ? null : Math.max(0, gap);
}

/**
 * Marge proposée : assez pour trois sorties sur quatre, arrondie aux 5 minutes.
 * Une seule sortie très en retard ne la fait pas exploser.
 */
export function marginFrom(gaps: number[]) {
  if (gaps.length < MARGIN_MIN_REVIEWS) return null;
  const sorted = [...gaps].sort((a, b) => a - b);
  const at = sorted[Math.ceil(sorted.length * 0.75) - 1];
  return Math.min(MARGIN_MAX_MINUTES, Math.ceil(at / 5) * 5);
}

export async function marginState(userId: string) {
  const s = await prisma.outingSettings.findUnique({ where: { userId } });
  const consent = !!s?.marginConsentAt;
  let gaps: number[] = [];
  if (consent) {
    const rows = await prisma.outingReview.findMany({ where: { userId, state: 'DONE', ...(s.marginResetAt ? { createdAt: { gt: s.marginResetAt } } : {}) }, orderBy: { createdAt: 'desc' }, take: 50 });
    gaps = rows.map((r) => (r.content as unknown as ReviewContent).extraMinutes).filter((m): m is number => m != null).slice(0, MARGIN_MAX_REVIEWS);
  }
  const computed = marginFrom(gaps);
  const suggestion = computed && computed !== s?.marginMinutes ? computed : null;
  const covered = suggestion ? gaps.filter((g) => g <= suggestion).length : 0;
  return {
    askReview: s?.askReview ?? true,
    marginConsent: consent,
    marginMinutes: s?.marginMinutes ?? null,
    suggestion,
    basis: gaps,
    missing: consent ? Math.max(0, MARGIN_MIN_REVIEWS - gaps.length) : null,
    explanation: !consent
      ? 'Aucun calcul sans votre accord.'
      : gaps.length < MARGIN_MIN_REVIEWS
        ? `Encore ${MARGIN_MIN_REVIEWS - gaps.length} réponse${MARGIN_MIN_REVIEWS - gaps.length > 1 ? 's' : ''} sur le temps de trajet avant de proposer une marge.`
        : suggestion
          ? `${suggestion} min de plus auraient suffi pour ${covered} de vos ${gaps.length} dernières sorties.`
          : computed
            ? 'Votre marge correspond à vos dernières sorties.'
            : 'Vos derniers trajets ont pris le temps prévu : aucune marge à ajouter.',
  };
}
/** Marge acceptée, et date depuis laquelle les anciens réglages ne comptent plus. */
export const personalMargin = (userId: string) => prisma.outingSettings.findUnique({ where: { userId }, select: { marginMinutes: true, marginResetAt: true } });

const planParam = (req: { params: Record<string, string> }) => z.string().uuid().parse(req.params.planId);
const reviewView = (r: { planId: string; content: Prisma.JsonValue; createdAt: Date }) => ({ planId: r.planId, createdAt: r.createdAt, ...(r.content as unknown as ReviewContent) });
type SettingsData = { askReview?: boolean; marginConsentAt?: Date | null; marginMinutes?: number | null; marginResetAt?: Date | null };
const setSettings = (userId: string, data: SettingsData) => prisma.outingSettings.upsert({ where: { userId }, create: { ...data, userId }, update: data });

outingReviewsRouter.get('/', ah(async (req, res) => {
  const rows = await prisma.outingReview.findMany({ where: { userId: uid(req), state: 'DONE' }, orderBy: { createdAt: 'desc' }, take: 50 });
  res.json({ items: rows.map(reviewView) });
}));
outingReviewsRouter.get('/pending', ah(async (req, res) => { res.json({ review: await pendingReview(uid(req)) }); }));
outingReviewsRouter.get('/settings', ah(async (req, res) => { res.json(await marginState(uid(req))); }));
outingReviewsRouter.put('/settings', ah(async (req, res) => {
  const b = reviewSettingsSchema.parse(req.body);
  await setSettings(uid(req), {
    ...(b.askReview === undefined ? {} : { askReview: b.askReview }),
    // Retirer l'accord efface la marge : elle n'a plus de raison d'être.
    ...(b.marginConsent === undefined ? {} : b.marginConsent ? { marginConsentAt: new Date() } : { marginConsentAt: null, marginMinutes: null, marginResetAt: new Date() }),
  });
  res.json(await marginState(uid(req)));
}));
/** Valide la marge que l'écran montre : si le calcul a changé entre-temps, on relit d'abord. */
outingReviewsRouter.post('/margin', ah(async (req, res) => {
  const { minutes } = marginSchema.parse(req.body);
  const s = await marginState(uid(req));
  if (s.marginMinutes !== minutes) {
    if (s.suggestion !== minutes) throw new HttpError(409, 'suggestion_changed', 'La marge proposée a changé : relisez-la');
    await setSettings(uid(req), { marginMinutes: minutes });
  }
  res.json(await marginState(uid(req)));
}));
outingReviewsRouter.delete('/margin', ah(async (req, res) => {
  await setSettings(uid(req), { marginMinutes: null, marginResetAt: new Date() });
  res.json(await marginState(uid(req)));
}));

outingReviewsRouter.get('/:planId', ah(async (req, res) => {
  const { plan, c, live } = await finished(uid(req), planParam(req), new Date());
  const r = await prisma.outingReview.findUnique({ where: { planId: plan.id } });
  const rides = (live?.steps ?? c.door?.segments ?? []).flatMap((s) => (s.ride ? [s.ride.from, s.ride.to] : []));
  const legs = [c.travel?.method === 'calculated' ? c.travel : null].flatMap((t) => (t ? [t.outbound, t.inbound, t.lateInbound] : [])).flatMap((j) => j?.legs ?? []);
  const stops = new Map(legs.flatMap((l) => (l.kind === 'ride' ? [[l.from.id, l.from.name], [l.to.id, l.to.name]] as const : [])).filter(([k]) => !rides.length || rides.includes(k)));
  res.json({
    ...headOf(c),
    planId: plan.id,
    placeId: c.place!.virtualVenue ? null : c.place!.placeId,
    review: r?.state === 'DONE' ? reviewView(r) : null,
    /** Écart mesuré avec accord, à confirmer par la personne. */
    measuredMinutes: live?.arrivalGapMinutes ?? null,
    /** Arrêts empruntés, pour un signalement de trajet. L'arrêt habituel n'y figure pas : il situerait le domicile. */
    stops: [...stops].filter(([k]) => c.travel?.method !== 'calculated' || ![c.travel.homeStop.id, c.travel.returnStop?.id].includes(k)).map(([id, name]) => ({ id, name })),
  });
}));
outingReviewsRouter.put('/:planId', ah(async (req, res) => {
  const b = reviewSchema.parse(req.body);
  const { plan, c } = await finished(uid(req), planParam(req), new Date());
  const content: ReviewContent = { ...headOf(c), worked: [...new Set(b.worked ?? [])], obstacle: b.obstacle ?? null, extraMinutes: b.extraMinutes ?? null, note: b.note || null };
  const data = { state: 'DONE' as const, content: json(content) };
  const r = await prisma.outingReview.upsert({ where: { planId: plan.id }, create: { userId: uid(req), planId: plan.id, ...data }, update: data });
  res.json(reviewView(r));
}));
/** « Pas cette fois » : on ne redemande pas pour cette sortie. */
outingReviewsRouter.post('/:planId/skip', ah(async (req, res) => {
  const { plan } = await finished(uid(req), planParam(req), new Date());
  await prisma.outingReview.upsert({ where: { planId: plan.id }, create: { userId: uid(req), planId: plan.id, state: 'SKIPPED', content: {} }, update: {} });
  res.status(204).end();
}));
/** Efface le contenu ; la sortie n'est pas redemandée. */
outingReviewsRouter.delete('/:planId', ah(async (req, res) => {
  const r = await prisma.outingReview.updateMany({ where: { planId: planParam(req), userId: uid(req) }, data: { state: 'SKIPPED', content: {} } });
  if (!r.count) throw notFound('Bilan');
  res.status(204).end();
}));
