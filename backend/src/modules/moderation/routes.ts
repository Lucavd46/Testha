import { Router, type NextFunction, type Request, type Response } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { ah, HttpError, notFound } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { serial } from '../together/core';
import { assertModerator } from './access';
import { assertFree, claimsFor, claimsRouter, dropClaim } from './claims';
import { textsRouter } from './texts';
import { isContested, pendingReports } from '../places/reports';
import { togetherModerationRouter } from './together';
import { workspaceRouter } from './workspace';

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
// Files, dossiers et historique : jamais gardés par un cache, même en cas de refus.
moderationRouter.use((_req, res, next) => { res.set('Cache-Control', 'no-store'); next(); });
moderationRouter.use(requireModerator);

export const listSchema = z.object({ status: z.enum(['PENDING', 'APPROVED', 'REJECTED']).default('PENDING') });

moderationRouter.get(
  '/contributions',
  ah(async (req, res) => {
    const { status } = listSchema.parse(req.query);
    const items = await prisma.contribution.findMany({
      // Mes propres contributions reviennent à une autre personne.
      where: { status, userId: { not: uid(req) } },
      orderBy: { createdAt: 'asc' },
      take: 100,
      include: { place: { select: { id: true, name: true, city: true, origin: true } } },
    });
    const claims = await claimsFor(prisma, 'CONTRIBUTION', items.map((c) => c.id), uid(req));
    // Ni le contributeur ni le modérateur ne sont exposés (minimisation) : leurs identifiants restent en base.
    res.json({ items: items.map(({ userId: _u, moderatorId: _m, ...c }) => ({ ...c, claim: claims.get(c.id) ?? null })) });
  }),
);

export const decisionSchema = z.object({ decision: z.enum(['approve', 'reject']), note: z.string().trim().max(500).optional() });

moderationRouter.post(
  '/contributions/:id/decision',
  ah(async (req, res) => {
    const id = z.string().uuid().parse(req.params.id);
    const { decision, note } = decisionSchema.parse(req.body);
    const moderatorId = uid(req);
    const result = await serial(async (tx) => {
      await assertModerator(tx, moderatorId);
      const c = await tx.contribution.findUnique({ where: { id } });
      if (!c) throw notFound('Contribution');
      if (c.userId === moderatorId) throw new HttpError(403, 'self_moderation', 'Impossible de modérer sa propre contribution');
      if (c.status === 'PENDING') await assertFree(tx, 'CONTRIBUTION', id, moderatorId);
      // Idempotent et sûr en concurrence : une seule décision passe.
      const r = await tx.contribution.updateMany({
        where: { id, status: 'PENDING' },
        data: { status: decision === 'approve' ? 'APPROVED' : 'REJECTED', moderatorId, moderationNote: note ?? null, moderatedAt: new Date() },
      });
      if (!r.count) throw new HttpError(409, 'already_moderated', 'Cette contribution a déjà été traitée');
      await dropClaim(tx, 'CONTRIBUTION', id);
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
      where: { ...(status === 'OPEN' ? pendingReports() : { status }), userId: { not: uid(req) } },
      orderBy: { createdAt: 'asc' },
      take: 100,
      include: { place: { select: { id: true, name: true, city: true } }, denials: { select: { observedOn: true } } },
    });
    const claims = await claimsFor(prisma, 'PLACE_REPORT', items.map((r) => r.id), uid(req));
    res.json({ items: items.map(({ userId: _u, moderatorId, denials, ...r }) => ({
      ...r, claim: claims.get(r.id) ?? null, denials: denials.length, contested: isContested({ ...r, denials }),
      // Un refus contesté revient à une autre personne que celle qui l'a décidé.
      sameModerator: r.status === 'APPEALED' && moderatorId === uid(req),
    })) });
  }),
);

