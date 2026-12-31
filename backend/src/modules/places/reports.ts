import { Prisma, ReportType, ReportZone, type Report } from '@prisma/client';
import { z } from 'zod';
import { HttpError, notFound } from '../../lib/errors';
import { prisma, type Tx } from '../../lib/prisma';
import { redact, REMOVED_LABEL } from '../../lib/redact';
import { LOCAL_DATE_RE, localDateStr, pastDay } from '../../lib/tz';
import { serial } from '../together/core';

/**
 * F14 « Signaler une information » sur un lieu.
 *
 *  - un témoignage isolé est une réserve à vérifier, jamais une garantie dans un sens ou dans l'autre ;
 *  - il porte un jour d'observation (sans heure) et une fin : une panne oubliée ne bloque pas un lieu pour toujours ;
 *  - un avis contraire plus récent laisse le point ouvert, il ne l'efface pas ;
 *  - l'auteur peut dire que c'est réglé, retirer son signalement, ou contester un refus une fois.
 */
const DAY = 86_400_000;
export const DEFAULT_DAYS: Record<ReportType, number> = { ELEVATOR_OUT_OF_ORDER: 14, OBSTACLE: 14, WORKS: 30, CLOSED: 30, OTHER: 30, INACCURATE_INFO: 180 };
/** « Ce n'est pas temporaire » : à revérifier tout de même au bout de six mois. */
const LASTING_DAYS = 180;
/** Au-delà, une observation ne dit plus rien d'utile. */
const MAX_AGE_DAYS = 30;

export const observedOnSchema = z.string().regex(LOCAL_DATE_RE).optional();
export const reportSchema = z.object({
  type: z.nativeEnum(ReportType),
  description: z.string().trim().max(1000).nullable().optional(),
  zone: z.nativeEnum(ReportZone).nullable().optional(),
  /** Jour de l'observation, AAAA-MM-JJ. Aujourd'hui par défaut. */
  observedOn: observedOnSchema,
  temporary: z.boolean().optional(),
  durationDays: z.number().int().min(1).max(90).optional(),
});
export type ReportInput = z.infer<typeof reportSchema>;
export const denialSchema = z.object({ observedOn: observedOnSchema }).strict();

/** Jour d'observation : ni futur, ni trop ancien. Gardé sans heure pour ne pas dessiner un trajet. */
export function observedDay(day: string | undefined, now = new Date(), tz = 'Europe/Paris') {
  const today = localDateStr(now, tz);
  const d = day ? pastDay(day, now, tz) : today;
  const age = d ? (Date.parse(today) - Date.parse(d)) / DAY : NaN;
  if (Number.isNaN(age)) throw new HttpError(422, 'observed_later', 'La date d’observation ne peut pas être dans le futur');
  if (age > MAX_AGE_DAYS) throw new HttpError(422, 'observed_too_old', `Signalez seulement ce que vous avez vu depuis moins de ${MAX_AGE_DAYS} jours`);
  return new Date(`${d}T00:00:00Z`);
}

/** Signalements qui comptent encore : ouverts et non expirés. */
export const activeReports = (now = new Date()) => ({ status: 'OPEN' as const, expiresAt: { gt: now } });
/** File de modération : ouverts et non expirés, plus les refus contestés. */
export const pendingReports = (now = new Date()): Prisma.ReportWhereInput => ({ OR: [activeReports(now), { status: 'APPEALED' }] });
/** À inclure avec un lieu. */
export const openReports = (now = new Date()) => ({
  where: activeReports(now),
  select: { type: true, observedOn: true, denials: { select: { observedOn: true } } },
}) satisfies Prisma.Place$reportsArgs;

type Seen = { observedOn: Date; denials: { observedOn: Date }[] };
/** Quelqu'un est passé le même jour ou après, et n'a pas vu ce problème. */
export const isContested = (r: Seen) => r.denials.some((d) => d.observedOn >= r.observedOn);
/** Types dont tous les signalements sont contredits : un doute, plus un obstacle. */
export function contestedTypes(rows: (Seen & { type: ReportType })[]) {
  return new Set(rows.map((r) => r.type).filter((t) => rows.filter((r) => r.type === t).every(isContested)));
}

async function publishable(userId: string, text: string | null | undefined) {
  const me = await prisma.user.findUniqueOrThrow({ where: { id: userId }, select: { displayName: true } });
  return redact(text, [me.displayName]);
}

const lifetime = (b: ReportInput) => (b.temporary === false ? LASTING_DAYS : (b.durationDays ?? DEFAULT_DAYS[b.type]));

/** Ce qui sera publié, mot pour mot, et ce qui a été retiré. Rien n'est enregistré. */
export async function previewReport(userId: string, b: ReportInput, now = new Date()) {
  const observedOn = observedDay(b.observedOn, now);
  const { text, removed } = await publishable(userId, b.description);
  return {
    type: b.type,
    zone: b.zone ?? null,
    description: text,
    removed: removed.map((k) => REMOVED_LABEL[k]),
    observedOn: observedOn.toISOString().slice(0, 10),
    temporary: b.temporary ?? true,
    expiresAt: new Date(now.getTime() + lifetime(b) * DAY),
    visibleNow: 'Le type de problème, la partie du lieu et le jour, sans votre nom.',
    visibleLater: text ? 'Votre texte, seulement après relecture par la modération.' : null,
  };
}

