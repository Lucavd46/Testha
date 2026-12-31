// Espace de travail des modérateurs de Together : vue d'ensemble, dossier, prise en charge, historique, levée.
// Le rôle et « Cache-Control: no-store » viennent de moderationRouter, qui monte ce routeur.
import { Router } from 'express';
import { z } from 'zod';
import { pendingReports } from '../places/reports';
import type { Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { decryptText, encryptText } from '../../lib/crypto';
import { ah, HttpError, notFound } from '../../lib/errors';
import { serial } from '../together/core';
import { effectiveSanction, sanctionState } from '../together/safety';
import { launchState } from '../together/launch';
import { claimsFor } from './claims';
import { pendingDescriptions, pendingReviews } from './texts';
import {
  assertModerator, assertNotClaimed, author, canReview, claimOf, foreignSanction, historyStart, moderators, openAppeals, openReports, reportDto, reportSelect, urgentReports,
} from './access';

export const workspaceRouter = Router();
const idOf = (v: unknown) => z.string().uuid().parse(v);
const selfModeration = (message: string) => new HttpError(403, 'self_moderation', message);

// ── Vue d'ensemble ──
workspaceRouter.get('/overview', ah(async (req, res) => {
  const me = uid(req);
  const open = openReports(me);
  const summary = (r: { _count: number; _min: { createdAt: Date | null } }) => ({ count: r._count, oldestAt: r._min.createdAt });
  const dated = { _count: true, _min: { createdAt: true } } as const;
  const [reports, urgent, claimed, appeals, contributions, placeReports, obstacles, activeMeasures, team, texts, descriptions, handled] = await Promise.all([
    prisma.togetherReport.aggregate({ where: open, ...dated }),
    prisma.togetherReport.aggregate({ where: { AND: [open, urgentReports()] }, ...dated }),
    prisma.togetherReport.findMany({ where: { ...open, claimedById: { not: null } }, select: { claimedById: true, claimedAt: true, claimedBy: { select: { role: true } } } }),
    prisma.togetherAppeal.findMany({
      where: openAppeals(me), orderBy: { createdAt: 'asc' },
      select: { id: true, createdAt: true, sanction: { select: { moderatorId: true, userId: true, report: { select: { reporterId: true } } } } },
    }),
    prisma.contribution.aggregate({ where: { status: 'PENDING', userId: { not: me } }, ...dated }),
    prisma.report.aggregate({ where: { ...pendingReports(), userId: { not: me } }, ...dated }),
    prisma.obstacleReport.aggregate({ where: { status: 'PENDING', userId: { not: me } }, ...dated }),
    prisma.togetherSanction.count({ where: { AND: [foreignSanction(me), effectiveSanction()] } }),
    moderators(prisma),
    prisma.review.aggregate({ where: pendingReviews(me), ...dated }),
    prisma.report.aggregate({ where: pendingDescriptions(me), ...dated }),
    prisma.moderationClaim.findMany({ where: { queue: { not: 'APPEAL' }, userId: me }, select: { queue: true, targetId: true } }),
  ]);
  const appealClaims = [...(await claimsFor(prisma, 'APPEAL', appeals.map((a) => a.id), me)).values()].filter((c) => c !== null);
  // Dossiers que j'ai pris en charge dans les autres files, tant que les 30 minutes ne sont pas passées.
  const held = { CONTRIBUTION: 0, PLACE_REPORT: 0, OBSTACLE: 0, PLACE_TEXT: 0 };
  for (const queue of Object.keys(held) as (keyof typeof held)[]) {
    const ids = handled.filter((h) => h.queue === queue).map((h) => h.targetId);
    if (ids.length) held[queue] = [...(await claimsFor(prisma, queue, ids, me)).values()].filter((c) => c !== null).length;
  }
  const oldest = [texts._min.createdAt, descriptions._min.createdAt].filter((d) => d !== null).sort((a, b) => a.getTime() - b.getTime())[0] ?? null;
  const claims = claimed.map((r) => claimOf(r, me)).filter((c) => c !== null);
  res.json({
    together: {
      ...summary(reports), urgent: urgent._count, oldestUrgentAt: urgent._min.createdAt,
      claimedByMe: claims.filter((c) => c.mine).length, claimedByOthers: claims.filter((c) => !c.mine).length,
    },
    appeals: { count: appeals.length, oldestAt: appeals[0]?.createdAt ?? null, forMe: appeals.filter((a) => canReview(team, me, a.sanction)).length,
      claimedByMe: appealClaims.filter((c) => c.mine).length, claimedByOthers: appealClaims.filter((c) => !c.mine).length },
    contributions: { ...summary(contributions), claimedByMe: held.CONTRIBUTION },
    reports: { ...summary(placeReports), claimedByMe: held.PLACE_REPORT },
    obstacles: { ...summary(obstacles), claimedByMe: held.OBSTACLE },
    texts: { count: texts._count + descriptions._count, oldestAt: oldest, claimedByMe: held.PLACE_TEXT },
    activeMeasures,
    // Sous deux personnes, aucun réexamen ne peut être indépendant.
    team: { moderators: team.length, needsMore: team.length < 2 },
    // Fonctions sociales ouvertes aux membres ? (voir together/launch.ts)
    launch: launchState(team.length),
  });
}));

// ── Dossier d'un signalement ──
workspaceRouter.get('/together/:id', ah(async (req, res) => {
  const id = idOf(req.params.id), me = uid(req);
  const row = await prisma.togetherReport.findUnique({ where: { id }, select: { ...reportSelect, status: true, reporterId: true } });
  if (!row) throw notFound('Signalement');
  const { status, reporterId, ...report } = row;
  if ([reporterId, report.reportedId].includes(me)) throw selfModeration('Ce signalement vous concerne : une autre personne doit le traiter');
  const [dto, measures, others] = await Promise.all([
    reportDto(prisma, report, me),
    prisma.togetherSanction.findMany({
      where: { userId: report.reportedId, OR: [{ createdAt: { gt: historyStart() } }, effectiveSanction()] },
      orderBy: { createdAt: 'desc' }, take: 20, include: { appeal: { select: { status: true } } },
    }),
    prisma.togetherReport.count({ where: { ...openReports(me), reportedId: report.reportedId, id: { not: id } } }),
  ]);
  res.json({
    ...dto, status,
    // Le message transmis ne sert qu'à décider : il n'est plus montré ici ensuite.
    evidence: status === 'OPEN' ? dto.evidence : null,
    otherOpenReports: others,
    measures: measures.map((s) => ({
      id: s.id, kind: s.kind, reason: s.reason, createdAt: s.createdAt, endsAt: s.endsAt, liftedAt: s.liftedAt, state: sanctionState(s),
      explanation: decryptText(s.explanationEnc), author: author(s.moderatorId, me), appeal: s.appeal?.status ?? null,
    })),
  });
}));

// ── Prise en charge : évite que deux personnes traitent le même signalement, sans jamais le bloquer ──
workspaceRouter.post('/together/:id/claim', ah(async (req, res) => {
  const id = idOf(req.params.id), me = uid(req);
  const claim = await serial(async (tx) => {
    await assertModerator(tx, me);
    const r = await tx.togetherReport.findUnique({ where: { id }, include: { claimedBy: { select: { role: true } } } });
    if (!r) throw notFound('Signalement');
    if ([r.reporterId, r.reportedId].includes(me)) throw selfModeration('Ce signalement vous concerne : une autre personne doit le traiter');
    if (r.status !== 'OPEN') throw new HttpError(409, 'already_moderated', 'Ce signalement a déjà été traité');
    const now = new Date();
    assertNotClaimed(r, me, now);
    // Une nouvelle demande ne prolonge pas la première : personne ne peut garder un signalement indéfiniment.
    const current = claimOf(r, me, now);
    if (current) return current;
    await tx.togetherReport.update({ where: { id }, data: { claimedById: me, claimedAt: now } });
    return claimOf({ claimedById: me, claimedAt: now, claimedBy: { role: 'MODERATOR' } }, me, now);
  });
  res.json({ claim });
}));

/** Sans effet si la prise en charge a expiré ou appartient à une autre personne. */
workspaceRouter.delete('/together/:id/claim', ah(async (req, res) => {
  await prisma.togetherReport.updateMany({ where: { id: idOf(req.params.id), claimedById: uid(req) }, data: { claimedById: null, claimedAt: null } });
  res.status(204).end();
}));

// ── Historique ──
const PAGE = 20;
const FILTERS = ['all', 'measures', 'dismissals', 'appeals', 'lifts', 'active'] as const;
const CURSOR = /^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z)~([0-9a-f-]{36})~(APPEAL|DISMISSAL|LIFT|MEASURE)$/;
export const historyQuery = z.object({
  filter: z.enum(FILTERS).default('all'),
  /** Valeur « next » de la page précédente. */
  before: z.string().regex(CURSOR).refine((s) => !Number.isNaN(Date.parse(s.split('~')[0]))).optional(),
});
type EntryType = 'APPEAL' | 'DISMISSAL' | 'LIFT' | 'MEASURE';

