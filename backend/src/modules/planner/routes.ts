import { visiblePlan } from '../../lib/catalogue';
import { createHash } from 'node:crypto';
import { Router } from 'express';
import { z } from 'zod';
import type { Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { ah, HttpError, notFound } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { getFullProfile } from '../profile/service';
import { buildPlan, planTitle, type BuildOptions, type PlanContent } from './engine';
import { findFallbacks, ISSUES, replacedPlanIds } from './fallback';
import { DEFAULT_TZ, localDateStr } from '../../lib/tz';
import { helpLeft } from '../help/service';
import { doorInZone } from './doorToDoor';
import { endSession } from '../outing/session';
import { addAnswer, answerSchema, answerUpdateSchema, questionsFor, removeAnswer, updateAnswer } from './questions';
import { outingIntentSchema, understand } from './outingIntent';
import { checkOuting, outingCheckSchema, outingSaveSchema, saveOuting } from './outingCheck';
import { eventVisibility } from '../events/routes';
import { reasonLabel } from '../places/accessibility';

export const plannerRouter = Router();

/** Lignes de checklist dérivées du plan : actions à faire et affaires à préparer. Identifiant stable = hash du texte. */
export function checklistItems(c: PlanContent, done: Record<string, boolean> = {}) {
  const items: Array<{ id: string; stepId: string; label: string; kind: 'action' | 'prepare'; done: boolean }> = [];
  for (const step of c.steps ?? []) {
    const lines: Array<[string, 'action' | 'prepare']> = [
      ...step.userActions.map((l) => [l, 'action'] as [string, 'action']),
      ...(step.id === 'preparation' ? step.details.map((l) => [l, 'prepare'] as [string, 'prepare']) : []),
    ];
    for (const [label, kind] of lines) {
      const id = createHash('sha256').update(`${step.id}|${label}`).digest('hex').slice(0, 12);
      if (!items.some((i) => i.id === id)) items.push({ id, stepId: step.id, label, kind, done: done[id] === true });
    }
  }
  return items;
}

export const serialize = (p: { id: string; intent: string; status: string; title: string; date: Date; content: unknown; createdAt: Date; checklist?: unknown; replacesId?: string | null; locks?: string[] }) => {
  const content = p.content as PlanContent;
  return {
    id: p.id,
    intent: p.intent,
    status: p.status,
    title: p.title,
    date: p.date,
    createdAt: p.createdAt,
    /** Plan d'origine, gardé tel quel jusqu'à la validation de cette solution de repli. */
    replacesId: p.replacesId ?? null,
    /** Ce que la personne ne veut pas voir changer. */
    locks: p.locks ?? [],
    content: content.door ? { ...content, door: doorInZone(content.door, content.timeZone ?? DEFAULT_TZ) } : content,
    checklist: checklistItems(content, (p.checklist ?? {}) as Record<string, boolean>),
  };
};

export async function createPlan(userId: string, intent: string, forcePlaceId?: string, cultureEventId?: string) {
  const profile = await getFullProfile(userId);
  const content = await buildPlan(userId, intent, profile, { forcePlaceId, cultureEventId });
  if (cultureEventId && !content.cultureEvent) throw notFound('Événement');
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
    const body = z
      .object({ intent: z.string().trim().min(3, 'Décrivez votre envie').max(500).optional(), cultureEventId: z.string().uuid().optional() })
      .refine((b) => b.intent || b.cultureEventId, 'Décrivez votre envie')
      .parse(req.body);
    if (body.cultureEventId) {
      const e = await prisma.cultureEvent.findFirst({ where: { id: body.cultureEventId, ...eventVisibility() }, select: { title: true } });
      if (!e) throw notFound('Événement');
      return res.status(201).json(await createPlan(uid(req), body.intent ?? `Organiser ma sortie : ${e.title}`, undefined, body.cultureEventId));
    }
    res.status(201).json(await createPlan(uid(req), body.intent!));
  }),
);

plannerRouter.get(
  '/plans',
  ah(async (req, res) => {
    const plans = await prisma.plan.findMany({ where: { userId: uid(req), status: { not: 'CANCELLED' } }, orderBy: { date: 'asc' }, take: 50 });
    res.json({ items: plans.filter(visiblePlan).map(serialize) });
  }),
);

