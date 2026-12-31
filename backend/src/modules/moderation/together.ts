// Modération de Freedom Together. Le rôle est vérifié par moderationRouter, qui monte ce routeur.
// Chaque mesure est décidée par une personne, motivée, et contestable une fois.
import { Router } from 'express';
import { z } from 'zod';
import type { TogetherSanctionKind } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { decryptText, encryptText } from '../../lib/crypto';
import { ah, HttpError, notFound } from '../../lib/errors';
import { logger } from '../../lib/logger';
import { serial } from '../together/core';
import { APPEAL_DAYS } from '../together/safety';
import { assertModerator, assertNotClaimed, canReview, moderators, openAppeals, openReports, reportDto, reportSelect, urgentReports } from './access';
import { assertFree, claimsFor, dropClaim, purgeClaims } from './claims';

const DAY = 86400_000;
export const togetherModerationRouter = Router();

const KINDS = { warn: 'WARNING', restrict: 'RESTRICTION', suspend: 'SUSPENSION', remove: 'EXCLUSION' } as const satisfies Record<string, TogetherSanctionKind>;

export const togetherDecisionSchema = z.object({
  decision: z.enum(['warn', 'restrict', 'suspend', 'remove', 'reject']),
  /** Durée en jours : obligatoire pour « restrict » et « suspend » seulement. */
  days: z.number().int().min(1).max(365).optional(),
  /** Lue par la personne concernée, obligatoire pour toute mesure. Ne doit pas permettre d'identifier l'auteur du signalement. */
  explanation: z.string().trim().min(10).max(1000).optional(),
  /** Interne : jamais transmise. */
  note: z.string().trim().max(500).optional(),
}).strict().superRefine((d, ctx) => {
  const timed = d.decision === 'restrict' || d.decision === 'suspend';
  if (timed && !d.days) ctx.addIssue({ code: 'custom', path: ['days'], message: 'Choisissez une durée' });
  if (!timed && d.days) ctx.addIssue({ code: 'custom', path: ['days'], message: 'Cette décision n’a pas de durée' });
  if (d.decision !== 'reject' && !d.explanation) ctx.addIssue({ code: 'custom', path: ['explanation'], message: 'Expliquez la mesure à la personne concernée' });
  if (d.decision === 'reject' && d.explanation) ctx.addIssue({ code: 'custom', path: ['explanation'], message: 'Un refus n’envoie rien à la personne signalée' });
});

togetherModerationRouter.get('/together', ah(async (req, res) => {
  const me = uid(req);
  const open = openReports(me), urgent = urgentReports();
  const page = { orderBy: { createdAt: 'asc' as const }, select: reportSelect };
  // Les signalements qui concernent un mineur passent en premier, même dans une longue file.
  const first = await prisma.togetherReport.findMany({ where: { AND: [open, urgent] }, take: 100, ...page });
  const rest = first.length < 100 ? await prisma.togetherReport.findMany({ where: { AND: [open, { id: { notIn: first.map((r) => r.id) } }] }, take: 100 - first.length, ...page }) : [];
  const items = [];
  for (const r of [...first, ...rest]) items.push(await reportDto(prisma, r, me));
  res.json({ items });
}));

togetherModerationRouter.post('/together/:id/decision', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const { decision, days, explanation, note } = togetherDecisionSchema.parse(req.body);
  const moderatorId = uid(req);
  await serial(async (tx) => {
    await assertModerator(tx, moderatorId);
    const report = await tx.togetherReport.findUnique({ where: { id }, include: { claimedBy: { select: { role: true } } } });
    if (!report) throw notFound('Signalement');
    if ([report.reporterId, report.reportedId].includes(moderatorId)) throw new HttpError(403, 'self_moderation', 'Impossible de modérer son propre signalement');
    const now = new Date();
    if (report.status === 'OPEN') assertNotClaimed(report, moderatorId, now);
    const changed = await tx.togetherReport.updateMany({
      where: { id, status: 'OPEN' },
      data: { status: decision === 'reject' ? 'REJECTED' : 'RESOLVED', moderatorId, moderationNote: encryptText(note), moderatedAt: now, claimedById: null, claimedAt: null },
    });
    if (!changed.count) throw new HttpError(409, 'already_moderated', 'Ce signalement a déjà été traité');
    if (decision === 'reject') return;
    await tx.togetherSanction.create({ data: {
      userId: report.reportedId, reportId: id, kind: KINDS[decision], reason: report.reason, explanationEnc: encryptText(explanation), moderatorId,
      createdAt: now, endsAt: days ? new Date(now.getTime() + days * DAY) : null,
    } });
    // Exclusion : le profil communautaire et ses relations disparaissent, pas le compte ni ses données privées.
    // La mesure, liée au compte, empêche d'en recréer un.
    if (decision === 'remove') await tx.togetherProfile.deleteMany({ where: { userId: report.reportedId } });
  });
  res.status(204).end();
}));

