import { Router, type NextFunction, type Request, type Response } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { ah, HttpError, notFound } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { decryptText } from '../../lib/crypto';

/**
 * Modération des contributions et signalements (V2).
 * Réservée au rôle MODERATOR, attribué hors application (script `npm run set-role`).
 * Chaque décision est horodatée, signée par le modérateur et conservée.
 */
export const moderationRouter = Router();

export async function requireModerator(req: Request, _res: Response, next: NextFunction) {
  try {
    const user = await prisma.user.findUnique({ where: { id: uid(req) }, select: { role: true } });
    if (user?.role !== 'MODERATOR') throw new HttpError(403, 'forbidden', 'Réservé à la modération');
    next();
  } catch (e) {
    next(e);
  }
}
moderationRouter.use(requireModerator);

export const listSchema = z.object({ status: z.enum(['PENDING', 'APPROVED', 'REJECTED']).default('PENDING') });

moderationRouter.get(
  '/contributions',
  ah(async (req, res) => {
    const { status } = listSchema.parse(req.query);
    const items = await prisma.contribution.findMany({
      where: { status },
      orderBy: { createdAt: 'asc' },
      take: 100,
      include: { place: { select: { id: true, name: true, city: true, origin: true } } },
    });
    // Le contributeur n'est pas exposé (minimisation) : seul son identifiant interne est conservé en base.
    res.json({ items: items.map(({ userId: _u, ...c }) => c) });
  }),
);

export const decisionSchema = z.object({ decision: z.enum(['approve', 'reject']), note: z.string().trim().max(500).optional() });

moderationRouter.post(
  '/contributions/:id/decision',
  ah(async (req, res) => {
    const id = z.string().uuid().parse(req.params.id);
    const { decision, note } = decisionSchema.parse(req.body);
    const moderatorId = uid(req);
    const result = await prisma.$transaction(async (tx) => {
      const c = await tx.contribution.findUnique({ where: { id } });
      if (!c) throw notFound('Contribution');
      if (c.userId === moderatorId) throw new HttpError(403, 'self_moderation', 'Impossible de modérer sa propre contribution');
      // Idempotent et sûr en concurrence : une seule décision passe.
      const r = await tx.contribution.updateMany({
        where: { id, status: 'PENDING' },
        data: { status: decision === 'approve' ? 'APPROVED' : 'REJECTED', moderatorId, moderationNote: note ?? null, moderatedAt: new Date() },
      });
      if (!r.count) throw new HttpError(409, 'already_moderated', 'Cette contribution a déjà été traitée');
      if (decision === 'approve') {
        // Approuvée = information « déclarée » (jamais « vérifiée » : seule une visite vérifie).
        await tx.accessibilityAttribute.upsert({
          where: { placeId_key: { placeId: c.placeId, key: c.key } },
          create: { placeId: c.placeId, key: c.key, value: c.value, status: 'DECLARED', source: 'Communauté UNLIMITED (modérée)', collectedAt: c.createdAt },
          update: { value: c.value, status: 'DECLARED', source: 'Communauté UNLIMITED (modérée)', verifiedAt: null, collectedAt: c.createdAt, contested: false },
        });
        // Les autres contributions en attente sur la même information restent à traiter.
      } else {
        // Rejet : l'attribut n'est plus contesté si aucune autre contradiction n'est en attente.
        const others = await tx.contribution.count({ where: { placeId: c.placeId, key: c.key, status: 'PENDING', contradicts: true } });
        if (!others) await tx.accessibilityAttribute.updateMany({ where: { placeId: c.placeId, key: c.key }, data: { contested: false } });
      }
      return tx.contribution.findUniqueOrThrow({ where: { id } });
    });
    const { userId: _u, ...out } = result;
    res.json(out);
  }),
);

moderationRouter.get(
  '/reports',
  ah(async (req, res) => {
    const { status } = z.object({ status: z.enum(['OPEN', 'RESOLVED', 'REJECTED']).default('OPEN') }).parse(req.query);
    const items = await prisma.report.findMany({
      where: { status },
      orderBy: { createdAt: 'asc' },
      take: 100,
      include: { place: { select: { id: true, name: true, city: true } } },
    });
    res.json({ items: items.map(({ userId: _u, ...r }) => r) });
  }),
);