workspaceRouter.get('/history', ah(async (req, res) => {
  const { filter, before } = historyQuery.parse(req.query);
  const me = uid(req);
  const mark = before ? CURSOR.exec(before)! : null;
  const at = mark && new Date(mark[1]);
  const wants = (type: EntryType) => filter === 'all' || filter === `${type.toLowerCase()}s`;
  /** Lignes suivantes dans l'ordre (date, identifiant, type) : aucune décision sautée ni répétée, même à la même milliseconde. */
  const after = (field: 'createdAt' | 'moderatedAt' | 'decidedAt' | 'liftedAt', type: EntryType) => ({ AND: [
    ...(filter === 'active' ? [] : [{ [field]: { gt: historyStart() } }]),
    ...(mark && at ? [{ OR: [{ [field]: { lt: at } }, { [field]: at, id: type < mark[3] ? { lte: mark[2] } : { lt: mark[2] } }] }] : []),
  ] });
  const order = (field: string) => ({ orderBy: [{ [field]: 'desc' as const }, { id: 'desc' as const }], take: PAGE + 1 });
  const person = { user: { select: { togetherProfile: { select: { alias: true } } } }, report: { select: { reportedAlias: true, moderationNote: true } }, appeal: { select: { status: true } } } as const;
  type Sanction = Prisma.TogetherSanctionGetPayload<{ include: typeof person }>;
  const about = (s: Sanction) => ({
    sanctionId: s.id, kind: s.kind, reason: s.reason, alias: s.report?.reportedAlias ?? s.user.togetherProfile?.alias ?? null, endsAt: s.endsAt, state: sanctionState(s),
  });
  const [measures, dismissals, appeals, lifts] = await Promise.all([
    wants('MEASURE') || filter === 'active'
      ? prisma.togetherSanction.findMany({ where: { AND: [foreignSanction(me), after('createdAt', 'MEASURE'), ...(filter === 'active' ? [effectiveSanction()] : [])] }, include: person, ...order('createdAt') })
      : [],
    wants('DISMISSAL')
      ? prisma.togetherReport.findMany({
        where: { AND: [{ status: 'REJECTED', reporterId: { not: me }, reportedId: { not: me } }, after('moderatedAt', 'DISMISSAL')] },
        select: { id: true, reason: true, reportedAlias: true, moderatorId: true, moderationNote: true, moderatedAt: true }, ...order('moderatedAt'),
      })
      : [],
    wants('APPEAL')
      ? prisma.togetherAppeal.findMany({ where: { AND: [{ status: { not: 'OPEN' }, sanction: { is: foreignSanction(me) } }, after('decidedAt', 'APPEAL')] }, include: { sanction: { include: person } }, ...order('decidedAt') })
      : [],
    // Une mesure annulée par un réexamen figure déjà comme réexamen.
    wants('LIFT')
      ? prisma.togetherSanction.findMany({ where: { AND: [foreignSanction(me), { liftReasonEnc: { not: null } }, after('liftedAt', 'LIFT')] }, include: person, ...order('liftedAt') })
      : [],
  ]);
  const effective = (s: Sanction) => s.kind !== 'WARNING' && sanctionState(s) === 'ACTIVE';
  const rows = [
    ...measures.map((s) => ({
      type: 'MEASURE' as EntryType, id: s.id, at: s.createdAt, author: author(s.moderatorId, me), ...about(s), text: decryptText(s.explanationEnc), note: decryptText(s.report?.moderationNote),
      outcome: null, appealOpen: s.appeal?.status === 'OPEN', canLift: effective(s) && s.appeal?.status !== 'OPEN',
    })),
    ...dismissals.map((r) => ({
      type: 'DISMISSAL' as EntryType, id: r.id, at: r.moderatedAt!, author: author(r.moderatorId, me), reason: r.reason, alias: r.reportedAlias, text: null, note: decryptText(r.moderationNote), outcome: null,
    })),
    ...appeals.map((a) => ({ type: 'APPEAL' as EntryType, id: a.id, at: a.decidedAt!, author: author(a.moderatorId, me), ...about(a.sanction), text: decryptText(a.replyEnc), note: null, outcome: a.status })),
    ...lifts.map((s) => ({ type: 'LIFT' as EntryType, id: s.id, at: s.liftedAt!, author: author(s.liftedById, me), ...about(s), text: decryptText(s.liftReasonEnc), note: null, outcome: null })),
  ];
  const desc = (a: string, b: string) => (a < b ? 1 : a > b ? -1 : 0);
  rows.sort((a, b) => b.at.getTime() - a.at.getTime() || desc(a.id, b.id) || desc(a.type, b.type));
  const items = rows.slice(0, PAGE);
  const last = items.at(-1);
  res.json({ items, next: rows.length > PAGE && last ? `${last.at.toISOString()}~${last.id}~${last.type}` : null });
}));

