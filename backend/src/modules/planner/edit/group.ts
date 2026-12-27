import { prisma, type Tx } from '../../../lib/prisma';
import { fmtHm, localDateStr } from '../../../lib/tz';
import { groupAccesses, type GroupAccess } from '../../together/core';
import { launch } from '../../together/launch';
import { dayLabel, type PlanContent } from '../engine';
import { pretty } from './ops';

/**
 * Ce qu'un plan personnel touche dans les groupes, sans jamais y écrire :
 * la sortie de groupe née de ce plan, et le texte d'un message que la personne enverra elle-même, ou pas.
 */
export interface LinkedOuting { id: string; groupId: string; group: string; title: string; startAt: string; location: string; cancelled: boolean }

async function access(tx: Tx, userId: string): Promise<GroupAccess[]> {
  if (!launch.enabled) return [];
  const me = await tx.togetherProfile.findUnique({ where: { userId }, select: { id: true, userId: true } });
  return me ? (await groupAccesses(tx, me)).filter((a) => a.own.joinedAt) : [];
}

/** Sorties de groupe choisies à partir de ce plan (ou de celui qu'il remplace), dans mes groupes seulement. */
export async function linkedOutings(tx: Tx, userId: string, planIds: string[]): Promise<LinkedOuting[]> {
  const meets = await tx.togetherMeet.findMany({ where: { planId: { in: planIds }, outingId: { not: null } }, select: { groupId: true, outing: { select: { id: true, title: true, startAt: true, location: true, cancelledAt: true } } } });
  if (!meets.length) return [];
  const mine = new Map((await access(tx, userId)).map((a) => [a.group.id, a.group.name]));
  return meets
    .flatMap(({ groupId, outing: o }) => (o && mine.has(groupId) ? [{ id: o.id, groupId, group: mine.get(groupId)!, title: o.title, startAt: o.startAt.toISOString(), location: o.location, cancelled: !!o.cancelledAt }] : []))
    .sort((a, b) => a.id.localeCompare(b.id));
}

/** Groupes où la personne peut écrire ; celui de la sortie liée d'abord. */
export async function writableGroups(userId: string, linked: string[]) {
  return (await access(prisma, userId))
    .filter((a) => a.own.role !== 'READER')
    .map((a) => ({ id: a.group.id, name: a.group.name, linked: linked.includes(a.group.id) }))
    .sort((a, b) => Number(b.linked) - Number(a.linked) || a.name.localeCompare(b.name, 'fr'));
}

/**
 * Proposition à relire. Seulement le jour, l'heure et le lieu : ni le trajet, ni l'heure du retour,
 * ni un besoin, ni une limite personnelle. Null : rien de cela ne change, il n'y a rien à annoncer.
 */
export function groupText(before: PlanContent, after: PlanContent, tz: string): string | null {
  const [a, b] = [new Date(before.window!.start), new Date(after.window!.start)];
  const day = localDateStr(a, tz) !== localDateStr(b, tz);
  const time = fmtHm(a, tz) !== fmtHm(b, tz);
  const place = before.place!.name !== after.place!.name;
  if (!day && !time && !place) return null;
  const at = (d: Date) => pretty(fmtHm(d, tz));
  const when = day || time ? ` ${dayLabel(b, tz)} à ${at(b)}, au lieu de ${day ? `${dayLabel(a, tz)} à ` : ''}${at(a)}` : '';
  return `Je propose un changement pour « ${before.place!.name} » :${when}${place ? `${when ? ' ; ' : ' '}le lieu serait « ${after.place!.name} »` : ''}. Est-ce que cela vous convient ?`;
}

export const alreadySent = (userId: string, clientId: string) => prisma.togetherGroupMessage.count({ where: { clientId, member: { profile: { userId } } } });
