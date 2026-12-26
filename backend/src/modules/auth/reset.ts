import { createHash, timingSafeEqual } from 'node:crypto';
import bcrypt from 'bcryptjs';
import { HttpError } from '../../lib/errors';
import { prisma } from '../../lib/prisma';
import { codeHash, readableCode } from './codes';
import { revokeAllForUser } from './sessions';

/**
 * Mot de passe oublié, sans service d'e-mail : l'équipe crée un code (`npm run reset-code -- <email>`) après avoir
 * vérifié à qui elle parle, puis le transmet. Usage unique, 30 minutes, 5 essais, empreinte seule en base.
 */
export const RESET_MINUTES = 30;
export const RESET_ATTEMPTS = 5;

/** Un nouveau code remplace les précédents. */
export async function createResetCode(userId: string) {
  const code = readableCode(3);
  const expiresAt = new Date(Date.now() + RESET_MINUTES * 60_000);
  await prisma.$transaction([
    prisma.passwordResetCode.deleteMany({ where: { userId } }),
    prisma.passwordResetCode.create({ data: { userId, codeHash: codeHash(code), expiresAt } }),
  ]);
  return { code, expiresAt };
}

/** Même réponse pour un compte inconnu, sans code, un mauvais code, un code périmé ou déjà utilisé. */
const refused = () =>
  new HttpError(400, 'reset_invalid', 'Ce code ne fonctionne pas : il est incorrect, périmé ou déjà utilisé. Vérifiez l’adresse e-mail et le code, ou demandez un nouveau code.');

const same = (a: string, b: string) => timingSafeEqual(createHash('sha256').update(a).digest(), createHash('sha256').update(b).digest());

export async function resetPassword(email: string, code: string, newPassword: string) {
  // Calculé dans tous les cas, avant toute recherche : le temps de réponse ne dit pas si le compte existe.
  const passwordHash = await bcrypt.hash(newPassword, 12);
  const now = new Date();
  const pending = await prisma.passwordResetCode.findFirst({
    where: { user: { email }, usedAt: null, expiresAt: { gt: now }, attempts: { lt: RESET_ATTEMPTS } },
    orderBy: { createdAt: 'desc' },
  });
  if (!pending) throw refused();
  // L'essai est compté avant la comparaison : des essais simultanés ne dépassent jamais la limite.
  const counted = await prisma.passwordResetCode.updateMany({
    where: { id: pending.id, usedAt: null, expiresAt: { gt: now }, attempts: { lt: RESET_ATTEMPTS } },
    data: { attempts: { increment: 1 } },
  });
  if (!counted.count || !same(codeHash(code), pending.codeHash)) throw refused();
  await prisma.$transaction(async (tx) => {
    const used = await tx.passwordResetCode.updateMany({ where: { id: pending.id, usedAt: null }, data: { usedAt: now } });
    if (!used.count) throw refused();
    await tx.user.update({ where: { id: pending.userId }, data: { passwordHash } });
    await revokeAllForUser(pending.userId, 'password_reset', tx);
  });
}
