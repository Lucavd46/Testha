import { Router } from 'express';
import { z } from 'zod';
import { prisma, type Tx } from '../../lib/prisma';
import { ah, HttpError, notFound } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { LOCAL_DATE_RE, localDateStr } from '../../lib/tz';
import { assertNeedsConsent } from '../profile/consent';
import { DOCUMENT_STORAGE, GUIDE, guideFor } from './guide';
import { autoDeadlines } from './deadlines';
import { caseLists, pieceDeadlines } from './pieces';
import { draftLetter, LETTER_TEMPLATES } from './letters';

/**
 * Freedom Admin : suivi personnel des démarches (MDPH, AAH, PCH, RQTH, CMI…).
 * Tout est privé (jamais partagé, ni dans Together ni dans le Freedom Pass), chiffré au repos,
 * et aucun fichier n'est reçu : les copies restent sur le téléphone (voir pieces.ts).
 */
export const adminRouter = Router();

// Une démarche révèle un handicap : rien ne s'enregistre sans accord. Lire et effacer restent toujours possibles.
adminRouter.use(ah(async (req, _res, next) => {
  if (!['GET', 'HEAD', 'DELETE'].includes(req.method)) await assertNeedsConsent(uid(req));
  next();
}));

const KINDS = ['MDPH', 'AAH', 'PCH', 'RQTH', 'CMI', 'OTHER'] as const;
const STATUSES = ['TO_PREPARE', 'SUBMITTED', 'IN_REVIEW', 'DECIDED', 'APPEAL', 'CLOSED'] as const;
const localDate = z.string().regex(LOCAL_DATE_RE, 'Date attendue au format AAAA-MM-JJ');
const text = (max: number) => z.string().trim().max(max);

export const adminCaseSchema = z.object({
  kind: z.enum(KINDS),
  title: text(80).min(1).optional(),
  status: z.enum(STATUSES).default('TO_PREPARE'),
  organism: text(120).nullable().optional(),
  reference: text(60).nullable().optional(),
  notes: text(2000).nullable().optional(),
  submittedOn: localDate.nullable().optional(),
  decidedOn: localDate.nullable().optional(),
  rightsEndOn: localDate.nullable().optional(),
});
export const adminCaseUpdateSchema = adminCaseSchema.partial().omit({ kind: true });
export const adminChecklistSchema = z.object({ key: z.string().min(1).max(40), done: z.boolean() });
export const adminDeadlineSchema = z.object({ label: text(120).min(1), dueOn: localDate, remindDays: z.array(z.number().int().min(0).max(90)).max(4).default([7, 1]) });
export const adminDeadlineUpdateSchema = z.object({ done: z.boolean() });
export const adminNoteSchema = z.object({ note: text(1000).min(1) });
export const adminLetterSchema = z.object({ template: z.enum(LETTER_TEMPLATES) });
export const adminUpcomingSchema = z.object({ days: z.coerce.number().int().min(1).max(365).default(60) });

export const STATUS_FR: Record<(typeof STATUSES)[number], string> = {
  TO_PREPARE: 'À préparer',
  SUBMITTED: 'Déposé',
  IN_REVIEW: 'En cours d’instruction',
  DECIDED: 'Décision reçue',
  APPEAL: 'Recours en cours',
  CLOSED: 'Terminé',
};

export async function ownCase(userId: string, id: string) {
  const c = await prisma.adminCase.findFirst({ where: { id, userId } });
  if (!c) throw notFound('Démarche');
  return c;
}

/** Recalcule les échéances automatiques ; celles déjà faites sont conservées, les obsolètes supprimées. */
export async function syncAuto(tx: Tx, c: Parameters<typeof autoDeadlines>[0] & { id: string }) {
  const wanted = [...autoDeadlines(c), ...(await pieceDeadlines(tx, c))];
  const keys = wanted.map((w) => w.autoKey);
  await tx.adminDeadline.deleteMany({ where: { caseId: c.id, auto: true, doneAt: null, autoKey: { notIn: keys } } });
  for (const w of wanted) {
    const existing = await tx.adminDeadline.findUnique({ where: { caseId_autoKey: { caseId: c.id, autoKey: w.autoKey } } });
    if (!existing) await tx.adminDeadline.create({ data: { caseId: c.id, auto: true, autoKey: w.autoKey, label: w.label, dueOn: w.dueOn } });
    else if (existing.dueOn !== w.dueOn) await tx.adminDeadline.update({ where: { id: existing.id }, data: { dueOn: w.dueOn, label: w.label, doneAt: null } });
  }
}

