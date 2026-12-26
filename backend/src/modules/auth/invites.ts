import { timingSafeEqual } from 'node:crypto';
import { config } from '../../config';
import { sha256 } from '../../lib/crypto';
import { HttpError } from '../../lib/errors';
import { prisma, type Tx } from '../../lib/prisma';
import { codeHash, readableCode } from './codes';

/** Bêta privée : un code est exigé dès qu'un code commun est défini, ou si seules les invitations personnelles comptent. */
export const inviteRequired = () => Boolean(config.BETA_INVITE_CODE) || config.BETA_INVITE_ONLY === 'true';

/** Comparaison en temps constant (empreintes de même longueur). */
const sameSecret = (a: string, b: string) => timingSafeEqual(Buffer.from(sha256(a), 'hex'), Buffer.from(sha256(b), 'hex'));

/** Une seule réponse pour un code inconnu, périmé, révoqué ou déjà utilisé. */
const invalid = () =>
  new HttpError(403, 'invite_invalid', 'Ce code d’invitation est incorrect, périmé ou déjà utilisé. Demandez-en un autre à la personne qui vous a invité.');

const usable = (code: string, now: Date) => ({ codeHash: codeHash(code), revokedAt: null, expiresAt: { gt: now }, uses: { lt: prisma.invitation.fields.maxUses } });

/** Avant de dire si une adresse est déjà prise : sans invitation valable, on n'apprend rien sur les comptes. */
export async function checkInvite(code: string | undefined) {
  if (!inviteRequired()) return;
  if (!code) throw new HttpError(403, 'invite_required', 'Un code d’invitation est nécessaire pendant la bêta privée');
  if (config.BETA_INVITE_CODE && sameSecret(code, config.BETA_INVITE_CODE)) return;
  if (!(await prisma.invitation.count({ where: usable(code, new Date()) }))) throw invalid();
}

/**
 * Consomme une invitation dans la transaction d'inscription. La condition est vérifiée par l'UPDATE lui-même :
 * de deux inscriptions simultanées sur un code à usage unique, une seule obtient la ligne ; l'autre est annulée.
 */
export async function consumeInvite(tx: Tx, code: string | undefined) {
  if (!inviteRequired() || !code || (config.BETA_INVITE_CODE && sameSecret(code, config.BETA_INVITE_CODE))) return;
  const r = await tx.invitation.updateMany({ where: usable(code, new Date()), data: { uses: { increment: 1 } } });
  if (!r.count) throw invalid();
}

export interface InviteOptions {
  label?: string;
  maxUses: number;
  days: number;
}

/** Crée une invitation. Le code n'existe que dans la valeur renvoyée : la base ne garde que son empreinte. */
export async function createInvite({ label, maxUses, days }: InviteOptions) {
  const code = readableCode(4);
  const row = await prisma.invitation.create({
    data: { codeHash: codeHash(code), label: label?.trim() || null, maxUses, expiresAt: new Date(Date.now() + days * 86400_000) },
  });
  return { code, row };
}

export async function revokeInvite(id: string) {
  return (await prisma.invitation.updateMany({ where: { id, revokedAt: null }, data: { revokedAt: new Date() } })).count > 0;
}

export function inviteState(i: { uses: number; maxUses: number; expiresAt: Date; revokedAt: Date | null }, now = new Date()) {
  if (i.revokedAt) return 'révoquée';
  if (i.expiresAt <= now) return 'expirée';
  return i.uses >= i.maxUses ? 'utilisée' : 'valable';
}
