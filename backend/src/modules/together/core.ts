// Socle commun de Together : transactions, contrôles d'accès et blocages.
// Toute route (V1 à V4) passe par ces fonctions : aucune ne réécrit ses propres vérifications.
import { Prisma } from '@prisma/client';
import { z } from 'zod';
import { prisma, type Tx } from '../../lib/prisma';
import { encryptText } from '../../lib/crypto';
import { HttpError, notFound } from '../../lib/errors';

// Seules ces propriétés sont autorisées à sortir de l'API sociale. Aucun lien explicite
// avec User, Profile, Pass, adresse, besoins, planning ou email.
export const publicSelect = { id: true, alias: true, interests: true } as const;

export const pair = (a: string, b: string) => a < b ? { lowId: a, highId: b } : { lowId: b, highId: a };
export const participant = (id: string) => ({ OR: [{ lowId: id }, { highId: id }] });
export const unavailable = () => notFound('Profil ou relation');
export const limitError = () => new HttpError(409, 'together_limit', 'Limite de contacts ou demandes atteinte. Retirez des demandes avant de réessayer.');
export const blockedWhere = (a: string, b: string) => ({ OR: [
  { blockerId: a, blockedId: b }, { blockerId: b, blockedId: a },
] });

// Tous les changements de relation/blocage utilisent des transactions sérialisables.
// Cela empêche les courses (invitation et blocage simultanés, demandes croisées).
// Sur une petite table, PostgreSQL voit aussi un conflit entre deux conversations sans rapport :
// une courte attente au hasard avant de recommencer évite que les mêmes actions se heurtent encore.
const RETRIES = 7;
const pause = (attempt: number) => new Promise((r) => setTimeout(r, Math.random() * 10 * 2 ** attempt));
export async function serial<T>(work: (tx: Tx) => Promise<T>, isolationLevel: Prisma.TransactionIsolationLevel = Prisma.TransactionIsolationLevel.Serializable): Promise<T> {
  for (let attempt = 0; ; attempt++) {
    try {
      return await prisma.$transaction((tx) => work(tx), { isolationLevel });
    } catch (e) {
      if (!isConflict(e)) throw e;
      if (attempt === RETRIES) throw new HttpError(409, 'together_conflict', 'Une action simultanée a modifié la relation. Actualisez puis réessayez.');
      await pause(attempt);
    }
  }
}

/**
 * Envoi d'un message : seule la conversation concernée est verrouillée (`lock`), sans conflit possible avec les autres.
 * Bloquer, retirer un contact ou quitter un groupe supprime une des lignes verrouillées : ces actions passent donc
 * soit avant (l'envoi est refusé), soit après (le message est supprimé avec elles). Même garantie que `serial`.
 */
export const inConversation = <T>(lock: Prisma.Sql, work: (tx: Tx) => Promise<T>) =>
  serial(async (tx) => { await tx.$queryRaw(lock); return work(tx); }, Prisma.TransactionIsolationLevel.ReadCommitted);

/** Conflit d'écriture, y compris signalé par une requête SQL directe (P2010 + code PostgreSQL), sinon rendu en erreur 500. */
export function isConflict(e: unknown) {
  if (!(e instanceof Prisma.PrismaClientKnownRequestError)) return false;
  return ['P2034', 'P2002'].includes(e.code) || (e.code === 'P2010' && ['40001', '40P01'].includes(String(e.meta?.code)));
}

/** Lecture cohérente (accès et contenu vus au même instant) sans provoquer de conflits d'écriture. */
export function snapshot<T>(work: (tx: Tx) => Promise<T>): Promise<T> {
  return prisma.$transaction((tx) => work(tx), { isolationLevel: Prisma.TransactionIsolationLevel.RepeatableRead });
}

export async function member(tx: Tx, userId: string) {
  const profile = await tx.togetherProfile.findUnique({ where: { userId }, select: { id: true, userId: true } });
  if (!profile) throw new HttpError(403, 'together_opt_in', 'Créez d’abord votre profil Together');
  return profile;
}