/** SEUIL : ce que l'app a compris d'une envie, et trois choix au plus. Lecture seule. */
plannerRouter.post(
  '/outing-intents',
  ah(async (req, res) => {
    res.json(await understand(uid(req), outingIntentSchema.parse(req.body)));
  }),
);

/** « Vérifier ma sortie » : aller et retour porte à porte. Lecture seule. */
plannerRouter.post(
  '/outing-checks',
  ah(async (req, res) => {
    res.json((await checkOuting(uid(req), outingCheckSchema.parse(req.body))).answer);
  }),
);

/** Garde la proposition choisie : un brouillon, jamais une réservation ni un ajout au planning. */
plannerRouter.post(
  '/outing-checks/save',
  ah(async (req, res) => {
    res.status(201).json(serialize(await saveOuting(uid(req), outingSaveSchema.parse(req.body))));
  }),
);

async function own(userId: string, id: string) {
  const plan = await prisma.plan.findFirst({ where: { id, userId } });
  if (!plan || !visiblePlan(plan)) throw notFound('Plan');
  return plan;
}

/**
 * Plan validé et à venir : ce qui s'est dégradé depuis la validation (lieu, besoins, signalements, trajet, planning).
 * Le plan enregistré n'est pas modifié ; la personne décide.
 */
async function planAlerts(plan: Awaited<ReturnType<typeof own>>): Promise<{ alerts: string[]; fresh: PlanContent | null }> {
  const shown = plan.content as unknown as PlanContent;
  if (plan.status !== 'CONFIRMED' || !shown.place || !shown.window || new Date(shown.window.start) <= new Date()) return { alerts: [], fresh: null };
  // Pendant la préparation, l'heure « déjà passée » n'est pas un changement.
  const now = new Date(Math.min(Date.now(), new Date(shown.window.prepStart).getTime()));
  const fresh = await buildPlan(plan.userId, plan.intent, await getFullProfile(plan.userId), { ...confirmOptions(shown), now, onlyForced: true, ignorePlanIds: [plan.id] });
  if (!fresh.place) return { alerts: fresh.feasibilityReasons, fresh: null };
  const rank = { met: 0, unknown: 1, unmet: 2 };
  const before = new Map(shown.place.needs.map((n) => [n.need, n.result]));
  const alerts = fresh.place.needs
    .filter((n) => rank[n.result] > rank[before.get(n.need) ?? 'met'])
    .map((n) => `${n.label} : ${n.result === 'unmet' ? 'non satisfait' : `à confirmer${n.reason ? ` (${reasonLabel(n.reason)})` : ''}`} depuis la validation.`);
  if (fresh.place.accessLevel === 'not_accessible' && shown.place.accessLevel !== 'not_accessible') alerts.push(`${fresh.place.name} : non accessible selon les dernières informations.`);
  // Un plan validé avant cette version n'a pas la liste des raisons à comparer.
  if (shown.needReasons) {
    const known = new Set([...shown.feasibilityReasons, ...shown.feasibilityReasons.map(withoutBrackets)]);
    // Une règle ajoutée depuis n'est pas un changement du lieu ou du trajet.
    const ignored = new Set([...fresh.needReasons!, ...(shown.findings ? [] : fresh.newRuleReasons!)]);
    alerts.push(...fresh.feasibilityReasons.filter((r) => !ignored.has(r) && !known.has(r)));
  }
  return { alerts, fresh };
}

/** Plans validés avant la vague 8 : « 2 obstacle(s) signalé(s) » s'écrit maintenant « 2 obstacles signalés ». */
function withoutBrackets(reason: string) {
  const n = reason.match(/^(\d+) /);
  // Sans nombre en tête (« Signalement(s) en cours… : a, b. »), on compte la liste.
  const many = n ? Number(n[1]) > 1 : (reason.split(' : ')[1] ?? '').includes(',');
  return reason.replaceAll('(s)', many ? 's' : '');
}

plannerRouter.get(
  '/plans/:id',
  ah(async (req, res) => {
    const plan = await own(uid(req), z.string().uuid().parse(req.params.id));
    const { alerts, fresh } = await planAlerts(plan);
    const shown = serialize(plan);
    // Constats à jour (une réponse notée depuis la validation) ; lieu, horaires et étapes validés restent ceux du plan.
    if (fresh && shown.content.findings) shown.content = { ...shown.content, findings: fresh.findings, headline: fresh.headline };
    res.json({ ...shown, alerts });
  }),
);