// ── Recours ──
export const appealDecisionSchema = z.object({
  decision: z.enum(['uphold', 'overturn']),
  /** Réponse motivée, lue par la personne. */
  reply: z.string().trim().min(10, 'Expliquez votre décision').max(1000),
}).strict();

togetherModerationRouter.get('/appeals', ah(async (req, res) => {
  const me = uid(req);
  const rows = await prisma.togetherAppeal.findMany({
    where: openAppeals(me), orderBy: { createdAt: 'asc' }, take: 100,
    include: { sanction: { include: { report: { select: { reportedAlias: true, evidenceEnc: true, moderationNote: true, reporterId: true } } } } },
  });
  const team = await moderators(prisma);
  const claims = await claimsFor(prisma, 'APPEAL', rows.map((a) => a.id), me);
  const items = [];
  for (const { sanction: s, ...a } of rows) {
    items.push({
      id: a.id, createdAt: a.createdAt, message: decryptText(a.messageEnc), kind: s.kind, reason: s.reason, decidedAt: s.createdAt, endsAt: s.endsAt,
      explanation: decryptText(s.explanationEnc), reportedAlias: s.report?.reportedAlias ?? null, evidence: decryptText(s.report?.evidenceEnc), note: decryptText(s.report?.moderationNote),
      mine: s.moderatorId === me, canDecide: canReview(team, me, s), claim: claims.get(a.id) ?? null,
    });
  }
  res.json({ items });
}));

togetherModerationRouter.post('/appeals/:id/decision', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const { decision, reply } = appealDecisionSchema.parse(req.body);
  const moderatorId = uid(req);
  await serial(async (tx) => {
    await assertModerator(tx, moderatorId);
    const appeal = await tx.togetherAppeal.findUnique({ where: { id }, include: { sanction: { include: { report: { select: { reporterId: true } } } } } });
    if (!appeal) throw notFound('Recours');
    // Ni la personne concernée, ni celle qui l'avait signalée.
    if ([appeal.sanction.userId, appeal.sanction.report?.reporterId].includes(moderatorId)) throw new HttpError(403, 'self_moderation', 'Impossible de traiter son propre recours');
    if (!canReview(await moderators(tx), moderatorId, appeal.sanction)) {
      throw new HttpError(403, 'same_moderator', 'Une autre personne de la modération doit réexaminer cette mesure');
    }
    if (appeal.status === 'OPEN') await assertFree(tx, 'APPEAL', id, moderatorId);
    const now = new Date();
    const changed = await tx.togetherAppeal.updateMany({
      where: { id, status: 'OPEN' }, data: { status: decision === 'overturn' ? 'OVERTURNED' : 'UPHELD', replyEnc: encryptText(reply), moderatorId, decidedAt: now },
    });
    if (!changed.count) throw new HttpError(409, 'already_moderated', 'Ce recours a déjà été traité');
    await dropClaim(tx, 'APPEAL', id);
    // La réponse doit être vue : la mesure redevient « à lire ».
    await tx.togetherSanction.update({ where: { id: appeal.sanctionId }, data: { acknowledgedAt: null, ...(decision === 'overturn' ? { liftedAt: now } : {}) } });
  });
  res.status(204).end();
}));

/** Efface les extraits signalés quand la décision ne peut plus être contestée et qu'aucun recours n'attend. */
export async function purgeEvidence(now = new Date()) {
  const r = await prisma.togetherReport.updateMany({
    where: {
      evidenceEnc: { not: null }, status: { not: 'OPEN' }, moderatedAt: { lt: new Date(now.getTime() - APPEAL_DAYS * DAY) },
      NOT: { sanction: { is: { appeal: { is: { status: 'OPEN' } } } } },
    },
    data: { evidenceEnc: null },
  });
  if (r.count) logger.info({ count: r.count }, 'extraits signalés effacés');
  return r.count;
}

export function scheduleEvidenceRetention() {
  const run = () => Promise.all([purgeEvidence(), purgeClaims()]).catch((err) => logger.warn({ err: (err as Error).message }, 'effacement des extraits signalés échoué'));
  void run();
  setInterval(run, DAY).unref();
}
