// Notifications push : qui prévenir après une action dans Together.
// La décision reprend exactement l'écran d'activité (préférences, groupes coupés, blocages, accès suspendu) :
// si la personne ne verrait rien de nouveau en ouvrant Together, rien n'est envoyé.
import { prisma } from '../../lib/prisma';
import { decryptText } from '../../lib/crypto';
import { logger } from '../../lib/logger';
import { localParts } from '../../lib/tz';
import { activityFor } from '../together/activity';
import { snapshot } from '../together/core';
import { togetherOpen } from '../together/launch';
import { accessStatus } from '../together/safety';
import { pushEnabled, sendPush } from './fcm';

/** Pendant une rafale de messages non lus, une notification par minute suffit. */
const BURST_MS = 60_000;

/** Heures calmes, à l'heure de la personne ; peuvent passer minuit. */
export function isQuiet(prefs: { quietStart: string | null; quietEnd: string | null }, now: Date, tz: string) {
  const { quietStart: a, quietEnd: b } = prefs;
  if (!a || !b || a === b) return false;
  const p = localParts(now, tz);
  const t = `${String(p.hour).padStart(2, '0')}:${String(p.minute).padStart(2, '0')}`;
  return a < b ? t >= a && t < b : t >= a || t < b;
}

const activeSessions = async (sessionIds: string[]) =>
  new Set((await prisma.refreshToken.findMany({
    where: { familyId: { in: sessionIds }, revokedAt: null, expiresAt: { gt: new Date() } }, select: { familyId: true },
  })).map((r) => r.familyId));

/** Nouveauté la plus récente que la personne verrait en ouvrant Together maintenant, ou rien. */
async function newestFor(userId: string, now: Date) {
  if (!await togetherOpen()) return null;
  return snapshot(async (tx) => {
    const me = await tx.togetherProfile.findUnique({ where: { userId }, select: { id: true, userId: true } });
    if (!me) return null;
    // Même barrière que les routes Together : accès suspendu, ou âge et règles à confirmer.
    const access = await accessStatus(tx, userId, true);
    if (access.locked || access.fields.mustConfirm) return null;
    const [{ items, prefs }, profile] = [await activityFor(tx, me), await tx.profile.findUnique({ where: { userId }, select: { timeZone: true } })];
    return isQuiet(prefs, now, profile?.timeZone ?? 'Europe/Paris') ? null : items[0] ?? null;
  });
}

/** Prévient une personne s'il y a, pour elle, une nouveauté pas encore annoncée. */
export async function notifyUser(userId: string, now = new Date()) {
  const devices = await prisma.pushDevice.findMany({ where: { userId } });
  if (!devices.length) return;
  const sessions = await activeSessions(devices.map((d) => d.sessionId));
  const newest = await newestFor(userId, now);
  if (!newest) return;
  for (const d of devices) {
    if (!sessions.has(d.sessionId) || newest.at <= d.notifiedAt) continue;
    if (newest.count > 1 && now.getTime() - d.notifiedAt.getTime() < BURST_MS) continue;
    // Réservation atomique : deux actions simultanées n'envoient qu'une notification.
    const claim = await prisma.pushDevice.updateMany({ where: { id: d.id, notifiedAt: d.notifiedAt }, data: { notifiedAt: newest.at } });
    if (!claim.count) continue;
    // Juste avant l'envoi : l'appareil, la session et la nouveauté sont relus (blocage, déconnexion ou suspension entre-temps).
    const still = async () => {
      if (!await prisma.pushDevice.count({ where: { id: d.id, userId, sessionId: d.sessionId } }) || !(await activeSessions([d.sessionId])).size) return false;
      const again = await newestFor(userId, new Date());
      return again !== null && again.at >= newest.at;
    };
    const result = await sendPush(decryptText(d.fidEnc)!, still);
    if (result === 'gone') await prisma.pushDevice.deleteMany({ where: { id: d.id } });
    if (result === 'failed' || result === 'cancelled') await prisma.pushDevice.updateMany({ where: { id: d.id, notifiedAt: newest.at }, data: { notifiedAt: d.notifiedAt } });
  }
}

const pending = new Set<Promise<void>>();
/** Après la réponse HTTP : un incident chez Google ne ralentit ni n'annule jamais l'action de la personne. */
function later(actorId: string, recipients: () => Promise<string[]>) {
  if (!pushEnabled()) return;
  const job = (async () => {
    for (const userId of await recipients()) if (userId !== actorId) await notifyUser(userId);
  })().catch((err) => logger.warn({ err: (err as Error).message }, 'notification push abandonnée'));
  pending.add(job);
  void job.finally(() => pending.delete(job));
}
/** Réservé aux tests : attend la fin des envois en cours. */
export const pushIdle = async () => { while (pending.size) await Promise.all(pending); };

export const notifyProfile = (actorId: string, profileId: string) => later(actorId, async () =>
  (await prisma.togetherProfile.findMany({ where: { id: profileId }, select: { userId: true } })).map((p) => p.userId));

export const notifyConnection = (actorId: string, connectionId: string) => later(actorId, async () => {
  const c = await prisma.togetherConnection.findUnique({ where: { id: connectionId }, select: { low: { select: { userId: true } }, high: { select: { userId: true } } } });
  return c ? [c.low.userId, c.high.userId] : [];
});

export const notifyGroup = (actorId: string, groupId: string) => later(actorId, async () =>
  (await prisma.togetherGroupMember.findMany({ where: { groupId, joinedAt: { not: null } }, select: { profile: { select: { userId: true } } } })).map((m) => m.profile.userId));

/** Oublie les appareils dont la session est terminée ou expirée (30 jours sans ouvrir l'application). */
export async function purgePushDevices() {
  const devices = await prisma.pushDevice.findMany({ select: { id: true, sessionId: true } });
  if (!devices.length) return 0;
  const sessions = await activeSessions(devices.map((d) => d.sessionId));
  return (await prisma.pushDevice.deleteMany({ where: { id: { in: devices.filter((d) => !sessions.has(d.sessionId)).map((d) => d.id) } } })).count;
}
export function schedulePushRetention() {
  const run = () => purgePushDevices().catch((err) => logger.warn({ err: (err as Error).message }, 'purge des appareils échouée'));
  void run();
  setInterval(run, 24 * 3600_000).unref();
}