/** Un brouillon tient compte tout de suite d'une réponse notée ; un plan validé n'est jamais réécrit. */
export async function refreshDraft(userId: string, plan: Awaited<ReturnType<typeof own>>) {
  const shown = plan.content as unknown as PlanContent;
  if (plan.status !== 'DRAFT' || !shown.place || plan.date <= new Date()) return;
  const content = await buildPlan(userId, plan.intent, await getFullProfile(userId), { ...confirmOptions(shown), ignorePlanIds: [plan.id, ...(await replacedPlanIds(userId, plan))] });
  if (content.place) await prisma.plan.updateMany({ where: { id: plan.id, userId, status: 'DRAFT', updatedAt: plan.updatedAt }, data: { content: content as unknown as Prisma.InputJsonValue } });
}

const planParam = (req: { params: Record<string, string> }) => z.string().uuid().parse(req.params.id);
const answerParam = (req: { params: Record<string, string> }) => z.string().uuid().parse(req.params.answerId);

/** « Que demander au lieu ? » : trois questions, un texte à relire, et les notes privées de la personne. */
plannerRouter.get('/plans/:id/questions', ah(async (req, res) => { res.json(await questionsFor(uid(req), await own(uid(req), planParam(req)))); }));
plannerRouter.post(
  '/plans/:id/answers',
  ah(async (req, res) => {
    const userId = uid(req);
    const plan = await own(userId, planParam(req));
    await addAnswer(userId, plan, answerSchema.parse(req.body));
    await refreshDraft(userId, plan);
    res.status(201).json(await questionsFor(userId, await own(userId, plan.id)));
  }),
);
plannerRouter.put(
  '/plans/:id/answers/:answerId',
  ah(async (req, res) => {
    const userId = uid(req);
    const plan = await own(userId, planParam(req));
    await updateAnswer(userId, plan, answerParam(req), answerUpdateSchema.parse(req.body));
    await refreshDraft(userId, plan);
    res.json(await questionsFor(userId, await own(userId, plan.id)));
  }),
);
plannerRouter.delete(
  '/plans/:id/answers/:answerId',
  ah(async (req, res) => {
    const userId = uid(req);
    const plan = await own(userId, planParam(req));
    await removeAnswer(userId, plan, answerParam(req));
    await refreshDraft(userId, plan);
    res.json(await questionsFor(userId, await own(userId, plan.id)));
  }),
);

/** Recalcule le plan avec un autre lieu (alternative choisie par l'utilisateur). */
plannerRouter.post(
  '/plans/:id/replan',
  ah(async (req, res) => {
    const userId = uid(req);
    const plan = await own(userId, z.string().uuid().parse(req.params.id));
    if (plan.status !== 'DRAFT') throw new HttpError(409, 'not_draft', 'Seul un brouillon peut être recalculé');
    const { placeId } = z.object({ placeId: z.string().uuid() }).parse(req.body);
    if ((plan.content as unknown as PlanContent).cultureEvent) throw new HttpError(409, 'event_plan', 'Un plan d’événement garde son lieu : créez un autre plan pour changer de sortie');
    if (plan.locks.includes('place')) throw new HttpError(409, 'locked', 'Vous avez choisi de garder ce lieu : libérez-le dans « Modifier ce plan » pour en changer');
    const profile = await getFullProfile(userId);
    // L'intention enregistrée, pas le texte relu : « demain » ne glisse pas, et le choix fait après un imprévu reste.
    const shown = plan.content as unknown as PlanContent;
    const content = await buildPlan(userId, plan.intent, profile, { ...keptOptions(shown), forcePlaceId: placeId, ignorePlanIds: await replacedPlanIds(userId, plan) });
    // Verrou optimiste : si le plan a été validé, annulé ou recalculé entre-temps, on n'écrase rien.
    const r = await prisma.plan.updateMany({
      where: { id: plan.id, userId, status: 'DRAFT', updatedAt: plan.updatedAt },
      data: { content: content as unknown as Prisma.InputJsonValue, title: planTitle(content), date: new Date(content.window?.start ?? content.intent.date) },
    });
    if (!r.count) throw new HttpError(409, 'plan_changed', 'Le plan a été modifié entre-temps : rechargez-le', { plan: serialize(await own(userId, plan.id)) });
    res.json(serialize(await own(userId, plan.id)));
  }),
);

