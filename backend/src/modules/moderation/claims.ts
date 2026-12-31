// Prise en charge des files autres que les signalements Together : mêmes règles (30 minutes, jamais prolongée, jamais bloquante).
import type { ModerationQueue } from '@prisma/client';
import { Router } from 'express';
import { z } from 'zod';
import { prisma, type Tx } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import { serial } from '../together/core';
import { CLAIM_MINUTES, assertModerator, canReview, claimOf, moderators } from './access';

const selfModeration = (message: string) => new HttpError(403, 'self_moderation', message);
const row = { include: { user: { select: { role: true } } } } as const;
type Row = { userId: string; claimedAt: Date; user: { role: string } };
const dto = (r: Row, me: string, now?: Date) => claimOf({ claimedById: r.userId, claimedAt: r.claimedAt, claimedBy: r.user }, me, now);

/** Prises en charge en cours, par dossier. */
export async function claimsFor(tx: Tx, queue: ModerationQueue, ids: string[], me: string) {
  const rows = await tx.moderationClaim.findMany({ where: { queue, targetId: { in: ids } }, ...row });
  return new Map(rows.map((r) => [r.targetId, dto(r, me)]));
}

/** Refuse si une autre personne traite le dossier. */
export async function assertFree(tx: Tx, queue: ModerationQueue, targetId: string, me: string) {
  const current = await tx.moderationClaim.findUnique({ where: { queue_targetId: { queue, targetId } }, ...row });
  const claim = current && dto(current, me);
  if (claim && !claim.mine) throw new HttpError(409, 'report_claimed', 'Une autre personne de la modération traite déjà ce dossier. Il se libère tout seul au bout de 30 minutes.');
  return claim;
}
export const dropClaim = (tx: Tx, queue: ModerationQueue, targetId: string) => tx.moderationClaim.deleteMany({ where: { queue, targetId } });

/** Efface les prises en charge expirées depuis longtemps (dossier supprimé entre-temps, par exemple). */
export const purgeClaims = (now = new Date()) => prisma.moderationClaim.deleteMany({ where: { claimedAt: { lt: new Date(now.getTime() - 2 * CLAIM_MINUTES * 60_000) } } });

/** Dossier d'une file : lève l'erreur qui convient s'il n'existe pas, me concerne ou est déjà clos. */
const closed = () => new HttpError(409, 'already_moderated', 'Ce dossier a déjà été traité');
const mine = () => selfModeration('Ce dossier vous concerne : une autre personne doit le traiter');
const simple = (found: { userId: string; status: string } | null, open: string, me: string) => {
  if (!found) throw notFound('Dossier');
  if (found.userId === me) throw mine();
  if (found.status !== open) throw closed();
};
const QUEUES: { path: string; queue: ModerationQueue; check: (tx: Tx, id: string, me: string) => Promise<void> }[] = [
  { path: 'contributions', queue: 'CONTRIBUTION', check: async (tx, id, me) => simple(await tx.contribution.findUnique({ where: { id } }), 'PENDING', me) },
  { path: 'reports', queue: 'PLACE_REPORT', check: async (tx, id, me) => {
    const r = await tx.report.findUnique({ where: { id } });
    simple(r && { userId: r.userId, status: r.status === 'APPEALED' ? 'OPEN' : r.status }, 'OPEN', me);
    if (r!.status === 'APPEALED' && r!.moderatorId === me) throw new HttpError(403, 'same_moderator', 'Une autre personne de la modération doit relire ce refus');
  } },
  { path: 'obstacles', queue: 'OBSTACLE', check: async (tx, id, me) => simple(await tx.obstacleReport.findUnique({ where: { id } }), 'PENDING', me) },
  { path: 'texts', queue: 'PLACE_TEXT', check: async (tx, id, me) => {
    const review = await tx.review.findUnique({ where: { id } });
    const report = review ? null : await tx.report.findUnique({ where: { id } });
    const found = review ? { userId: review.userId, status: review.comment ? review.commentStatus : 'NONE' }
      : report && { userId: report.userId, status: report.description && report.status === 'OPEN' ? report.descriptionStatus : 'NONE' };
    simple(found, 'PENDING', me);
  } },
  { path: 'appeals', queue: 'APPEAL', check: async (tx, id, me) => {
    const a = await tx.togetherAppeal.findUnique({ where: { id }, include: { sanction: { include: { report: { select: { reporterId: true } } } } } });
    if (!a) throw notFound('Recours');
    if ([a.sanction.userId, a.sanction.report?.reporterId].includes(me)) throw mine();
    if (a.status !== 'OPEN') throw closed();
    if (!canReview(await moderators(tx), me, a.sanction)) throw new HttpError(403, 'same_moderator', 'Une autre personne de la modération doit réexaminer cette mesure');
  } },
];

export const claimsRouter = Router();
for (const { path, queue, check } of QUEUES) {
  claimsRouter.post(`/${path}/:id/claim`, ah(async (req, res) => {
    const targetId = z.string().uuid().parse(req.params.id), me = uid(req);
    const claim = await serial(async (tx) => {
      await assertModerator(tx, me);
      await check(tx, targetId, me);
      // Une nouvelle demande ne prolonge pas la première.
      const current = await assertFree(tx, queue, targetId, me);
      if (current) return current;
      const claimedAt = new Date();
      await tx.moderationClaim.upsert({ where: { queue_targetId: { queue, targetId } }, create: { queue, targetId, userId: me, claimedAt }, update: { userId: me, claimedAt } });
      return dto({ userId: me, claimedAt, user: { role: 'MODERATOR' } }, me, claimedAt);
    });
    res.json({ claim });
  }));
  /** Sans effet si la prise en charge a expiré ou appartient à une autre personne. */
  claimsRouter.delete(`/${path}/:id/claim`, ah(async (req, res) => {
    await prisma.moderationClaim.deleteMany({ where: { queue, targetId: z.string().uuid().parse(req.params.id), userId: uid(req) } });
    res.status(204).end();
  }));
}