export async function createReport(userId: string, placeId: string, b: ReportInput, now = new Date()) {
  const observedOn = observedDay(b.observedOn, now);
  const { text } = await publishable(userId, b.description);
  const expiresAt = new Date(now.getTime() + lifetime(b) * DAY);
  return serial(async (tx) => {
    // Le même problème signalé deux fois par la même personne : on met à jour, on ne gonfle pas le nombre de témoignages.
    const same = await tx.report.findFirst({ where: { userId, placeId, type: b.type, ...activeReports(now) } });
    if (same) {
      const changed = text !== null && text !== same.description;
      const report = await tx.report.update({
        where: { id: same.id },
        data: {
          observedOn: observedOn > same.observedOn ? observedOn : same.observedOn,
          expiresAt,
          temporary: b.temporary ?? same.temporary,
          zone: b.zone ?? same.zone,
          ...(changed ? { description: text, descriptionStatus: 'PENDING' as const, descriptionReason: null, descriptionModeratedAt: null, descriptionModeratorId: null } : {}),
        },
      });
      return { ...report, updated: true };
    }
    // Anti-abus simple : 10 signalements max par utilisateur et par 24 h.
    const recent = await tx.report.count({ where: { userId, createdAt: { gte: new Date(now.getTime() - DAY) } } });
    if (recent >= 10) throw new HttpError(429, 'rate_limited', 'Limite de signalements atteinte pour aujourd’hui');
    const report = await tx.report.create({ data: { placeId, userId, type: b.type, zone: b.zone ?? null, description: text, observedOn, temporary: b.temporary ?? true, expiresAt } });
    return { ...report, updated: false };
  });
}

/** « Je n'ai pas vu ce problème » : pour un signalement de lieu ou un obstacle publié. */
export async function deny(userId: string, target: { reportId: string } | { obstacleId: string }, day: string | undefined, now = new Date()) {
  const observedOn = observedDay(day, now);
  const found = 'reportId' in target
    ? await prisma.report.findFirst({ where: { id: target.reportId, ...activeReports(now) }, select: { userId: true } })
    : await prisma.obstacleReport.findFirst({ where: { id: target.obstacleId, status: 'PUBLISHED', expiresAt: { gt: now } }, select: { userId: true } });
  if (!found) throw notFound('Signalement');
  if (found.userId === userId) throw new HttpError(409, 'own_report', 'C’est votre signalement : dites plutôt que c’est réglé');
  const recent = await prisma.reportDenial.count({ where: { userId, createdAt: { gte: new Date(now.getTime() - DAY) } } });
  if (recent >= 20) throw new HttpError(429, 'rate_limited', 'Limite atteinte pour aujourd’hui');
  const where = 'reportId' in target ? { userId_reportId: { userId, reportId: target.reportId } } : { userId_obstacleId: { userId, obstacleId: target.obstacleId } };
  await prisma.reportDenial.upsert({ where, create: { userId, ...target, observedOn }, update: { observedOn } });
}
export const undeny = (userId: string, target: { reportId: string } | { obstacleId: string }) => prisma.reportDenial.deleteMany({ where: { userId, ...target } });

const dropClaims = (tx: Tx, id: string) => tx.moderationClaim.deleteMany({ where: { targetId: id, queue: { in: ['PLACE_REPORT', 'PLACE_TEXT'] } } });
async function mine(tx: Tx, userId: string, id: string) {
  const r = await tx.report.findFirst({ where: { id, userId } });
  if (!r) throw notFound('Signalement');
  return r;
}

/** « C'est réglé » : dit par l'auteur, sans attendre la modération. */
export const resolveOwn = (userId: string, id: string) =>
  serial(async (tx) => {
    const r = await mine(tx, userId, id);
    if (r.status === 'RESOLVED') return;
    if (r.status !== 'OPEN') throw new HttpError(409, 'already_moderated', 'Ce signalement est déjà clos');
    await tx.report.update({ where: { id }, data: { status: 'RESOLVED', moderatedAt: new Date() } });
    await dropClaims(tx, id);
  });

/** Retrait : le signalement disparaît vraiment, texte et avis compris. */
export const withdrawOwn = (userId: string, id: string) =>
  serial(async (tx) => {
    await mine(tx, userId, id);
    await dropClaims(tx, id);
    await tx.report.delete({ where: { id } });
  });

/** Contester un refus, une fois : une autre personne de la modération relit. */
export const appealOwn = (userId: string, id: string, now = new Date()) =>
  serial(async (tx) => {
    const r = await mine(tx, userId, id);
    if (r.status === 'APPEALED') return;
    if (r.status !== 'REJECTED') throw new HttpError(409, 'not_rejected', 'Seul un signalement refusé peut être contesté');
    if (r.appealedAt) throw new HttpError(409, 'already_appealed', 'Ce refus a déjà été relu par une autre personne');
    if (r.expiresAt <= now) throw new HttpError(409, 'expired', 'Ce signalement a expiré : faites-en un nouveau si le problème est toujours là');
    await tx.report.update({ where: { id }, data: { status: 'APPEALED', appealedAt: now } });
  });

/** Où en est mon signalement. Ni le détail de la décision, ni qui l'a prise. */
export function outcomeOf(r: Pick<Report, 'status' | 'expiresAt' | 'appealedAt'>, now = new Date()) {
  const expired = r.expiresAt <= now;
  return {
    outcome: r.status === 'RESOLVED' ? 'CLOSED' : r.status === 'REJECTED' ? 'NOT_KEPT' : r.status === 'APPEALED' ? 'IN_REVIEW' : expired ? 'EXPIRED' : 'VISIBLE',
    canResolve: r.status === 'OPEN' && !expired,
    canAppeal: r.status === 'REJECTED' && !r.appealedAt && !expired,
  } as const;
}