/** Ce qui doit rester identique entre l'affichage du plan et sa validation. */
export function planFingerprint(c: PlanContent) {
  return JSON.stringify({
    place: c.place?.placeId ?? null,
    event: c.place?.event?.id ?? null,
    // jsonb ne conserve pas l'ordre des clés : champs listés explicitement.
    window: c.window ? [c.window.prepStart, c.window.departure, c.window.start, c.window.end, c.window.homeArrival] : null,
    needs: (c.place?.needs ?? []).map((n) => `${n.need}:${n.result}:${n.essential ? 1 : 0}`).sort(),
    feasibility: c.feasibility,
    // Une nouvelle réserve (signalement, obstacle, niveau du lieu) doit être relue, même si le plan reste « à confirmer ».
    level: c.place?.accessLevel ?? null,
    reasons: c.feasibilityReasons,
    conflicts: c.conflictKeys ?? [],
  });
}

/** Recalcul d'un plan affiché : même lieu, même événement, même date. */
const keptOptions = (c: PlanContent): BuildOptions => ({
  intent: { ...c.intent, date: new Date(c.intent.date) },
  adjustments: c.adjustments,
});
const confirmOptions = (c: PlanContent): BuildOptions => ({
  ...keptOptions(c),
  forcePlaceId: c.place!.placeId,
  forceEventId: c.place!.event?.id ?? null,
  cultureEventId: c.cultureEvent?.id,
});

/**
 * Validation explicite par l'utilisateur : ajoute la sortie et les trajets à son planning.
 * Aucune réservation ni contact externe n'est effectué.
 *
 * - idempotente : une deuxième validation renvoie le plan déjà confirmé, sans doublon ;
 * - le plan est recalculé (besoins, signalements, conflits) : s'il a changé, rien n'est ajouté
 *   et la nouvelle version est renvoyée (409 plan_changed) pour relecture ;
 * - un plan bloqué (besoin indispensable incompatible, aucun lieu) ne peut pas être validé ;
 * - un plan « à confirmer » exige que l'utilisateur ait pris connaissance des points ouverts.
 */
