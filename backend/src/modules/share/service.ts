import type { Request } from 'express';
import type { Prisma, ShareKind, ShareLink } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { config } from '../../config';
import { HttpError } from '../../lib/errors';
import { logger } from '../../lib/logger';
import { randomToken, sha256 } from '../../lib/crypto';

/**
 * Liens de partage révocables (planning sélectif, abonnement iCalendar, Freedom Pass).
 *  - le jeton (48 octets aléatoires) n'est renvoyé qu'à la création ; seule son empreinte est stockée ;
 *  - chaque lien a une date d'expiration ; un lien expiré ou révoqué répond 410 et son contenu figé est effacé ;
 *  - le titulaire voit le nombre de consultations et la dernière date, jamais qui a consulté (aucune IP stockée).
 */
export const MAX_ACTIVE_SHARES = 20;

export function publicBase(req: Request) {
  return (config.PUBLIC_BASE_URL ?? `${req.protocol}://${req.get('host')}`).replace(/\/+$/, '');
}

export async function createShare(
  userId: string,
  kind: ShareKind,
  data: { scope: Prisma.InputJsonValue; expiresAt: Date; label?: string | null; snapshotEnc?: string | null },
) {
  const active = await prisma.shareLink.count({ where: { userId, revokedAt: null, OR: [{ expiresAt: null }, { expiresAt: { gt: new Date() } }] } });
  if (active >= MAX_ACTIVE_SHARES) throw new HttpError(409, 'too_many_shares', `Vous avez déjà ${MAX_ACTIVE_SHARES} partages actifs : révoquez-en avant d’en créer un autre.`);
  const token = randomToken();
  const share = await prisma.shareLink.create({
    data: { userId, kind, tokenHash: sha256(token), scope: data.scope, expiresAt: data.expiresAt, label: data.label ?? null, snapshotEnc: data.snapshotEnc ?? null },
  });
  return { share, token };
}

export const shareState = (s: Pick<ShareLink, 'revokedAt' | 'expiresAt'>, now = new Date()) =>
  s.revokedAt ? 'revoked' : s.expiresAt && s.expiresAt <= now ? 'expired' : 'active';

export function shareView(s: ShareLink, now = new Date()) {
  return {
    id: s.id,
    kind: s.kind,
    label: s.label,
    scope: s.scope,
    state: shareState(s, now),
    expiresAt: s.expiresAt,
    revokedAt: s.revokedAt,
    createdAt: s.createdAt,
    accessCount: s.accessCount,
    lastAccessAt: s.lastAccessAt,
  };
}

/** Résout un jeton public. 404 si inconnu (ou d'un autre type), 410 si expiré ou révoqué. */
export async function resolveShare(token: string, kind: ShareKind, now = new Date()) {
  if (!/^[\w-]{20,100}$/.test(token)) throw new HttpError(404, 'not_found', 'Lien inconnu');
  const s = await prisma.shareLink.findUnique({ where: { tokenHash: sha256(token) } });
  if (!s || s.kind !== kind) throw new HttpError(404, 'not_found', 'Lien inconnu');
  const state = shareState(s, now);
  if (state !== 'active') {
    // Minimisation : le contenu figé d'un lien terminé n'est pas conservé.
    if (s.snapshotEnc) await prisma.shareLink.update({ where: { id: s.id }, data: { snapshotEnc: null } });
    throw new HttpError(410, state === 'revoked' ? 'share_revoked' : 'share_expired', state === 'revoked' ? 'Ce partage a été révoqué par son titulaire.' : 'Ce partage a expiré.');
  }
  await prisma.shareLink.update({ where: { id: s.id }, data: { accessCount: { increment: 1 }, lastAccessAt: now } });
  return s;
}

export async function listShares(userId: string, kinds: ShareKind[]) {
  const rows = await prisma.shareLink.findMany({ where: { userId, kind: { in: kinds } }, orderBy: { createdAt: 'desc' }, take: 50 });
  const now = new Date();
  return rows.map((s) => shareView(s, now));
}

/** Révocation immédiate : le lien cesse de fonctionner à la requête suivante. */
export async function revokeShare(userId: string, id: string, kinds: ShareKind[]) {
  const r = await prisma.shareLink.updateMany({ where: { id, userId, kind: { in: kinds }, revokedAt: null }, data: { revokedAt: new Date(), snapshotEnc: null } });
  if (!r.count) {
    const exists = await prisma.shareLink.findFirst({ where: { id, userId, kind: { in: kinds } }, select: { id: true } });
    if (!exists) throw new HttpError(404, 'not_found', 'Partage introuvable');
  }
}

/** Efface le contenu figé des liens expirés, même si personne ne les rouvre. */
export async function purgeExpiredShares(now = new Date()) {
  const r = await prisma.shareLink.updateMany({ where: { snapshotEnc: { not: null }, expiresAt: { lte: now } }, data: { snapshotEnc: null } });
  if (r.count) logger.info({ count: r.count }, 'contenus de partages expirés effacés');
  return r.count;
}

/** Au démarrage puis toutes les heures : une carte partagée peut n'être valable que quelques minutes. */
export function scheduleShareRetention() {
  const run = () => purgeExpiredShares().catch((err) => logger.warn({ err: (err as Error).message }, 'effacement des partages expirés échoué'));
  void run();
  setInterval(run, 3600_000).unref();
}
