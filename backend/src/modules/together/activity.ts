// Ce qui attend une personne dans Together : même calcul pour l'écran d'activité et pour les notifications push.
import { type Tx } from '../../lib/prisma';
import { localDateStr } from '../../lib/tz';
import { blockedUsers, participant, unreadByConnection, unreadByGroup } from './core';

const DEFAULT_PREFS = {
  messages: true, groupMessages: true, invitations: true, outings: true, polls: true, showDetails: false, quietStart: null as string | null, quietEnd: null as string | null,
};
export async function notificationPrefs(tx: Tx, profileId: string) {
  const row = await tx.togetherNotificationPrefs.findUnique({ where: { profileId } });
  if (!row) return DEFAULT_PREFS;
  const { profileId: _omit, ...prefs } = row;
  return prefs;
}

export type Activity = { key: string; kind: string; title: string; count: number; at: Date; connectionId?: string; groupId?: string; outingId?: string; meetId?: string; consultId?: string; askId?: string; needId?: string };

/** Selon ses préférences, sans les groupes coupés ni les personnes bloquées. Aucun extrait de message. */
export async function activityFor(tx: Tx, me: { id: string; userId: string }) {
  const [prefs, excluded] = [await notificationPrefs(tx, me.id), await blockedUsers(tx, me.userId)];
  const items: Activity[] = [];
  const links = await tx.togetherConnection.findMany({
    where: participant(me.id),
    select: { id: true, lowId: true, requestedBy: true, acceptedAt: true, createdAt: true, low: { select: { alias: true, userId: true } }, high: { select: { alias: true, userId: true } } },
  });
  const unread = await unreadByConnection(tx, me.id);
  for (const l of links) {
    const other = l.lowId === me.id ? l.high : l.low;
    if (excluded.includes(other.userId)) continue;
    const u = unread.get(l.id);
    if (prefs.messages && u) items.push({ key: `message:${l.id}`, kind: 'MESSAGE', title: other.alias, count: u.count, at: u.at, connectionId: l.id });
    if (prefs.invitations && !l.acceptedAt && l.requestedBy !== me.id) items.push({ key: `contact:${l.id}`, kind: 'CONTACT_INVITE', title: other.alias, count: 1, at: l.createdAt, connectionId: l.id });
  }
  // F16 : demandes d'aide reçues, et réponses aux miennes. Ni tâche, ni horaire.
  if (prefs.invitations) {
    const [received, answers] = [
      await tx.helpAsk.findMany({
        where: { profileId: me.id, OR: [{ state: 'PENDING', replyBy: { gt: new Date() } }, { state: 'ACCEPTED', changedAt: { not: null } }] },
        select: { id: true, state: true, sentAt: true, changedAt: true, helperSeenAt: true, need: { select: { userId: true, user: { select: { togetherProfile: { select: { alias: true } } } } } } },
      }),
      await tx.helpAsk.findMany({ where: { need: { userId: me.userId }, answeredAt: { not: null } }, select: { id: true, needId: true, answeredAt: true, ownerSeenAt: true, profile: { select: { alias: true, userId: true } } } }),
    ];
    for (const a of received) {
      const alias = a.need.user.togetherProfile?.alias;
      if (!alias || excluded.includes(a.need.userId)) continue;
      if (a.state === 'PENDING') items.push({ key: `help-ask:${a.id}`, kind: 'HELP_ASK', title: alias, count: 1, at: a.sentAt, askId: a.id });
      else if (!a.helperSeenAt || a.helperSeenAt < a.changedAt!) items.push({ key: `help-change:${a.id}`, kind: 'HELP_CHANGE', title: alias, count: 1, at: a.changedAt!, askId: a.id });
    }
    for (const a of answers) {
      if (excluded.includes(a.profile.userId) || (a.ownerSeenAt && a.ownerSeenAt >= a.answeredAt!)) continue;
      items.push({ key: `help-answer:${a.id}`, kind: 'HELP_ANSWER', title: a.profile.alias, count: 1, at: a.answeredAt!, needId: a.needId });
    }
  }
  const memberships = await tx.togetherGroupMember.findMany({
    where: { profileId: me.id, group: { members: { none: { joinedAt: { not: null }, profile: { userId: { in: excluded } } } } } },
    select: { id: true, joinedAt: true, muted: true, role: true, createdAt: true, group: { select: { id: true, name: true } } },
  });
  const groupUnread = await unreadByGroup(tx, me.id);
  for (const m of memberships) {
    const base = { groupId: m.group.id, title: m.group.name };
    if (!m.joinedAt) {
      if (prefs.invitations) items.push({ ...base, key: `group:${m.id}`, kind: 'GROUP_INVITE', count: 1, at: m.createdAt });
      continue;
    }
    if (m.muted) continue;
    const u = groupUnread.get(m.group.id);
    if (prefs.groupMessages && u) items.push({ ...base, key: `group-message:${m.group.id}`, kind: 'GROUP_MESSAGE', count: u.count, at: u.at });
  }
  // Un lecteur n'a rien à répondre.
  const active = memberships.filter((m) => m.joinedAt && !m.muted && m.role !== 'READER');
  const memberIds = active.map((m) => m.id);
  const groupIds = active.map((m) => m.group.id);
  const groupName = (g: string) => active.find((m) => m.group.id === g)!.group.name;
  const upcoming = { cancelledAt: null, startAt: { gt: new Date() } };
  if (prefs.outings && groupIds.length) {
    const [outings, requests] = await Promise.all([
      tx.togetherGroupOuting.findMany({
        where: { groupId: { in: groupIds }, ...upcoming, rsvps: { none: { memberId: { in: memberIds }, decision: { not: 'TO_RECONFIRM' } } } }, select: { id: true, groupId: true, title: true, createdAt: true },
      }),
      tx.togetherRideRequest.findMany({
        where: { state: 'PENDING', ride: { memberId: { in: memberIds }, outing: upcoming } }, select: { id: true, createdAt: true, ride: { select: { groupId: true, outingId: true } } },
      }),
    ]);
    for (const o of outings) items.push({ key: `outing:${o.id}`, kind: 'OUTING', title: o.title, count: 1, at: o.createdAt, groupId: o.groupId, outingId: o.id });
    for (const r of requests) items.push({ key: `ride:${r.id}`, kind: 'RIDE_REQUEST', title: groupName(r.ride.groupId), count: 1, at: r.createdAt, groupId: r.ride.groupId, outingId: r.ride.outingId });
  }
  if (prefs.polls && groupIds.length) {
    const polls = await tx.togetherPoll.findMany({
      where: { groupId: { in: groupIds }, closedAt: null, options: { none: { votes: { some: { memberId: { in: memberIds } } } } } },
      select: { id: true, groupId: true, title: true, createdAt: true },
    });
    for (const p of polls) items.push({ key: `poll:${p.id}`, kind: 'POLL', title: p.title, count: 1, at: p.createdAt, groupId: p.groupId });
  }
  if (prefs.polls && groupIds.length) {
    const meets = await tx.togetherMeet.findMany({
      where: { groupId: { in: groupIds }, status: 'OPEN', answers: { none: { memberId: { in: memberIds }, declined: true } },
        options: { some: { startAt: { gt: new Date() }, choices: { none: { memberId: { in: memberIds } } } } } },
      select: { id: true, groupId: true, title: true, createdAt: true },
    });
    for (const m of meets) items.push({ key: `meet:${m.id}`, kind: 'MEET', title: m.title, count: 1, at: m.createdAt, groupId: m.groupId, meetId: m.id });
  }
  if (prefs.polls && groupIds.length) {
    // Le titre et le groupe seulement : ni plage, ni limite de trajet, ni qui a répondu.
    const consults = await tx.togetherConsult.findMany({
      where: { groupId: { in: groupIds }, status: 'OPEN', toDay: { gte: localDateStr(new Date()) }, answers: { none: { memberId: { in: memberIds } } } },
      select: { id: true, groupId: true, title: true, createdAt: true },
    });
    for (const c of consults) items.push({ key: `consult:${c.id}`, kind: 'CONSULT', title: c.title, count: 1, at: c.createdAt, groupId: c.groupId, consultId: c.id });
  }
  items.sort((a, b) => b.at.getTime() - a.at.getTime() || a.key.localeCompare(b.key));
  const unreadMessages = items.filter((i) => i.kind === 'MESSAGE' || i.kind === 'GROUP_MESSAGE').reduce((n, i) => n + i.count, 0);
  return { items, unreadMessages, prefs };
}