plannerRouter.post(
  '/plans/:id/confirm',
  ah(async (req, res) => {
    const userId = uid(req);
    const { acknowledgeWarnings } = z.object({ acknowledgeWarnings: z.boolean().optional() }).parse(req.body ?? {});
    const plan = await own(userId, z.string().uuid().parse(req.params.id));
    if (plan.status === 'CONFIRMED') return res.json(serialize(plan));
    if (plan.status !== 'DRAFT') throw new HttpError(409, 'not_draft', 'Ce plan a été annulé');
    const shown = plan.content as unknown as PlanContent;
    if (!shown.window || !shown.place || shown.feasibility === 'blocked') {
      throw new HttpError(422, 'plan_blocked', 'Ce plan ne peut pas être ajouté en l’état', { reasons: shown.feasibilityReasons });
    }

    // Une sortie déjà commencée ne peut plus être ajoutée telle quelle au planning.
    if (new Date(shown.window.start) <= new Date()) {
      throw new HttpError(409, 'plan_expired', 'Ce plan concerne un horaire déjà passé : créez-en un nouveau');
    }
    // Solution de repli : le plan d'origine ne compte pas comme un conflit, et sort du planning en même temps que celui-ci y entre.
    const replaced = await replacedPlanIds(userId, plan);
    // Sorties déjà validées qui chevauchent ce créneau, comptées AVANT le recalcul :
    // une sortie validée ensuite (même pendant le recalcul) sera détectée dans la transaction.
    const overlapping = (db: Pick<typeof prisma, 'calendarEvent'>) =>
      db.calendarEvent.count({
        where: { userId, category: 'OUTING', planId: { notIn: [plan.id, ...replaced] }, startAt: { lt: new Date(shown.window!.end) }, endAt: { gt: new Date(shown.window!.start) } },
      });
    const seen = await overlapping(prisma);
    const profile = await getFullProfile(userId);
    const fresh = await buildPlan(userId, plan.intent, profile, { ...confirmOptions(shown), ignorePlanIds: replaced });
    if (planFingerprint(fresh) !== planFingerprint(shown)) {
      const updated = await prisma.plan.updateMany({
        where: { id: plan.id, userId, status: 'DRAFT' },
        data: { content: fresh as unknown as Prisma.InputJsonValue, title: planTitle(fresh), date: new Date(fresh.window?.start ?? fresh.intent.date) },
      });
      const current = await own(userId, plan.id);
      if (!updated.count) return res.json(serialize(current));
      throw new HttpError(409, 'plan_changed', 'Le plan a changé depuis son affichage : relisez-le avant de valider', { plan: serialize(current) });
    }
    if (fresh.feasibility === 'needs_confirmation' && !acknowledgeWarnings) {
      throw new HttpError(409, 'confirmation_required', 'Des points restent à confirmer : prenez-en connaissance avant de valider', {
        reasons: fresh.feasibilityReasons,
      });
    }

    const w = fresh.window!;
    const place = fresh.place!;
    const location = `${place.name}, ${place.address}`;
    const result = await prisma.$transaction(async (tx) => {
      // Sérialise les validations d'un même compte : deux plans validés en même temps ne peuvent pas
      // occuper le même créneau sans que l'un d'eux soit relu.
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext(${userId}))`;
      if ((await overlapping(tx)) > seen) {
        throw new HttpError(409, 'plan_changed', 'Une autre sortie vient d’être validée sur ce créneau : relisez le plan', { plan: serialize(plan) });
      }
      // Verrou optimiste : une seule requête concurrente passe de DRAFT à CONFIRMED.
      // Condition sur updatedAt : si le plan a été recalculé (alternative choisie) pendant la vérification,
      // on ne valide pas une version que l'utilisateur n'a pas relue.
      const r = await tx.plan.updateMany({ where: { id: plan.id, userId, status: 'DRAFT', updatedAt: plan.updatedAt }, data: { status: 'CONFIRMED' } });
      if (!r.count) {
        const cur = await tx.plan.findUniqueOrThrow({ where: { id: plan.id } });
        if (cur.status === 'DRAFT') throw new HttpError(409, 'plan_changed', 'Le plan a changé depuis son affichage : relisez-le avant de valider', { plan: serialize(cur) });
        return cur;
      }
      if (replaced.length) {
        await tx.plan.updateMany({ where: { id: { in: replaced }, userId }, data: { status: 'CANCELLED' } });
        await tx.calendarEvent.deleteMany({ where: { planId: { in: replaced }, userId } });
        await endSession(tx, { planId: { in: replaced }, userId });
        // L'aide demandée pour la sortie d'origine suit la nouvelle version, si elle a lieu le même jour. Sinon elle sera signalée.
        const day = (d: Date) => localDateStr(d, fresh.timeZone ?? DEFAULT_TZ);
        const same = (await tx.plan.findMany({ where: { id: { in: replaced }, userId }, select: { id: true, date: true } })).filter((p) => day(p.date) === day(plan.date));
        await tx.helpNeed.updateMany({ where: { userId, planId: { in: same.map((p) => p.id) } }, data: { planId: plan.id } });
      }
      await tx.calendarEvent.createMany({
        data: [
          // Un seul rappel par sortie, avant le départ : aux délais choisis par la personne, comme pour ses autres rendez-vous.
          { userId, planId: plan.id, category: 'TRANSPORT', title: `Trajet aller — ${place.name}`, startAt: new Date(w.departure), endAt: new Date(w.start), location, reminderMinutes: profile.sensitive.life.defaultReminderMinutes },
          { userId, planId: plan.id, category: 'OUTING', title: plan.title, startAt: new Date(w.start), endAt: new Date(w.end), location, notes: 'Créé par Freedom Planner' },
          { userId, planId: plan.id, category: 'TRANSPORT', title: 'Trajet retour', startAt: new Date(w.end), endAt: new Date(w.homeArrival) },
        ],
      });
      return tx.plan.findUniqueOrThrow({ where: { id: plan.id } });
    });
    if (result.status !== 'CONFIRMED') throw new HttpError(409, 'not_draft', 'Ce plan a été annulé');
    res.json(serialize(result));
  }),
);

export const fallbackSchema = z.object({ issues: z.array(z.enum(ISSUES)).min(1, 'Indiquez ce qui ne va pas').max(3) });
export const fallbackApplySchema = fallbackSchema.extend({ solutionId: z.string().regex(/^[0-9a-f]{12}$/) });

/** « Un imprévu ? » : solutions tirées des données déjà en base. Lecture seule : rien n'est modifié. */
plannerRouter.post(
  '/plans/:id/fallbacks',
  ah(async (req, res) => {
    const userId = uid(req);
    const plan = await own(userId, z.string().uuid().parse(req.params.id));
    const { solutions, ...rest } = await findFallbacks(userId, plan, fallbackSchema.parse(req.body).issues);
    res.json({ ...rest, solutions: solutions.map(({ content: _c, intentText: _t, options: _o, ...s }) => s) });
  }),
);

/** Choix explicite d'une solution : un brouillon à relire. Le plan d'origine et le planning ne changent qu'à sa validation. */
plannerRouter.post(
  '/plans/:id/fallbacks/apply',
  ah(async (req, res) => {
    const userId = uid(req);
    const plan = await own(userId, z.string().uuid().parse(req.params.id));
    const { issues, solutionId } = fallbackApplySchema.parse(req.body);
    const found = (await findFallbacks(userId, plan, issues)).solutions.find((s) => s.id === solutionId);
    if (!found) throw new HttpError(409, 'solution_gone', 'Cette solution n’est plus possible : regardez les solutions à jour');
    // Recalcul complet : le brouillon montre aussi ses propres alternatives.
    const content = await buildPlan(userId, found.intentText, await getFullProfile(userId), { ...found.options, onlyForced: false });
    const [, draft] = await prisma.$transaction([
      // Un seul brouillon de repli à la fois pour un même plan.
      prisma.plan.deleteMany({ where: { userId, replacesId: plan.id, status: 'DRAFT' } }),
      prisma.plan.create({
        data: {
          userId,
          intent: found.intentText,
          title: planTitle(content),
          date: new Date(content.window?.start ?? content.intent.date),
          content: content as unknown as Prisma.InputJsonValue,
          replacesId: plan.id,
        },
      }),
    ]);
    res.status(201).json(serialize(draft));
  }),
);

/** Coche / décoche une ligne de checklist. Persistant, y compris après un recalcul (même texte = même ligne). */
plannerRouter.put(
  '/plans/:id/checklist/:itemId',
  ah(async (req, res) => {
    const userId = uid(req);
    const plan = await own(userId, z.string().uuid().parse(req.params.id));
    const itemId = z.string().regex(/^[0-9a-f]{12}$/).parse(req.params.itemId);
    const { done } = z.object({ done: z.boolean() }).parse(req.body);
    if (plan.status === 'CANCELLED') throw new HttpError(409, 'cancelled', 'Ce plan a été annulé');
    if (!checklistItems(plan.content as unknown as PlanContent).some((i) => i.id === itemId)) throw notFound('Ligne de checklist');
    // Mise à jour atomique de la clé JSON (pas de perte si deux cases sont cochées en même temps).
    await prisma.$executeRaw`UPDATE "Plan" SET checklist = jsonb_set(checklist, ARRAY[${itemId}]::text[], to_jsonb(${done}::boolean), true), "updatedAt" = now() WHERE id = ${plan.id} AND "userId" = ${userId}`;
    res.json(serialize(await own(userId, plan.id)));
  }),
);

plannerRouter.post(
  '/plans/:id/cancel',
  ah(async (req, res) => {
    const userId = uid(req);
    const plan = await own(userId, z.string().uuid().parse(req.params.id));
    const updated = await prisma.$transaction(async (tx) => {
      await tx.calendarEvent.deleteMany({ where: { planId: plan.id, userId } });
      await endSession(tx, { planId: plan.id, userId });
      return tx.plan.update({ where: { id: plan.id }, data: { status: 'CANCELLED' } });
    });
    const { timeZone } = await getFullProfile(userId);
    res.json({ ...serialize(updated), helpLeft: await helpLeft(prisma, userId, timeZone, new Date(), plan.id) });
  }),
);
