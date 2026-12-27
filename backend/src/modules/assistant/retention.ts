import { prisma } from '../../lib/prisma';
import { config } from '../../config';
import { logger } from '../../lib/logger';

/** Supprime les conversations inactives depuis plus de CONVERSATION_RETENTION_DAYS jours. */
export async function purgeOldConversations(now = new Date()) {
  const cutoff = new Date(now.getTime() - config.CONVERSATION_RETENTION_DAYS * 86400_000);
  const r = await prisma.conversation.deleteMany({ where: { updatedAt: { lt: cutoff } } });
  if (r.count) logger.info({ count: r.count }, 'conversations expirées supprimées');
  // Modifications de plan : une préparation oubliée et l'état d'avant une application ne servent plus.
  await prisma.planEdit.deleteMany({ where: { updatedAt: { lt: new Date(now.getTime() - 30 * 86400_000) } } });
  return r.count;
}

/** Purge au démarrage puis toutes les 24 h (le minuteur ne retient pas le processus). */
export function scheduleRetention() {
  const run = () => purgeOldConversations().catch((err) => logger.warn({ err: (err as Error).message }, 'purge des conversations échouée'));
  void run();
  setInterval(run, 24 * 3600_000).unref();
}
