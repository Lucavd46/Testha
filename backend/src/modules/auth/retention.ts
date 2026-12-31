import { logger } from '../../lib/logger';
import { prisma } from '../../lib/prisma';
import { consultsOver } from '../together/consults';

const DAY = 86400_000;
/** Une session ou un partage terminé reste visible 30 jours (« Sessions et appareils », « Mes partages »), puis disparaît. */
export const ENDED_DAYS = 30;
/** Retours de bêta : 90 jours après traitement, un an au plus après l'envoi. Durées à confirmer (docs/PRIVACY_BETA.md). */
export const FEEDBACK_DONE_DAYS = 90;
export const FEEDBACK_MAX_DAYS = 365;

/** Efface ce qui ne sert plus. Une session active, un partage ouvert ou un code valable ne sont jamais touchés. */
export async function purgeAccounts(now = new Date()) {
  const ago = (days: number) => new Date(now.getTime() - days * DAY);
  const ended = ago(ENDED_DAYS);
  const over = [{ expiresAt: { lt: ended } }, { revokedAt: { lt: ended } }];
  const [sessions, shares, invitations, resetCodes, feedback, freeRanges] = await prisma.$transaction([
    prisma.refreshToken.deleteMany({ where: { OR: over } }),
    prisma.shareLink.deleteMany({ where: { OR: over } }),
    prisma.invitation.deleteMany({ where: { OR: over } }),
    prisma.passwordResetCode.deleteMany({ where: { OR: [{ expiresAt: { lt: ago(1) } }, { usedAt: { lt: ago(1) } }] } }),
    prisma.betaFeedback.deleteMany({ where: { OR: [{ status: 'DONE', statusAt: { lt: ago(FEEDBACK_DONE_DAYS) } }, { createdAt: { lt: ago(FEEDBACK_MAX_DAYS) } }] } }),
    prisma.togetherConsultAnswer.deleteMany({ where: consultsOver(now) }),
  ]);
  const counts = { sessions: sessions.count, shares: shares.count, invitations: invitations.count, resetCodes: resetCodes.count, feedback: feedback.count, freeRanges: freeRanges.count };
  if (Object.values(counts).some(Boolean)) logger.info(counts, 'données périmées effacées');
  return counts;
}

/** Purge au démarrage puis toutes les 24 h (le minuteur ne retient pas le processus). */
export function scheduleAccountRetention() {
  const run = () => purgeAccounts().catch((err) => logger.warn({ err: (err as Error).name }, 'purge des comptes échouée'));
  void run();
  setInterval(run, DAY).unref();
}
