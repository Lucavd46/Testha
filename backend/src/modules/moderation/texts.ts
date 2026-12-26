// Relecture des textes libres sur les lieux (commentaires d'avis, descriptions de signalements).
// La note et le type de signalement sont visibles tout de suite ; le texte, seulement après cette relecture.
import { createHash } from 'node:crypto';
import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import { serial } from '../together/core';
import { assertModerator } from './access';
import { assertFree, claimsFor, dropClaim } from './claims';

export const textsRouter = Router();
/** Empreinte du texte relu : une décision ne s'applique jamais à un texte modifié entre-temps. */
const versionOf = (text: string) => createHash('sha256').update(text).digest('hex').slice(0, 16);
export const pendingReviews = (me: string) => ({ comment: { not: null }, commentStatus: 'PENDING' as const, userId: { not: me } });
export const pendingDescriptions = (me: string) => ({ description: { not: null }, descriptionStatus: 'PENDING' as const, status: 'OPEN' as const, userId: { not: me } });

textsRouter.get('/texts', ah(async (req, res) => {
  const me = uid(req);
  const place = { select: { id: true, name: true, city: true } } as const;
  const page = { orderBy: { createdAt: 'asc' as const }, take: 100 };
  const [reviews, reports] = await Promise.all([
    prisma.review.findMany({ where: pendingReviews(me), ...page, select: { id: true, comment: true, rating: true, createdAt: true, place } }),
    prisma.report.findMany({ where: pendingDescriptions(me), ...page, select: { id: true, description: true, type: true, createdAt: true, place } }),
  ]);
  const rows = [
    ...reviews.map(({ comment, ...r }) => ({ ...r, kind: 'REVIEW' as const, text: comment! })),
    ...reports.map(({ description, ...r }) => ({ ...r, kind: 'REPORT' as const, text: description! })),
  ].sort((a, b) => a.createdAt.getTime() - b.createdAt.getTime()).slice(0, 100);
  const claims = await claimsFor(prisma, 'PLACE_TEXT', rows.map((r) => r.id), me);
  // L'auteur n'est pas montré : seul le texte compte.
  res.json({ items: rows.map((r) => ({ ...r, version: versionOf(r.text), claim: claims.get(r.id) ?? null })) });
}));

export const textDecisionSchema = z.object({
  decision: z.enum(['approve', 'reject']),
  /** Valeur « version » du texte relu. */
  version: z.string().regex(/^[0-9a-f]{16}$/),
  /** Lu par l'auteur du texte ; obligatoire en cas de refus. */
  reason: z.string().trim().min(10, 'Expliquez votre décision en quelques mots').max(500).optional(),
}).strict().superRefine((d, ctx) => {
  if (d.decision === 'reject' && !d.reason) ctx.addIssue({ code: 'custom', path: ['reason'], message: 'Expliquez à l’auteur pourquoi son texte n’est pas publié' });
  if (d.decision === 'approve' && d.reason) ctx.addIssue({ code: 'custom', path: ['reason'], message: 'Une publication n’envoie pas d’explication' });
});

textsRouter.post('/texts/:id/decision', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id), me = uid(req);
  const { decision, version, reason } = textDecisionSchema.parse(req.body);
  await serial(async (tx) => {
    await assertModerator(tx, me);
    const review = await tx.review.findUnique({ where: { id } });
    const report = review ? null : await tx.report.findUnique({ where: { id } });
    const text = review?.comment ?? report?.description;
    if ((!review && !report) || !text) throw notFound('Texte');
    if ((review ?? report)!.userId === me) throw new HttpError(403, 'self_moderation', 'Impossible de relire son propre texte');
    if ((review ? review.commentStatus : report!.descriptionStatus) !== 'PENDING' || (report && report.status !== 'OPEN')) throw new HttpError(409, 'already_moderated', 'Ce texte a déjà été traité');
    if (versionOf(text) !== version) throw new HttpError(409, 'text_changed', 'L’auteur a modifié ce texte. Relisez la nouvelle version.');
    await assertFree(tx, 'PLACE_TEXT', id, me);
    const status = decision === 'approve' ? 'APPROVED' as const : 'REJECTED' as const;
    const now = new Date();
    if (review) await tx.review.update({ where: { id }, data: { commentStatus: status, commentReason: reason ?? null, commentModeratedAt: now, commentModeratorId: me } });
    else await tx.report.update({ where: { id }, data: { descriptionStatus: status, descriptionReason: reason ?? null, descriptionModeratedAt: now, descriptionModeratorId: me } });
    await dropClaim(tx, 'PLACE_TEXT', id);
  });
  res.status(204).end();
}));
