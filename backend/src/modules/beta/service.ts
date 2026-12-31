import { z } from 'zod';
import { HttpError, notFound } from '../../lib/errors';
import { prisma } from '../../lib/prisma';

/** Retours de bêta. Tout est écrit ou coché par la personne : ni capture, ni conversation, ni information ajoutée. */
export const FEEDBACK_KINDS = ['BUG', 'IDEA', 'ACCESSIBILITY'] as const;
export const FEEDBACK_STATUSES = ['RECEIVED', 'IN_PROGRESS', 'DONE'] as const;
/** Écrans proposés dans la liste de l'application. « OTHER » : autre écran. */
export const FEEDBACK_SCREENS = ['HOME', 'EXPLORE', 'PLACE', 'PLANNER', 'COPILOT', 'CALENDAR', 'TOGETHER', 'PASS', 'ADMIN', 'MOVE', 'PROFILE', 'ACCOUNT', 'OTHER'] as const;
/** Par personne et par 24 heures. */
export const FEEDBACK_PER_DAY = 10;

const version = z.string().trim().regex(/^[\w.+ -]{1,20}$/);
export const feedbackSchema = z
  .object({
    kind: z.enum(FEEDBACK_KINDS),
    message: z.string().trim().min(5, 'Écrivez au moins quelques mots').max(2000),
    screen: z.enum(FEEDBACK_SCREENS).optional(),
    appVersion: version.optional(),
    androidVersion: version.optional(),
  })
  .strict();
export const feedbackStatusSchema = z.object({ status: z.enum(FEEDBACK_STATUSES) }).strict();
export const inboxQuery = z.object({ status: z.enum(FEEDBACK_STATUSES).optional() });

const mine = { id: true, kind: true, message: true, screen: true, appVersion: true, androidVersion: true, status: true, statusAt: true, createdAt: true } as const;

export async function sendFeedback(userId: string, input: z.infer<typeof feedbackSchema>) {
  return prisma.betaFeedback.create({ data: { userId, ...input }, select: mine });
}

export const myFeedback = (userId: string) => prisma.betaFeedback.findMany({ where: { userId }, orderBy: { createdAt: 'desc' }, take: 100, select: mine });
export const feedbackExport = (userId: string) => prisma.betaFeedback.findMany({ where: { userId }, orderBy: { createdAt: 'desc' }, select: mine });

export async function deleteFeedback(userId: string, id: string) {
  if (!(await prisma.betaFeedback.deleteMany({ where: { id, userId } })).count) throw notFound('Retour');
}

/** Boîte de l'équipe : à traiter d'abord. L'auteur n'est jamais renvoyé, pas même son identifiant interne. */
export async function inbox(status?: (typeof FEEDBACK_STATUSES)[number]) {
  const [items, counts] = await Promise.all([
    prisma.betaFeedback.findMany({ where: { status }, orderBy: [{ status: 'asc' }, { createdAt: 'desc' }], take: 100, select: mine }),
    prisma.betaFeedback.groupBy({ by: ['status'], _count: true }),
  ]);
  return { items, counts: Object.fromEntries(FEEDBACK_STATUSES.map((s) => [s, counts.find((c) => c.status === s)?._count ?? 0])) };
}

export async function setFeedbackStatus(id: string, status: (typeof FEEDBACK_STATUSES)[number]) {
  // Remettre le même état ne prolonge pas la conservation.
  await prisma.betaFeedback.updateMany({ where: { id, status: { not: status } }, data: { status, statusAt: new Date() } });
  const row = await prisma.betaFeedback.findUnique({ where: { id }, select: mine });
  if (!row) throw new HttpError(404, 'not_found', 'Ce retour n’existe plus : la personne l’a peut-être supprimé.');
  return row;
}