export async function target(tx: Tx, userId: string, id: string, allowBlocked = false) {
  const profile = await tx.togetherProfile.findUnique({ where: { id }, select: { id: true, userId: true, alias: true } });
  if (!profile || profile.userId === userId) throw unavailable();
  if (!allowBlocked && await tx.togetherBlock.count({ where: blockedWhere(userId, profile.userId) })) throw unavailable();
  return profile;
}

export async function blockedUsers(tx: Tx, userId: string) {
  const rows = await tx.togetherBlock.findMany({
    where: { OR: [{ blockerId: userId }, { blockedId: userId }] },
    select: { blockerId: true, blockedId: true },
  });
  return rows.map((r) => r.blockerId === userId ? r.blockedId : r.blockerId);
}

export type MessageRow = { id: string; senderId: string; content: string; createdAt: Date };
export const messageDto = (m: MessageRow, me: string) => ({
  id: m.id, mine: m.senderId === me, content: m.content, createdAt: m.createdAt,
});
export const messageSelect = { id: true, senderId: true, content: true, createdAt: true } as const;
export const threadOrder = [{ createdAt: 'desc' as const }, { id: 'desc' as const }];
export const historyLimit = () => new HttpError(409, 'together_history_limit', 'Historique de bêta rempli. Supprimez certains contenus ou démarrez une nouvelle relation.');
export const duplicateConflict = () => new HttpError(409, 'together_duplicate_conflict', 'Cette demande a déjà été enregistrée avec un contenu différent.');

export const groupUnavailable = () => notFound('Groupe ou invitation');
export const groupLimit = () => new HttpError(409, 'together_group_limit', 'Limite de groupes, membres ou sorties atteinte.');

export async function groupAccess(tx: Tx, userId: string, id: string, active = true) {
  const me = await member(tx, userId);
  const own = await tx.togetherGroupMember.findUnique({ where: { groupId_profileId: { groupId: id, profileId: me.id } }, include: accessInclude });
  if (!own || (active && !own.joinedAt)) throw groupUnavailable();
  const access = accessFrom(me, own, await blockedUsers(tx, userId));
  if (!access) throw groupUnavailable();
  return access;
}

/** Accès pour écrire, voter ou s'engager : refusé à un lecteur. */
export async function groupWrite(tx: Tx, userId: string, id: string) {
  const a = await groupAccess(tx, userId, id);
  assertParticipant(a);
  return a;
}
export function assertParticipant(a: { own: { role: string } }) {
  if (a.own.role === 'READER') throw new HttpError(403, 'reader_only', 'Vous suivez ce groupe en lecture. Demandez à l’organisateur de changer votre rôle.');
}
export const roleOf = (g: { ownerId: string }, m: { profileId: string; role: string }) => (m.profileId === g.ownerId ? 'ORGANIZER' : m.role);

/** Tous les groupes (et invitations) accessibles, en une seule lecture ; mêmes règles que `groupAccess`. */
export async function groupAccesses(tx: Tx, me: { id: string; userId: string }) {
  const [owns, excluded] = [
    await tx.togetherGroupMember.findMany({ where: { profileId: me.id }, orderBy: { createdAt: 'desc' }, include: accessInclude }),
    await blockedUsers(tx, me.userId),
  ];
  return owns.flatMap((own) => accessFrom(me, own, excluded) ?? []);
}

const accessInclude = { group: { include: {
  owner: { select: { id: true, alias: true } },
  members: { orderBy: [{ createdAt: 'asc' }, { id: 'asc' }], select: { id: true, profileId: true, joinedAt: true, role: true, profile: { select: { id: true, alias: true, userId: true } } } },
} } } satisfies Prisma.TogetherGroupMemberInclude;

function accessFrom(me: { id: string; userId: string }, own: Prisma.TogetherGroupMemberGetPayload<{ include: typeof accessInclude }>, excluded: string[]) {
  // Défense en profondeur : même si une ancienne invitation survit, aucun
  // accès partagé après blocage. Aucune information sur le motif du refus.
  if (own.group.members.some(m => (m.joinedAt || own.group.ownerId === me.id) && excluded.includes(m.profile.userId))) return null;
  return { me, own, group: own.group, isOwner: own.group.ownerId === me.id };
}