moderationRouter.post(
  '/reports/:id/decision',
  ah(async (req, res) => {
    const id = z.string().uuid().parse(req.params.id);
    const { decision, note } = z.object({ decision: z.enum(['resolve', 'reject']), note: z.string().trim().max(500).optional() }).parse(req.body);
    const r = await prisma.report.updateMany({
      where: { id, status: 'OPEN' },
      data: { status: decision === 'resolve' ? 'RESOLVED' : 'REJECTED', moderatorId: uid(req), moderationNote: note ?? null, moderatedAt: new Date() },
    });
    if (!r.count) {
      if (!(await prisma.report.findUnique({ where: { id } }))) throw notFound('Signalement');
      throw new HttpError(409, 'already_moderated', 'Ce signalement a déjà été traité');
    }
    const { userId: _u, ...out } = await prisma.report.findUniqueOrThrow({ where: { id } });
    res.json(out);
  }),
);

// ── Obstacles signalés (Freedom Move) ─────────────────────────────────────────
moderationRouter.get(
  '/obstacles',
  ah(async (req, res) => {
    const { status } = z.object({ status: z.enum(['PENDING', 'PUBLISHED', 'REJECTED', 'RESOLVED']).default('PENDING') }).parse(req.query);
    const items = await prisma.obstacleReport.findMany({ where: { status }, orderBy: { createdAt: 'asc' }, take: 100 });
    res.json({ items: items.map(({ userId: _u, ...o }) => o) });
  }),
);

moderationRouter.post(
  '/obstacles/:id/decision',
  ah(async (req, res) => {
    const id = z.string().uuid().parse(req.params.id);
    const { decision, note } = decisionSchema.parse(req.body);
    const moderatorId = uid(req);
    const o = await prisma.obstacleReport.findUnique({ where: { id } });
    if (!o) throw notFound('Signalement');
    if (o.userId === moderatorId) throw new HttpError(403, 'self_moderation', 'Impossible de modérer son propre signalement');
    const r = await prisma.obstacleReport.updateMany({
      where: { id, status: 'PENDING' },
      data: { status: decision === 'approve' ? 'PUBLISHED' : 'REJECTED', moderatorId, moderationNote: note ?? null, moderatedAt: new Date() },
    });
    if (!r.count) throw new HttpError(409, 'already_moderated', 'Ce signalement a déjà été traité');
    const { userId: _u, ...out } = await prisma.obstacleReport.findUniqueOrThrow({ where: { id } });
    res.json(out);
  }),
);

// ── Signalements Freedom Together ──
export const togetherDecisionSchema = z.object({
  decision: z.enum(['remove', 'reject']),
  note: z.string().trim().max(500).optional(),
}).strict();

moderationRouter.get('/together', ah(async (req, res) => {
  const items = await prisma.togetherReport.findMany({
    where: { status: 'OPEN', reporterId: { not: uid(req) }, reportedId: { not: uid(req) } }, orderBy: { createdAt: 'asc' }, take: 100,
    select: { id: true, reason: true, reportedAlias: true, createdAt: true, evidenceEnc: true,
      reported: { select: { togetherProfile: { select: { alias: true } } } } },
  });
  res.set('Cache-Control', 'no-store');
  res.json({ items: items.map(({ reported, evidenceEnc, ...r }) => ({ ...r, currentAlias: reported.togetherProfile?.alias ?? null, evidence: decryptText(evidenceEnc) })) });
}));

moderationRouter.post('/together/:id/decision', ah(async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const { decision, note } = togetherDecisionSchema.parse(req.body);
  const moderatorId = uid(req);
  await prisma.$transaction(async (tx) => {
    const report = await tx.togetherReport.findUnique({ where: { id } });
    if (!report) throw notFound('Signalement');
    if ([report.reporterId, report.reportedId].includes(moderatorId)) throw new HttpError(403, 'self_moderation', 'Impossible de modérer son propre signalement');
    const changed = await tx.togetherReport.updateMany({
      where: { id, status: 'OPEN' },
      data: { status: decision === 'remove' ? 'RESOLVED' : 'REJECTED', moderatorId, moderationNote: note ?? null, moderatedAt: new Date() },
    });
    if (!changed.count) throw new HttpError(409, 'already_moderated', 'Ce signalement a déjà été traité');
    // Retire uniquement le profil communautaire et ses relations, pas le compte ni ses données privées.
    if (decision === 'remove') await tx.togetherProfile.deleteMany({ where: { userId: report.reportedId } });
  });
  res.status(204).end();
}));