// ── Levée anticipée ──
export const liftSchema = z.object({
  /** Lu par la personne concernée. */
  reason: z.string().trim().min(10, 'Expliquez pourquoi la mesure est levée').max(1000),
}).strict();

workspaceRouter.post('/sanctions/:id/lift', ah(async (req, res) => {
  const id = idOf(req.params.id), me = uid(req);
  const { reason } = liftSchema.parse(req.body);
  await serial(async (tx) => {
    await assertModerator(tx, me);
    const s = await tx.togetherSanction.findUnique({ where: { id }, include: { appeal: { select: { status: true } }, report: { select: { reporterId: true } } } });
    if (!s) throw notFound('Mesure');
    if ([s.userId, s.report?.reporterId].includes(me)) throw selfModeration('Cette mesure vous concerne : une autre personne doit s’en occuper');
    // Un réexamen demandé reçoit une vraie réponse, par une autre personne si l'équipe le permet.
    if (s.appeal?.status === 'OPEN') throw new HttpError(409, 'appeal_open', 'Un réexamen est demandé : répondez-y pour annuler la mesure');
    const now = new Date();
    // La personne doit voir le motif : la mesure redevient « à lire ».
    const changed = await tx.togetherSanction.updateMany({ where: { id, ...effectiveSanction() }, data: { liftedAt: now, liftedById: me, liftReasonEnc: encryptText(reason), acknowledgedAt: null } });
    if (!changed.count) throw new HttpError(409, 'not_liftable', 'Cette mesure n’est plus en cours, ou ne bloque rien');
  });
  res.status(204).end();
}));
