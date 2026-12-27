import { Router } from 'express';
import bcrypt from 'bcryptjs';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { ah, HttpError } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { getFullProfile, profileUpdateSchema, updateProfile } from './service';
import { consentHistory, withdrawNeedsConsent } from './consent';
import { withoutOthersIds } from './export';
import { helpExport } from '../help/routes';
import { lodgingsExport } from '../lodgings/service';
import { accessesExport } from '../accesses/service';
import { piecesExport } from '../admin/pieces';
import { phrasesExport } from '../phrases/routes';
import { costsExport } from '../together/costs';
import { homesExport } from '../homes/service';
import { equipmentExport } from '../equipment/service';
import { requestsExport } from '../requests/service';
import { tripsExport } from '../trips/service';
import { feedbackExport } from '../beta/service';
import { needsConsentText } from './consentText';
import { decryptText } from '../../lib/crypto';

import { loadPass } from '../pass/routes';
import { togetherDashboard, togetherHistory, togetherGroupsExport } from '../together/routes';
import { mySanctions } from '../together/safety';
import { togetherPrefsExport } from '../together/groupLife';

export const profileRouter = Router();

profileRouter.get('/profile', ah(async (req, res) => res.json(await getFullProfile(uid(req)))));

profileRouter.patch(
  '/profile',
  ah(async (req, res) => res.json(await updateProfile(uid(req), profileUpdateSchema.parse(req.body)))),
);

/** Efface toutes les informations sensibles d'un coup (droit à l'effacement ciblé). */
profileRouter.delete(
  '/profile/sensitive',
  ah(async (req, res) => {
    const userId = uid(req);
    // Plus rien à couvrir : l'accord est retiré aussi, la carte Freedom Pass effacée et ses partages révoqués.
    await withdrawNeedsConsent(userId, { everything: true });
    res.json(await getFullProfile(userId));
  }),
);

/** Texte de l'accord demandé avant d'enregistrer des besoins d'accessibilité, et retrait de cet accord. */
profileRouter.get('/consents/needs', (_req, res) => { res.json(needsConsentText); });
profileRouter.delete(
  '/consents/needs',
  ah(async (req, res) => {
    const userId = uid(req);
    await withdrawNeedsConsent(userId);
    res.json(await getFullProfile(userId));
  }),
);

/** Accords donnés et retirés, avec leur version et leur date. */
profileRouter.get('/consents/history', ah(async (req, res) => { res.json({ items: await consentHistory(uid(req)) }); }));