moderationRouter.post(
  '/reports/:id/decision',
  ah(async (req, res) => {
    const id = z.string().uuid().parse(req.params.id);
    const { decision, note } = z.object({ decision: z.enum(['resolve', 'reject', 'restore']), note: z.string().trim().max(500).optional() }).parse(req.body);
    const moderatorId = uid(req);
    const result = await serial(async (tx) => {
      await assertModerator(tx, moderatorId);
      const report = await tx.report.findUnique({ where: { id } });
      if (!report) throw notFound('Signalement');
      if (report.userId === moderatorId) throw new HttpError(403, 'self_moderation', 'Impossible de modérer son propre signalement');
      const appealed = report.status === 'APPEALED';
      if (report.status !== 'OPEN' && !appealed) throw new HttpError(409, 'already_moderated', 'Ce signalement a déjà été traité');
      if (appealed && report.moderatorId === moderatorId) throw new HttpError(403, 'same_moderator', 'Une autre personne de la modération doit relire ce refus');
      if (!(appealed ? ['restore', 'reject'] : ['resolve', 'reject']).includes(decision)) throw new HttpError(422, 'wrong_decision', appealed ? 'Relisez ce refus : le maintenir ou remettre le signalement en ligne' : 'Ce signalement n’est pas contesté');
      await assertFree(tx, 'PLACE_REPORT', id, moderatorId);
      await dropClaim(tx, 'PLACE_REPORT', id);
      await dropClaim(tx, 'PLACE_TEXT', id);
      return tx.report.update({ where: { id }, data: { status: decision === 'resolve' ? 'RESOLVED' : decision === 'restore' ? 'OPEN' : 'REJECTED', moderatorId, moderationNote: note ?? null, moderatedAt: new Date() } });
    });
    const { userId: _u, ...out } = result;
    res.json(out);
  }),
);

// ── Obstacles signalés (Freedom Move) ─────────────────────────────────────────
moderationRouter.get(
  '/obstacles',
  ah(async (req, res) => {
    const { status } = z.object({ status: z.enum(['PENDING', 'PUBLISHED', 'REJECTED', 'RESOLVED']).default('PENDING') }).parse(req.query);
    const items = await prisma.obstacleReport.findMany({ where: { status, userId: { not: uid(req) } }, orderBy: { createdAt: 'asc' }, take: 100 });
    const claims = await claimsFor(prisma, 'OBSTACLE', items.map((o) => o.id), uid(req));
    res.json({ items: items.map(({ userId: _u, moderatorId: _m, ...o }) => ({ ...o, claim: claims.get(o.id) ?? null })) });
  }),
);

moderationRouter.post(
  '/obstacles/:id/decision',
  ah(async (req, res) => {
    const id = z.string().uuid().parse(req.params.id);
    const { decision, note } = decisionSchema.parse(req.body);
    const moderatorId = uid(req);
    const result = await serial(async (tx) => {
      await assertModerator(tx, moderatorId);
      const o = await tx.obstacleReport.findUnique({ where: { id } });
      if (!o) throw notFound('Signalement');
      if (o.userId === moderatorId) throw new HttpError(403, 'self_moderation', 'Impossible de modérer son propre signalement');
      if (o.status !== 'PENDING') throw new HttpError(409, 'already_moderated', 'Ce signalement a déjà été traité');
      await assertFree(tx, 'OBSTACLE', id, moderatorId);
      await dropClaim(tx, 'OBSTACLE', id);
      return tx.obstacleReport.update({ where: { id }, data: { status: decision === 'approve' ? 'PUBLISHED' : 'REJECTED', moderatorId, moderationNote: note ?? null, moderatedAt: new Date() } });
    });
    const { userId: _u, ...out } = result;
    res.json(out);
  }),
);

// ── Freedom Together : signalements, mesures graduées et recours ──
moderationRouter.use(togetherModerationRouter);
moderationRouter.use(workspaceRouter);
// ── Vague 8 : textes de lieux à relire et prise en charge des autres files ──
moderationRouter.use(textsRouter);
moderationRouter.use(claimsRouter);