export async function fullCase(userId: string, id: string) {
  const c = await prisma.adminCase.findFirst({
    where: { id, userId },
    include: { deadlines: { orderBy: { dueOn: 'asc' } }, history: { orderBy: { createdAt: 'desc' }, take: 100 } },
  });
  if (!c) throw notFound('Démarche');
  const g = guideFor(c.kind);
  const profile = await prisma.profile.findUnique({ where: { userId }, select: { timeZone: true } });
  const { official: checklist, mine, deposits } = await caseLists(c, localDateStr(new Date(), profile?.timeZone ?? 'Europe/Paris'));
  return {
    ...c,
    statusLabel: STATUS_FR[c.status],
    checklist,
    mine,
    deposits,
    checklistProgress: { done: checklist.filter((i) => i.done).length, required: checklist.filter((i) => i.required).length, requiredDone: checklist.filter((i) => i.required && i.done).length },
    guide: { name: g.name, short: g.short, facts: g.facts, renewal: g.renewal, sources: g.sources },
  };
}

adminRouter.get(
  '/guide',
  ah(async (_req, res) => {
    res.json({ items: GUIDE, statuses: STATUSES.map((s) => ({ key: s, label: STATUS_FR[s] })), documentStorage: DOCUMENT_STORAGE, letters: LETTER_TEMPLATES });
  }),
);

adminRouter.get(
  '/cases',
  ah(async (req, res) => {
    const rows = await prisma.adminCase.findMany({
      where: { userId: uid(req) },
      include: { deadlines: { where: { doneAt: null }, orderBy: { dueOn: 'asc' }, take: 1 } },
      orderBy: { updatedAt: 'desc' },
    });
    res.json({ items: rows.map(({ deadlines, checklist: _c, notes: _n, ...c }) => ({ ...c, statusLabel: STATUS_FR[c.status], nextDeadline: deadlines[0] ?? null })), documentStorage: DOCUMENT_STORAGE });
  }),
);

adminRouter.post(
  '/cases',
  ah(async (req, res) => {
    const userId = uid(req);
    const body = adminCaseSchema.parse(req.body);
    if ((await prisma.adminCase.count({ where: { userId } })) >= 50) throw new HttpError(409, 'too_many_cases', 'Vous suivez déjà 50 démarches : terminez ou supprimez-en une.');
    const id = await prisma.$transaction(async (tx) => {
      const c = await tx.adminCase.create({ data: { ...body, title: body.title ?? guideFor(body.kind).name, userId } });
      await tx.adminHistory.create({ data: { caseId: c.id, kind: 'created', note: `Démarche créée (${STATUS_FR[c.status]})` } });
      await syncAuto(tx, c);
      return c.id;
    });
    res.status(201).json(await fullCase(userId, id));
  }),
);

adminRouter.get(
  '/cases/:id',
  ah(async (req, res) => {
    res.json(await fullCase(uid(req), z.string().uuid().parse(req.params.id)));
  }),
);

adminRouter.patch(
  '/cases/:id',
  ah(async (req, res) => {
    const userId = uid(req);
    const before = await ownCase(userId, z.string().uuid().parse(req.params.id));
    const body = adminCaseUpdateSchema.parse(req.body);
    await prisma.$transaction(async (tx) => {
      const c = await tx.adminCase.update({ where: { id: before.id }, data: body });
      if (body.status && body.status !== before.status) {
        await tx.adminHistory.create({ data: { caseId: c.id, kind: 'status', note: `Statut : ${STATUS_FR[before.status]} → ${STATUS_FR[c.status]}` } });
      }
      const dates = (['submittedOn', 'decidedOn', 'rightsEndOn'] as const).filter((k) => body[k] !== undefined && body[k] !== before[k]);
      if (dates.length) await tx.adminHistory.create({ data: { caseId: c.id, kind: 'dates', note: 'Dates mises à jour' } });
      await syncAuto(tx, c);
    });
    res.json(await fullCase(userId, before.id));
  }),
);

adminRouter.delete(
  '/cases/:id',
  ah(async (req, res) => {
    await prisma.adminCase.deleteMany({ where: { id: z.string().uuid().parse(req.params.id), userId: uid(req) } });
    res.status(204).end();
  }),
);

adminRouter.put(
  '/cases/:id/checklist',
  ah(async (req, res) => {
    const userId = uid(req);
    const c = await ownCase(userId, z.string().uuid().parse(req.params.id));
    const { key, done } = adminChecklistSchema.parse(req.body);
    if (!guideFor(c.kind).checklist.some((i) => i.key === key)) throw new HttpError(400, 'unknown_item', 'Pièce inconnue pour cette démarche');
    // Mise à jour atomique d'une seule clé (deux cochages simultanés ne s'écrasent pas).
    await prisma.$executeRaw`UPDATE "AdminCase" SET "checklist" = jsonb_set(COALESCE("checklist", '{}'::jsonb), ARRAY[${key}]::text[], to_jsonb(${done}::boolean)), "updatedAt" = now() WHERE "id" = ${c.id} AND "userId" = ${userId}`;
    res.json(await fullCase(userId, c.id));
  }),
);

