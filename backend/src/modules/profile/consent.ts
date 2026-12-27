import { prisma } from '../../lib/prisma';
import type { Prisma } from '@prisma/client';
import type { PlanContent } from '../planner/engine';
import { encryptJson } from '../../lib/crypto';
import { consentRequired, COVERED, NEEDS_CONSENT_VERSION } from './consentText';
import { EMPTY_SENSITIVE, getFullProfile } from './service';
import { eraseLodgings } from '../lodgings/service';
import { eraseAccesses } from '../accesses/service';
import { erasePieces } from '../admin/pieces';
import { erasePhrases } from '../phrases/routes';
import { eraseHomes } from '../homes/service';
import { eraseEquipment } from '../equipment/service';
import { eraseRequests } from '../requests/service';
import { withoutAssistance } from '../trips/service';

/** Même règle que revealsCare, pour la base. */
const CARE_ITEMS = { OR: [{ category: { in: ['CARE' as const, 'HUMAN_AID' as const] } }, { prescribed: true }, { helperId: { not: null } }] };

export async function assertNeedsConsent(userId: string) {
  const p = await prisma.profile.findUnique({ where: { userId }, select: { needsConsentVersion: true } });
  if (p?.needsConsentVersion !== NEEDS_CONSENT_VERSION) throw consentRequired();
}

/** Étapes d'un plan dont les textes découlent des besoins, du fauteuil ou des transports, ou citent un soin du planning. */
const FROM_NEEDS = new Set(['accessibility', 'tickets', 'transport', 'timing', 'routines', 'preparation', 'alternatives']);

/** Plan réduit à ce que l'accord ne couvrait pas : le lieu et les horaires. */
export function withoutNeeds({ travel: _travel, needReasons: _reasons, newRuleReasons: _rules, findings: _findings, headline: _headline, adjustments: _adjustments, door: _door, ...c }: PlanContent): PlanContent {
  return {
    ...c,
    feasibilityReasons: [],
    place: c.place && { ...c.place, needs: [] },
    alternatives: c.alternatives.map((a) => ({ ...a, needs: [] })),
    steps: c.steps.map((s) => (FROM_NEEDS.has(s.id) ? { ...s, details: ['Détails effacés : vous avez retiré votre accord.'], userActions: [] } : s)),
  };
}

/** Retrait : l'accord cesse (sa trace reste dans l'historique), et avec lui tout ce qu'il couvrait, partages du Freedom Pass et du planning compris. */
export async function withdrawNeedsConsent(userId: string, { everything = false } = {}) {
  const { sensitive } = await getFullProfile(userId);
  const kept = everything ? EMPTY_SENSITIVE : { ...sensitive, ...Object.fromEntries(COVERED.map((k) => [k, EMPTY_SENSITIVE[k]])) };
  const now = new Date();
  const plans = await prisma.plan.findMany({ where: { userId }, select: { id: true, content: true } });
  await prisma.$transaction(async (tx) => {
    // Date de retrait et trace dans l'historique : seulement s'il y avait un accord à retirer.
    const before = await tx.profile.findUniqueOrThrow({ where: { userId }, select: { needsConsentVersion: true } });
    const withdrawn = await tx.profile.updateMany({ where: { userId, NOT: { needsConsentAt: null } }, data: { needsConsentWithdrawnAt: now, needsConsentAt: null } });
    if (withdrawn.count) await tx.consentRecord.create({ data: { userId, type: 'NEEDS', version: before.needsConsentVersion ?? 'non enregistrée', granted: false, createdAt: now } });
    await tx.profile.update({
      where: { userId },
      data: { sensitiveEnc: encryptJson(kept), mobilityModes: [], transportPrefs: [], needsConsentVersion: null },
    });
    await tx.shareLink.updateMany({ where: { userId, kind: { in: ['PASS', 'SCHEDULE'] }, revokedAt: null }, data: { revokedAt: now, snapshotEnc: null } });
    await tx.freedomPass.deleteMany({ where: { userId } });
    // Soins et aides : avant les aides elles-mêmes, dont la suppression détacherait les éléments liés.
    await tx.calendarEvent.deleteMany({ where: { userId, ...CARE_ITEMS } });
    await tx.lifeRoutine.deleteMany({ where: { userId, ...CARE_ITEMS } });
    // Besoins d'aide, exceptions et demandes envoyées : les personnes sollicitées n'y ont plus accès.
    await tx.helpNeed.deleteMany({ where: { userId } });
    await tx.helper.deleteMany({ where: { userId } });
    await tx.adminCase.deleteMany({ where: { userId } });
    await erasePieces(tx, userId);
    // Les réponses des lieux disent quels besoins ont été demandés.
    await tx.venueAnswer.deleteMany({ where: { userId } });
    await eraseLodgings(tx, userId);
    await eraseRequests(tx, userId);
    await eraseAccesses(tx, userId);
    await eraseEquipment(tx, userId);
    await eraseHomes(tx, userId);
    await erasePhrases(tx, userId);
    await tx.outingSession.deleteMany({ where: { userId } });
    await tx.planEdit.deleteMany({ where: { userId } });
    // Bilans et modèles parlent d'obstacles et de durées liés aux besoins ; la marge en découle.
    await tx.outingReview.deleteMany({ where: { userId } });
    await tx.outingTemplate.deleteMany({ where: { userId } });
    await tx.outingSettings.updateMany({ where: { userId }, data: { marginConsentAt: null, marginMinutes: null, marginResetAt: now } });
    // Une idée écartée peut dire pourquoi ; les réglages (budget, durée) ne disent rien des besoins.
    await tx.ideaNote.deleteMany({ where: { userId, NOT: { ref: 'settings' } } });
    await withoutAssistance(tx, userId);
    for (const p of plans) await tx.plan.updateMany({ where: { id: p.id, userId }, data: { content: withoutNeeds(p.content as unknown as PlanContent) as unknown as Prisma.InputJsonValue } });
  }, { timeout: 20_000 });
}

/** Historique des accords, le plus récent d'abord. Les règles de Together gardent leur dernière acceptation à part. */
export async function consentHistory(userId: string) {
  const [records, rules] = await Promise.all([
    prisma.consentRecord.findMany({ where: { userId }, orderBy: [{ createdAt: 'desc' }, { id: 'asc' }], select: { type: true, version: true, granted: true, createdAt: true } }),
    prisma.togetherEligibility.findUnique({ where: { userId }, select: { rulesVersion: true, rulesAcceptedAt: true } }),
  ]);
  const together = rules?.rulesVersion && rules.rulesAcceptedAt ? [{ type: 'TOGETHER_RULES' as const, version: rules.rulesVersion, granted: true, createdAt: rules.rulesAcceptedAt }] : [];
  return [...records, ...together].sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime());
}