/** Export RGPD (article 20) : toutes les données personnelles en JSON lisible. */
profileRouter.get(
  '/export',
  ah(async (req, res) => {
    const userId = uid(req);
    const [user, profile, reviews, reports, favorites, events, plans, conversations, contributions, sessions, aiUsage, eventFavorites, obstacles] = await Promise.all([
      prisma.user.findUniqueOrThrow({ where: { id: userId }, select: { id: true, email: true, displayName: true, createdAt: true, privacyAcceptedAt: true, privacyVersion: true, ageVersion: true, ageDeclaredAt: true, ageThreshold: true } }),
      getFullProfile(userId),
      prisma.review.findMany({ where: { userId } }),
      prisma.report.findMany({ where: { userId }, omit: { moderatorId: true } }),
      prisma.favorite.findMany({ where: { userId }, include: { place: { select: { name: true } } } }),
      prisma.calendarEvent.findMany({ where: { userId } }),
      prisma.plan.findMany({ where: { userId } }),
      prisma.conversation.findMany({ where: { userId }, omit: { contextEnc: true }, include: { messages: true } }),
      prisma.contribution.findMany({ where: { userId }, select: { id: true, placeId: true, key: true, value: true, status: true, moderationNote: true, createdAt: true, moderatedAt: true } }),
      // Sessions : métadonnées seulement, jamais les jetons (même hachés).
      prisma.refreshToken.findMany({ where: { userId }, select: { familyId: true, deviceLabel: true, createdAt: true, lastUsedAt: true, revokedAt: true, revokeReason: true } }),
      prisma.aiUsage.findMany({ where: { userId }, select: { day: true, calls: true } }),
      prisma.eventFavorite.findMany({ where: { userId }, include: { event: { select: { title: true, startDate: true } } } }),
      prisma.obstacleReport.findMany({ where: { userId }, omit: { moderatorId: true } }),
    ]);
    // Phase 3 : Freedom Life et Freedom Pass (jamais les empreintes de jetons de partage).
    const [lifeRoutines, helpers, shares, pass] = await Promise.all([
      prisma.lifeRoutine.findMany({ where: { userId }, include: { exceptions: true } }),
      prisma.helper.findMany({ where: { userId }, include: { availabilities: true, absences: true } }),
      prisma.shareLink.findMany({ where: { userId }, omit: { tokenHash: true, snapshotEnc: true } }),
      loadPass(userId),
    ]);
    const [together, togetherReports, togetherThreads, togetherGroups, togetherNotifications] = await Promise.all([
      togetherDashboard(userId, { full: true }),
      prisma.togetherReport.findMany({ where: { reporterId: userId }, select: { id: true, reportedAlias: true, reason: true, status: true, createdAt: true, moderatedAt: true, evidenceEnc: true } }),
      togetherHistory(userId),
      togetherGroupsExport(userId),
      togetherPrefsExport(userId),
    ]);
    // Vague 4 : âge déclaré (dates à venir seulement), règles acceptées, mesures de modération reçues.
    const [togetherEligibility, togetherSanctions] = await Promise.all([
      prisma.togetherEligibility.findUnique({ where: { userId }, omit: { userId: true } }),
      mySanctions(prisma, userId),
    ]);
    // Vague 3 : Freedom Admin et Copilot 3.0.
    const [adminCases, copilotSettings, copilotMemory, pushDevices] = await Promise.all([
      prisma.adminCase.findMany({ where: { userId }, include: { deadlines: true, history: true, items: true, pieces: { select: { slot: true, pieceId: true } }, deposits: true } }),
      prisma.copilotSettings.findUnique({ where: { userId } }),
      prisma.copilotMemory.findMany({ where: { userId } }),
      // Notifications push : date de l'accord par appareil, sans l'identifiant technique.
      prisma.pushDevice.findMany({ where: { userId }, select: { sessionId: true, createdAt: true } }),
    ]);
    // Vague 8 : historique des accords et retours de bêta.
    const [consents, betaFeedback, venueAnswers, outingSessions, ideaNotes, planEdits, reportDenials, outingReviews, outingTemplates, outingSettings, help, trips, lodgings, requests, accesses, equipment, phrases, adminPieces, homes, togetherCosts] = await Promise.all([consentHistory(userId), feedbackExport(userId), prisma.venueAnswer.findMany({ where: { userId }, omit: { userId: true } }), prisma.outingSession.findMany({ where: { userId }, omit: { userId: true, pending: true }, include: { revisions: true } }), prisma.ideaNote.findMany({ where: { userId }, omit: { userId: true } }), prisma.planEdit.findMany({ where: { userId }, omit: { userId: true } }), prisma.reportDenial.findMany({ where: { userId }, omit: { userId: true } }), prisma.outingReview.findMany({ where: { userId }, omit: { userId: true } }), prisma.outingTemplate.findMany({ where: { userId }, omit: { userId: true } }), prisma.outingSettings.findUnique({ where: { userId }, omit: { userId: true } }), helpExport(userId), tripsExport(userId), lodgingsExport(userId), requestsExport(userId), accessesExport(userId), equipmentExport(userId), phrasesExport(userId), piecesExport(userId), homesExport(userId), costsExport(userId)]);
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('Content-Disposition', 'attachment; filename="unlimited-export.json"');
    res.json({ exportedAt: new Date().toISOString(), user, profile, reviews, reports, favorites, events, plans, conversations, contributions, sessions, aiUsage, eventFavorites, obstacles, lifeRoutines, helpers, shares, freedomPass: pass.content, together: withoutOthersIds(together), togetherThreads: withoutOthersIds(togetherThreads), togetherGroups: withoutOthersIds(togetherGroups), togetherNotifications, togetherReports: togetherReports.map(({ evidenceEnc, ...r }) => ({ ...r, evidence: decryptText(evidenceEnc) })), togetherEligibility, togetherSanctions, adminCases, copilotSettings, copilotMemory, pushDevices, consents, betaFeedback, venueAnswers, outingSessions, ideaNotes, planEdits, reportDenials, outingReviews, outingTemplates, outingSettings, help, trips, lodgings, requests, accesses, equipment, phrases, adminPieces, homes, togetherCosts });
  }),
);

/** Suppression définitive du compte et de toutes les données associées (cascade). */
profileRouter.delete(
  '/',
  ah(async (req, res) => {
    const { password } = z.object({ password: z.string().min(1) }).parse(req.body);
    const user = await prisma.user.findUniqueOrThrow({ where: { id: uid(req) } });
    if (!(await bcrypt.compare(password, user.passwordHash))) {
      throw new HttpError(403, 'invalid_password', 'Mot de passe incorrect');
    }
    await prisma.user.delete({ where: { id: user.id } });
    res.status(204).end();
  }),
);