adminRouter.post(
  '/cases/:id/deadlines',
  ah(async (req, res) => {
    const userId = uid(req);
    const c = await ownCase(userId, z.string().uuid().parse(req.params.id));
    const body = adminDeadlineSchema.parse(req.body);
    if ((await prisma.adminDeadline.count({ where: { caseId: c.id } })) >= 30) throw new HttpError(409, 'too_many_deadlines', 'Trop d’échéances sur cette démarche');
    const d = await prisma.adminDeadline.create({ data: { ...body, caseId: c.id } });
    res.status(201).json(d);
  }),
);

async function ownDeadline(userId: string, id: string) {
  const d = await prisma.adminDeadline.findFirst({ where: { id, case: { userId } } });
  if (!d) throw notFound('Échéance');
  return d;
}

adminRouter.patch(
  '/deadlines/:id',
  ah(async (req, res) => {
    const userId = uid(req);
    const d = await ownDeadline(userId, z.string().uuid().parse(req.params.id));
    const { done } = adminDeadlineUpdateSchema.parse(req.body);
    const updated = await prisma.adminDeadline.update({ where: { id: d.id }, data: { doneAt: done ? new Date() : null } });
    if (done) await prisma.adminHistory.create({ data: { caseId: d.caseId, kind: 'deadline', note: `Échéance faite : ${d.label}` } });
    res.json(updated);
  }),
);

adminRouter.delete(
  '/deadlines/:id',
  ah(async (req, res) => {
    const userId = uid(req);
    const d = await ownDeadline(userId, z.string().uuid().parse(req.params.id));
    if (d.auto) throw new HttpError(409, 'auto_deadline', 'Cette échéance est calculée à partir des dates du dossier : modifiez les dates ou marquez-la comme faite.');
    await prisma.adminDeadline.delete({ where: { id: d.id } });
    res.status(204).end();
  }),
);

adminRouter.post(
  '/cases/:id/notes',
  ah(async (req, res) => {
    const userId = uid(req);
    const c = await ownCase(userId, z.string().uuid().parse(req.params.id));
    const { note } = adminNoteSchema.parse(req.body);
    const h = await prisma.adminHistory.create({ data: { caseId: c.id, kind: 'note', note } });
    await prisma.adminCase.update({ where: { id: c.id }, data: { updatedAt: new Date() } });
    res.status(201).json(h);
  }),
);

adminRouter.post(
  '/cases/:id/letters',
  ah(async (req, res) => {
    const userId = uid(req);
    const c = await ownCase(userId, z.string().uuid().parse(req.params.id));
    const { template } = adminLetterSchema.parse(req.body);
    const user = await prisma.user.findUniqueOrThrow({ where: { id: userId }, select: { displayName: true } });
    const draft = draftLetter(template, c, user.displayName);
    // Le brouillon n'est pas conservé : seule sa génération est inscrite dans l'historique.
    await prisma.adminHistory.create({ data: { caseId: c.id, kind: 'letter', note: `Brouillon de courrier préparé : ${draft.subject.replace(/^Objet : /, '')}` } });
    res.json({ ...draft, notice: 'Brouillon à relire et compléter. UNLIMITED ne l’envoie jamais à votre place.' });
  }),
);

/** Échéances à venir, toutes démarches confondues (planning, rappels sur l'appareil, Copilot). */
export async function upcomingDeadlines(userId: string, days: number, now = new Date(), tz = 'Europe/Paris') {
  const today = localDateStr(now, tz);
  const until = localDateStr(new Date(now.getTime() + days * 86_400_000), tz);
  const rows = await prisma.adminDeadline.findMany({
    where: { doneAt: null, dueOn: { lte: until }, case: { userId, status: { not: 'CLOSED' } } },
    include: { case: { select: { id: true, kind: true, title: true } } },
    orderBy: { dueOn: 'asc' },
  });
  return rows.map((d) => ({ id: d.id, label: d.label, dueOn: d.dueOn, remindDays: d.remindDays, auto: d.auto, overdue: d.dueOn < today, case: d.case }));
}

adminRouter.get(
  '/upcoming',
  ah(async (req, res) => {
    const userId = uid(req);
    const { days } = adminUpcomingSchema.parse(req.query);
    const profile = await prisma.profile.findUnique({ where: { userId }, select: { timeZone: true } });
    res.json({ items: await upcomingDeadlines(userId, days, new Date(), profile?.timeZone ?? 'Europe/Paris') });
  }),
);
