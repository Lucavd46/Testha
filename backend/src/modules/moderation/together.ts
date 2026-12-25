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
import { activeSanction, APPEAL_DAYS, isMinor } from '../together/safety';

const DAY = 86400_000;
export const togetherModerationRouter = Router();

const KINDS = { warn: 'WARNING', restrict: 'RESTRICTION', suspend: 'SUSPENSION', remove: 'EXCLUSION' } as const satisfies Record<string, TogetherSanctionKind>;

export const togetherDecisionSchema = z.object({
  decision: z.enum(['warn', 'restrict', 'suspend', 'remove', 'reject']),
  /** Durée en jours : obligatoire pour « restrict » et « suspend » seulement. */
  days: z.number().int().min(1).max(365).optional(),
  /** Lue par la personne concernée. Ne doit pas permettre d'identifier l'auteur du signalement. */
  explanation: z.string().trim().min(10).max(1000).optional(),
  /** Interne : jamais transmise. */
  note: z.string().trim().max(500).optional(),
}).strict().superRefine((d, ctx) => {
  const timed = d.decision === 'restrict' || d.decision === 'suspend';
  if (timed && !d.days) ctx.addIssue({ code: 'custom', path: ['days'], message: 'Choisissez une durée' });
  if (!timed && d.days) ctx.addIssue({ code: 'custom', path: ['days'], message: 'Cette décision n’a pas de durée' });
  if (d.decision === 'reject' && d.explanation) ctx.addIssue({ code: 'custom', path: ['explanation'], message: 'Un refus n’envoie rien à la personne signalée' });
});

const eligibility = { select: { togetherEligibility: { select: { adultFrom: true } } } } as const;
const reportSelect = {
  id: true, reason: true, reportedAlias: true, createdAt: true, evidenceEnc: true, reportedId: true,
  reporter: eligibility, reported: { select: { ...eligibility.select, togetherProfile: { select: { alias: true } } } },
} as const;

togetherModerationRouter.get('/together', ah(async (req, res) => {
  const me = uid(req);
  const open = { status: 'OPEN' as const, reporterId: { not: me }, reportedId: { not: me } };
  const minor = { togetherEligibility: { is: { adultFrom: { gt: new Date() } } } };
  const urgent = { OR: [{ reason: 'MINOR_SAFETY' as const }, { reporter: { is: minor } }, { reported: { is: minor } }] };
  const page = { orderBy: { createdAt: 'asc' as const }, select: reportSelect };
  // Les signalements qui concernent un mineur passent en premier, même dans une longue file.
  const first = await prisma.togetherReport.findMany({ where: { AND: [open, urgent] }, take: 100, ...page });
  const rest = first.length < 100 ? await prisma.togetherReport.findMany({ where: { AND: [open, { id: { notIn: first.map((r) => r.id) } }] }, take: 100 - first.length, ...page }) : [];
  const items = [];
  for (const { reported, reporter, evidenceEnc, reportedId, ...r } of [...first, ...rest]) {
    const [past, active] = await Promise.all([
      prisma.togetherSanction.groupBy({ by: ['kind'], where: { userId: reportedId, liftedAt: null, createdAt: { gt: new Date(Date.now() - 365 * DAY) } }, _count: true }),
      activeSanction(prisma, reportedId),
    ]);
    items.push({
      ...r, currentAlias: reported.togetherProfile?.alias ?? null, evidence: decryptText(evidenceEnc),
      minorInvolved: isMinor(reported.togetherEligibility) || isMinor(reporter.togetherEligibility),
      previous: Object.fromEntries(past.map((p) => [p.kind, p._count])),
      active: active ? { kind: active.kind, endsAt: active.endsAt } : null,
    });
  }
  res.set('Cache-Control', 'no-store');
  res.json({ items });
}));

togetherModerationRouter.post('/together/:id/decision', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const { decision, days, explanation, note } = togetherDecisionSchema.parse(req.body);
  const moderatorId = uid(req);
  await serial(async (tx) => {
    const report = await tx.togetherReport.findUnique({ where: { id } });
    if (!report) throw notFound('Signalement');
    if ([report.reporterId, report.reportedId].includes(moderatorId)) throw new HttpError(403, 'self_moderation', 'Impossible de modérer son propre signalement');
    const now = new Date();
    const changed = await tx.togetherReport.updateMany({
      where: { id, status: 'OPEN' },
      data: { status: decision === 'reject' ? 'REJECTED' : 'RESOLVED', moderatorId, moderationNote: note ?? null, moderatedAt: now },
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

/** Vrai si une autre personne que l'auteur de la mesure peut traiter ce recours. */
const hasOtherModerator = async (tx: { user: { count: typeof prisma.user.count } }, author: string, appellant: string) =>
  (await tx.user.count({ where: { role: 'MODERATOR', id: { notIn: [author, appellant] } } })) > 0;

togetherModerationRouter.get('/appeals', ah(async (req, res) => {
  const me = uid(req);
  const rows = await prisma.togetherAppeal.findMany({
    where: { status: 'OPEN', sanction: { userId: { not: me } } }, orderBy: { createdAt: 'asc' }, take: 100,
    include: { sanction: { include: { report: { select: { reportedAlias: true, evidenceEnc: true, moderationNote: true } } } } },
  });
  const items = [];
  for (const { sanction: s, ...a } of rows) {
    items.push({
      id: a.id, createdAt: a.createdAt, message: decryptText(a.messageEnc), kind: s.kind, reason: s.reason, decidedAt: s.createdAt, endsAt: s.endsAt,
      explanation: decryptText(s.explanationEnc), reportedAlias: s.report?.reportedAlias ?? null, evidence: decryptText(s.report?.evidenceEnc), note: s.report?.moderationNote ?? null,
      mine: s.moderatorId === me, canDecide: s.moderatorId !== me || !(await hasOtherModerator(prisma, me, s.userId)),
    });
  }
  res.set('Cache-Control', 'no-store');
  res.json({ items });
}));

togetherModerationRouter.post('/appeals/:id/decision', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const { decision, reply } = appealDecisionSchema.parse(req.body);
  const moderatorId = uid(req);
  await serial(async (tx) => {
    const appeal = await tx.togetherAppeal.findUnique({ where: { id }, include: { sanction: true } });
    if (!appeal) throw notFound('Recours');
    if (appeal.sanction.userId === moderatorId) throw new HttpError(403, 'self_moderation', 'Impossible de traiter son propre recours');
    if (appeal.sanction.moderatorId === moderatorId && await hasOtherModerator(tx, moderatorId, appeal.sanction.userId)) {
      throw new HttpError(403, 'same_moderator', 'Une autre personne de la modération doit réexaminer cette mesure');
    }
    const now = new Date();
    const changed = await tx.togetherAppeal.updateMany({
      where: { id, status: 'OPEN' }, data: { status: decision === 'overturn' ? 'OVERTURNED' : 'UPHELD', replyEnc: encryptText(reply), moderatorId, decidedAt: now },
    });
    if (!changed.count) throw new HttpError(409, 'already_moderated', 'Ce recours a déjà été traité');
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
  const run = () => purgeEvidence().catch((err) => logger.warn({ err: (err as Error).message }, 'effacement des extraits signalés échoué'));
  void run();
  setInterval(run, DAY).unref();
}
