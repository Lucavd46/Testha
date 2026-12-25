import { prisma } from '../../lib/prisma';
import { encryptJson } from '../../lib/crypto';
import { consentRequired, COVERED, NEEDS_CONSENT_VERSION } from './consentText';
import { EMPTY_SENSITIVE, getFullProfile } from './service';

/** Même règle que revealsCare, pour la base. */
const CARE_ITEMS = { OR: [{ category: { in: ['CARE' as const, 'HUMAN_AID' as const] } }, { prescribed: true }, { helperId: { not: null } }] };

export async function assertNeedsConsent(userId: string) {
  const p = await prisma.profile.findUnique({ where: { userId }, select: { needsConsentVersion: true } });
  if (p?.needsConsentVersion !== NEEDS_CONSENT_VERSION) throw consentRequired();
}

/** Retrait : l'accord disparaît, et avec lui tout ce qu'il couvrait, partages du Freedom Pass et du planning compris. */
export async function withdrawNeedsConsent(userId: string, { everything = false } = {}) {
  const { sensitive } = await getFullProfile(userId);
  const kept = everything ? EMPTY_SENSITIVE : { ...sensitive, ...Object.fromEntries(COVERED.map((k) => [k, EMPTY_SENSITIVE[k]])) };
  const now = new Date();
  await prisma.$transaction([
    // Date de retrait : seulement s'il y avait un accord à retirer.
    prisma.profile.updateMany({ where: { userId, NOT: { needsConsentAt: null } }, data: { needsConsentWithdrawnAt: now } }),
    prisma.profile.update({
      where: { userId },
      data: { sensitiveEnc: encryptJson(kept), mobilityModes: [], transportPrefs: [], needsConsentVersion: null, needsConsentAt: null },
    }),
    prisma.shareLink.updateMany({ where: { userId, kind: { in: ['PASS', 'SCHEDULE'] }, revokedAt: null }, data: { revokedAt: now, snapshotEnc: null } }),
    prisma.freedomPass.deleteMany({ where: { userId } }),
    // Soins et aides : avant les aides elles-mêmes, dont la suppression détacherait les éléments liés.
    prisma.calendarEvent.deleteMany({ where: { userId, ...CARE_ITEMS } }),
    prisma.lifeRoutine.deleteMany({ where: { userId, ...CARE_ITEMS } }),
    prisma.helper.deleteMany({ where: { userId } }),
    prisma.adminCase.deleteMany({ where: { userId } }),
  ]);
}