export type GroupAccess = Awaited<ReturnType<typeof groupAccess>>;
export async function acceptedFriend(tx: Tx, userId: string, connectionId: string) {
  const me = await member(tx, userId);
  const link = await tx.togetherConnection.findFirst({
    where: { id: connectionId, acceptedAt: { not: null }, ...participant(me.id) },
    select: { id: true, lowId: true, highId: true },
  });
  if (!link) throw unavailable();
  const other = await target(tx, userId, link.lowId === me.id ? link.highId : link.lowId);
  return { me, other };
}

/** Messages reçus et non lus, par relation. Le repère de lecture n'est jamais montré à l'autre personne. */
export async function unreadByConnection(tx: Tx, me: string) {
  const rows = await tx.$queryRaw<{ id: string; n: number; at: Date }[]>`
    SELECT c."id", COUNT(*)::int AS n, MAX(m."createdAt") AS at
    FROM "TogetherConnection" c JOIN "TogetherMessage" m ON m."connectionId" = c."id"
    WHERE c."acceptedAt" IS NOT NULL AND (c."lowId" = ${me} OR c."highId" = ${me}) AND m."senderId" <> ${me}
      AND m."createdAt" > COALESCE(CASE WHEN c."lowId" = ${me} THEN c."lowReadAt" ELSE c."highReadAt" END, '-infinity'::timestamp)
    GROUP BY c."id"`;
  return new Map(rows.map((r) => [r.id, { count: r.n, at: r.at }]));
}

/** Messages de groupe non lus : jamais les miens, jamais ceux d'avant mon arrivée. */
export async function unreadByGroup(tx: Tx, me: string) {
  const rows = await tx.$queryRaw<{ id: string; n: number; at: Date }[]>`
    SELECT gm."groupId" AS id, COUNT(*)::int AS n, MAX(m."createdAt") AS at
    FROM "TogetherGroupMember" gm JOIN "TogetherGroupMessage" m ON m."groupId" = gm."groupId"
    WHERE gm."profileId" = ${me} AND gm."joinedAt" IS NOT NULL AND m."memberId" <> gm."id"
      AND m."createdAt" >= gm."joinedAt" AND (gm."lastReadAt" IS NULL OR m."createdAt" > gm."lastReadAt")
    GROUP BY gm."groupId"`;
  return new Map(rows.map((r) => [r.id, { count: r.n, at: r.at }]));
}

/** Transmet à la modération un seul message, choisi explicitement ; extrait chiffré. */
export async function reportWithEvidence(tx: Tx, reporterId: string, other: { userId: string; alias: string }, reason: 'HARASSMENT' | 'SPAM' | 'MINOR_SAFETY' | 'OTHER', content: string) {
  const existing = await tx.togetherReport.findFirst({
    where: { reporterId, reportedId: other.userId, status: 'OPEN' }, select: { id: true, evidenceEnc: true },
  });
  if (existing?.evidenceEnc) throw new HttpError(409, 'report_already_open', 'Un message a déjà été transmis à la modération pour ce membre.');
  const evidenceEnc = encryptText(content);
  if (existing) await tx.togetherReport.update({ where: { id: existing.id }, data: { reason, evidenceEnc } });
  else await tx.togetherReport.create({ data: { reporterId, reportedId: other.userId, reportedAlias: other.alias, reason, evidenceEnc } });
}

export const messageSchema = z.object({
  clientId: z.string().uuid(),
  content: z.string().trim().min(1).max(1000),
}).strict();
export const messageReportSchema = z.object({
  reason: z.enum(['HARASSMENT', 'SPAM', 'MINOR_SAFETY', 'OTHER']),
  shareMessage: z.literal(true, { message: 'Confirmez le partage de ce message avec la modération' }),
}).strict();
export const threadQuery = z.object({ before: z.string().uuid().optional() });
export const readSchema = z.object({ messageId: z.string().uuid() }).strict();

/** Repère de lecture : avance seulement, jamais en arrière. */
export const later = (a: Date | null, b: Date) => (a && a > b ? a : b);
