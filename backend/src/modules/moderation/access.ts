// Règles communes de la modération Together : conflits d'intérêts, priorité, prise en charge, contenu d'un signalement.
import type { Prisma } from '@prisma/client';
import type { Tx } from '../../lib/prisma';
import { decryptText } from '../../lib/crypto';
import { HttpError } from '../../lib/errors';
import { activeSanction, isMinor } from '../together/safety';

const DAY = 86400_000;
/** Profondeur de l'historique lu par la modération (une mesure encore en cours reste toujours visible). */
export const HISTORY_DAYS = 365;
export const historyStart = (now = new Date()) => new Date(now.getTime() - HISTORY_DAYS * DAY);

// ── Qui peut traiter quoi ──
/** Signalements ouverts dont je ne suis ni l'auteur ni la personne visée. */
export const openReports = (me: string) => ({ status: 'OPEN', reporterId: { not: me }, reportedId: { not: me } }) satisfies Prisma.TogetherReportWhereInput;
export const urgentReports = () => {
  const minor = { togetherEligibility: { is: { adultFrom: { gt: new Date() } } } };
  return { OR: [{ reason: 'MINOR_SAFETY' }, { reporter: { is: minor } }, { reported: { is: minor } }] } satisfies Prisma.TogetherReportWhereInput;
};
/** Mesures qui ne me concernent pas : ni prises envers moi, ni nées de mon signalement. */
export const foreignSanction = (me: string) => ({
  userId: { not: me }, OR: [{ report: { is: null } }, { report: { is: { reporterId: { not: me } } } }],
}) satisfies Prisma.TogetherSanctionWhereInput;
export const openAppeals = (me: string) => ({ status: 'OPEN', sanction: { is: foreignSanction(me) } }) satisfies Prisma.TogetherAppealWhereInput;

export const moderators = async (tx: Tx) => (await tx.user.findMany({ where: { role: 'MODERATOR' }, select: { id: true } })).map((u) => u.id);
/** Un réexamen revient à une autre personne que l'auteur de la mesure, dès qu'il en existe une sans lien avec l'affaire. */
export const canReview = (team: string[], me: string, s: { moderatorId: string | null; userId: string; report?: { reporterId: string } | null }) =>
  s.moderatorId !== me || !team.some((id) => ![me, s.userId, s.report?.reporterId].includes(id));

/**
 * Le rôle peut être retiré pendant qu'une décision s'écrit. Relu ici, ligne verrouillée jusqu'à la fin de la transaction :
 * soit la décision passe avant le retrait, soit elle est refusée.
 */
export async function assertModerator(tx: Tx, me: string) {
  const rows = await tx.$queryRaw<{ role: string }[]>`SELECT "role"::text AS role FROM "User" WHERE "id" = ${me} FOR SHARE`;
  if (rows[0]?.role !== 'MODERATOR') throw new HttpError(403, 'forbidden', 'Réservé à la modération');
}

/** « Vous » ou « une autre personne » : jamais de nom, d'e-mail ni d'identifiant. Nul si son compte n'existe plus. */
export const author = (id: string | null, me: string) => (id === null ? null : id === me ? 'ME' as const : 'OTHER' as const);

// ── Prise en charge ──
export const CLAIM_MINUTES = 30;
type Claimed = { claimedById: string | null; claimedAt: Date | null; claimedBy: { role: string } | null };
/** Prise en charge en cours. Elle tombe seule après 30 minutes, ou si son auteur a quitté la modération. */
export function claimOf(r: Claimed, me: string, now = new Date()) {
  if (!r.claimedById || !r.claimedAt || r.claimedBy?.role !== 'MODERATOR') return null;
  const until = new Date(r.claimedAt.getTime() + CLAIM_MINUTES * 60_000);
  return until > now ? { mine: r.claimedById === me, until } : null;
}
export function assertNotClaimed(r: Claimed, me: string, now = new Date()) {
  const claim = claimOf(r, me, now);
  if (claim && !claim.mine) throw new HttpError(409, 'report_claimed', 'Une autre personne de la modération traite déjà ce signalement. Il se libère tout seul au bout de 30 minutes.');
}

// ── Contenu d'un signalement ──
const eligibility = { select: { togetherEligibility: { select: { adultFrom: true } } } } as const;
export const reportSelect = {
  id: true, reason: true, reportedAlias: true, createdAt: true, evidenceEnc: true, reportedId: true,
  claimedById: true, claimedAt: true, claimedBy: { select: { role: true } },
  reporter: eligibility, reported: { select: { ...eligibility.select, togetherProfile: { select: { alias: true } } } },
} satisfies Prisma.TogetherReportSelect;
type ReportRow = Prisma.TogetherReportGetPayload<{ select: typeof reportSelect }>;

/** Ce que lit la modération : ni l'auteur du signalement, ni l'identifiant de la personne signalée. */
export async function reportDto(tx: Tx, { reported, reporter, evidenceEnc, reportedId, claimedById, claimedAt, claimedBy, ...r }: ReportRow, me: string) {
  const [past, active] = await Promise.all([
    tx.togetherSanction.groupBy({ by: ['kind'], where: { userId: reportedId, liftedAt: null, createdAt: { gt: historyStart() } }, _count: true }),
    activeSanction(tx, reportedId),
  ]);
  return {
    ...r, currentAlias: reported.togetherProfile?.alias ?? null, evidence: decryptText(evidenceEnc),
    minorInvolved: isMinor(reported.togetherEligibility) || isMinor(reporter.togetherEligibility),
    previous: Object.fromEntries(past.map((p) => [p.kind, p._count])),
    active: active ? { kind: active.kind, endsAt: active.endsAt } : null,
    claim: claimOf({ claimedById, claimedAt, claimedBy }, me),
  };
}
