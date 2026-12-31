// Vague 8 : invitations en attente, « Qui voit quoi », suggestions d'un groupe, récapitulatif des décisions, suivi des signalements.
// Lecture seule. Aucune route ne lit les besoins, le Freedom Pass, le planning ni les routines.
import { Router, type Request } from 'express';
import { z } from 'zod';
import type { PlaceCategory, Prisma } from '@prisma/client';
import { prisma, type Tx } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { ah } from '../../lib/errors';
import { localParts, zoned } from '../../lib/tz';
import { claimOf } from '../moderation/access';
import { demoFilter } from '../places/service';
import { blockedUsers, groupAccess, groupAccesses, member, participant, publicSelect, snapshot, threadOrder, type GroupAccess } from './core';
import { groupOutingDto, organisation, outingRowSelect, placeBrief, placeInclude, pollDto, pollSelect } from './groupLife';
import { meetsOf } from './meetView';
import { consultsOf } from './consults';
import { listedUser } from './safety';

export const insightsRouter = Router();
const id = (req: Request) => z.string().uuid().parse(req.params.id);
type Me = Awaited<ReturnType<typeof member>>;

/** Mes relations (acceptées ou non), sans les personnes bloquées. */
async function links(tx: Tx, me: Me) {
  const excluded = await blockedUsers(tx, me.userId);
  const rows = await tx.togetherConnection.findMany({
    where: participant(me.id), orderBy: [{ createdAt: 'desc' }, { id: 'asc' }],
    include: { low: { select: { ...publicSelect, userId: true } }, high: { select: { ...publicSelect, userId: true } } },
  });
  return rows.flatMap((c) => {
    const { userId, ...profile } = c.lowId === me.id ? c.high : c.low;
    return excluded.includes(userId) ? [] : [{ id: c.id, createdAt: c.createdAt, state: c.acceptedAt ? 'FRIEND' : c.requestedBy === me.id ? 'OUTGOING' : 'INCOMING', profile }];
  });
}

// ── Invitations en attente, reçues et envoyées ──
insightsRouter.get('/invitations', ah(async (req, res) => {
  res.json(await snapshot(async (tx) => {
    const me = await member(tx, uid(req));
    const contacts = await links(tx, me);
    const groups = await groupAccesses(tx, me);
    const pick = (state: string) => contacts.filter((c) => c.state === state).map(({ state: _s, ...c }) => c);
    const waiting = await tx.togetherGroupMember.findMany({
      where: { groupId: { in: groups.filter((g) => g.isOwner).map((g) => g.group.id) }, joinedAt: null }, orderBy: [{ createdAt: 'desc' }, { id: 'asc' }],
      select: { id: true, createdAt: true, group: { select: { id: true, name: true } }, profile: { select: { id: true, alias: true } } },
    });
    return {
      received: {
        contacts: pick('INCOMING'),
        // Aperçu minimal avant accord : le nom du groupe et qui invite.
        groups: groups.filter((g) => !g.own.joinedAt).map((g) => ({ id: g.group.id, name: g.group.name, owner: g.group.owner, createdAt: g.own.createdAt })),
      },
      sent: { contacts: pick('OUTGOING'), groups: waiting.map((w) => ({ id: w.group.id, name: w.group.name, memberId: w.id, profile: w.profile, createdAt: w.createdAt })) },
    };
  }));
}));

// ── Qui voit quoi ──
/** Calculé avec les mêmes sélections que les écrans des autres : l'aperçu ne peut pas s'en écarter. */
insightsRouter.get('/visibility', ah(async (req, res) => {
  const userId = uid(req);
  res.json(await snapshot(async (tx) => {
    const me = await member(tx, userId);
    const profile = await tx.togetherProfile.findUniqueOrThrow({ where: { id: me.id }, select: { ...publicSelect, discoverable: true } });
    const listed = await tx.togetherProfile.count({ where: { id: me.id, discoverable: true, user: { is: listedUser() } } });
    const contacts = await links(tx, me);
    const groups = (await groupAccesses(tx, me)).filter((g) => g.own.joinedAt);
    const shares = await tx.togetherShareItem.findMany({ where: { memberId: { in: groups.map((g) => g.own.id) } }, orderBy: { key: 'asc' }, select: { memberId: true, key: true, content: true } });
    const { displayName } = await tx.user.findUniqueOrThrow({ where: { id: userId }, select: { displayName: true } });
    const { discoverable, ...preview } = profile;
    return {
      preview, directory: { chosen: discoverable, listed: listed > 0 },
      contacts: contacts.filter((c) => c.state === 'FRIEND').map((c) => c.profile.alias), pending: contacts.filter((c) => c.state !== 'FRIEND').length,
      groups: groups.map((g) => ({
        id: g.group.id, name: g.group.name, memberCount: g.group.members.filter((m) => m.joinedAt).length, showRsvp: g.own.showRsvp,
        shared: shares.filter((s) => s.memberId === g.own.id).map(({ key, content }) => ({ key, content })),
      })),
      // Hors de Together : les avis sur les lieux portent le nom du compte.
      placeReviews: { name: displayName, count: await tx.review.count({ where: { userId } }) },
    };
  }));
}));

// ── Suivi de mes signalements de membres ──
/** Reçu, en cours ou traité : rien sur la mesure ni sur l'autre personne. */
insightsRouter.get('/reports', ah(async (req, res) => {
  const me = uid(req);
  const rows = await prisma.togetherReport.findMany({
    where: { reporterId: me }, orderBy: { createdAt: 'desc' }, take: 50,
    select: { id: true, reason: true, status: true, createdAt: true, moderatedAt: true, claimedById: true, claimedAt: true, claimedBy: { select: { role: true } } },
  });
  res.json({ items: rows.map((r) => ({
    id: r.id, reason: r.reason, createdAt: r.createdAt, closedAt: r.moderatedAt,
    state: r.status !== 'OPEN' ? 'DONE' : claimOf(r, me) ? 'IN_PROGRESS' : 'RECEIVED',
  })) });
}));

// ── Récapitulatif des décisions ──
/** Une sortie est dite confirmée quand au moins deux personnes ont répondu « Je participe ». */
const CONFIRMED_FROM = 2;
insightsRouter.get('/groups/:id/summary', ah(async (req, res) => {
  res.json(await snapshot(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    const groupId = a.group.id, now = new Date();
    const upcoming = await tx.togetherGroupOuting.findMany({ where: { groupId, cancelledAt: null, startAt: { gt: now } }, orderBy: [{ startAt: 'asc' }, { id: 'asc' }], select: outingRowSelect });
    const cancelled = await tx.togetherGroupOuting.findMany({ where: { groupId, cancelledAt: { not: null } }, orderBy: { cancelledAt: 'desc' }, take: 20, select: outingRowSelect });
    const polls = await tx.togetherPoll.findMany({ where: { groupId }, orderBy: threadOrder, select: pollSelect });
    // Le pseudo n'apparaît que pour les personnes qui l'ont choisi dans ce groupe ; les autres comptent dans le total.
    const visible = new Map((await tx.togetherGroupMember.findMany({ where: { groupId, joinedAt: { not: null }, showRsvp: true }, select: { id: true, profile: { select: { alias: true } } } })).map((m) => [m.id, m.profile.alias]));
    const outings = [];
    for (const o of upcoming) {
      const going = o.rsvps.filter((r) => r.decision === 'GOING' && r.memberId !== a.own.id);
      const names = going.flatMap((r) => visible.get(r.memberId) ?? []).sort((x, y) => x.localeCompare(y, 'fr'));
      outings.push({ ...groupOutingDto(o, a), attendees: names, others: going.length - names.length, ...(await organisation(tx, a, o.id)) });
    }
    const meets = await meetsOf(tx, a);
    const consults = await consultsOf(tx, a);
    const reader = a.own.role === 'READER';
    const open = polls.filter((p) => !p.closedAt).map((p) => pollDto(p, a));
    return {
      groupName: a.group.name, showRsvp: a.own.showRsvp,
      waiting: [
        ...outings.filter((o) => !o.myDecision && !reader).map((o) => ({ kind: 'OUTING', id: o.id, title: o.title, startAt: o.startAt })),
        ...open.filter((p) => !reader && !p.options.some((x) => x.mine)).map((p) => ({ kind: 'POLL', id: p.id, title: p.title, startAt: null })),
        ...meets.filter((m) => m.canAnswer && m.myAnswer !== 'DECLINED' && m.options.some((o) => o.mine === null && !o.past)).map((m) => ({ kind: 'MEET', id: m.id, title: m.title, startAt: null })),
        ...consults.filter((c) => c.canAnswer && !c.mine).map((c) => ({ kind: 'CONSULT', id: c.id, title: c.title, startAt: null })),
        ...outings.filter((o) => o.rides.some((r) => r.requests.some((x) => x.state === 'PENDING'))).map((o) => ({ kind: 'RIDE_REQUEST', id: o.id, title: o.title, startAt: o.startAt })),
      ],
      confirmed: outings.filter((o) => o.going >= CONFIRMED_FROM), upcoming: outings.filter((o) => o.going < CONFIRMED_FROM),
      cancelled: cancelled.map((o) => groupOutingDto(o, a)),
      closedPolls: polls.filter((p) => p.closedAt).sort((x, y) => y.closedAt!.getTime() - x.closedAt!.getTime()).slice(0, 20).map((p) => {
        const dto = pollDto(p, a);
        const best = Math.max(...dto.options.map((o) => o.votes));
        // Égalité : toutes les propositions en tête. Aucun vote : aucun résultat inventé.
        return { id: p.id, title: p.title, kind: p.kind, voters: dto.voters, closedAt: p.closedAt, winners: best ? dto.options.filter((o) => o.votes === best).map(({ label, startAt, votes }) => ({ label, startAt, votes })) : [] };
      }),
    };
  }));
}));

// ── Suggestions ──
/** Centres d'intérêt Together → lieux et événements déjà en base. Voyage et jeux n'ont pas de catégorie sûre : rien n'est inventé. */
const MATCH: Record<string, { label: string; places: PlaceCategory[]; events: string[] }> = {
  concerts: { label: 'les concerts', places: ['CONCERT_VENUE'], events: ['Concert', 'Festival'] },
  musique: { label: 'la musique', places: ['CONCERT_VENUE'], events: ['Musique', 'Concert', 'Festival'] },
  restaurants: { label: 'les restaurants', places: ['RESTAURANT'], events: [] },
  cinema: { label: 'le cinéma', places: ['CINEMA'], events: ['Projection'] },
  culture: { label: 'la culture', places: ['MUSEUM'], events: ['Théâtre', 'Spectacle', 'Exposition', 'Visite', 'Lecture', 'Conférence'] },
  sport: { label: 'le sport', places: ['SPORT'], events: [] },
  shopping: { label: 'le shopping', places: ['SHOP'], events: ['Marché', 'Brocante', 'Vente'] },
};
const ACCESS_ORDER = ['verified_accessible', 'declared_accessible', 'partial', 'unknown', 'not_accessible'];
const MAX_EACH = 6;

/** Intérêts utilisables : les miens, et ceux que je peux déjà lire (annuaire public ou contact accepté) parmi les membres. */
async function usableInterests(tx: Tx, a: GroupAccess) {
  const others = a.group.members.filter((m) => m.joinedAt && m.profileId !== a.me.id).map((m) => m.profileId);
  const mine = await tx.togetherProfile.findUniqueOrThrow({ where: { id: a.me.id }, select: { interests: true } });
  const readable = await tx.togetherProfile.findMany({
    where: { id: { in: others }, OR: [
      { discoverable: true, user: { is: listedUser() } },
      { lowLinks: { some: { highId: a.me.id, acceptedAt: { not: null } } } }, { highLinks: { some: { lowId: a.me.id, acceptedAt: { not: null } } } },
    ] },
    select: { interests: true },
  });
  return Object.keys(MATCH).map((key) => ({ key, me: mine.interests.includes(key), others: readable.filter((p) => p.interests.includes(key)).length }))
    .filter((i) => i.me || i.others).sort((x, y) => Number(y.me) + y.others - Number(x.me) - x.others);
}
type Interest = Awaited<ReturnType<typeof usableInterests>>[number];
const whyOf = (i: Interest) => {
  const people = i.others > 1 ? `${i.others} membres` : 'un autre membre';
  const label = MATCH[i.key].label;
  if (i.me && i.others) return `Vous et ${people} avez indiqué aimer ${label}.`;
  return i.me ? `Vous avez indiqué aimer ${label}.` : `${i.others > 1 ? `${i.others} membres ont` : 'Un autre membre a'} indiqué aimer ${label}.`;
};

insightsRouter.get('/groups/:id/suggestions', ah(async (req, res) => {
  const userId = uid(req);
  res.json(await snapshot(async (tx) => {
    const a = await groupAccess(tx, userId, id(req));
    const interests = await usableInterests(tx, a);
    const profile = await tx.profile.findUnique({ where: { userId }, select: { city: true, timeZone: true } });
    // Ville : celle des sorties déjà faites avec ce groupe, sinon la mienne (réponse visible de moi seul).
    const past = await tx.togetherGroupOuting.findFirst({ where: { groupId: a.group.id, placeId: { not: null } }, orderBy: { startAt: 'desc' }, select: { place: { select: { city: true } } } });
    const city = past?.place?.city ?? profile?.city ?? null;
    const base = { canPropose: a.isOwner || (a.group.membersCanPropose && a.own.role !== 'READER'), city, cityFrom: past?.place ? 'GROUP' : city ? 'PROFILE' : null };
    if (!interests.length || !city) return { ...base, missing: !interests.length ? 'INTERESTS' : 'CITY', items: [] };
    const inCity = { equals: city, mode: 'insensitive' as const };
    const allowed = demoFilter().isDemo === false ? [false] : [false, true];
    const now = new Date();
    const today = localParts(now, profile?.timeZone ?? 'Europe/Paris');
    const until = new Date(now.getTime() + 60 * 86400_000);
    const items: object[] = [];
    // Données réelles d'abord ; la démonstration ne sert que s'il n'y a rien de réel, et reste marquée.
    for (const isDemo of allowed) {
      if (items.length) break;
      const events = await tx.cultureEvent.findMany({
        where: { isDemo, city: inCity, types: { hasSome: interests.flatMap((i) => MATCH[i.key].events) }, startDate: { gte: zoned(today.year, today.month, today.day), lte: until } },
        orderBy: [{ startDate: 'asc' }, { id: 'asc' }], take: 40, include: { place: { include: placeInclude() } },
      });
      let n = 0;
      for (const e of events) {
        if (n === MAX_EACH || (!e.allDay && e.startDate <= now)) continue;
        const i = interests.find((x) => MATCH[x.key].events.some((t) => e.types.includes(t)))!;
        n += 1;
        items.push({ id: e.id, kind: 'EVENT', interest: i.key, why: whyOf(i), title: e.title, location: e.venueName ?? e.city, startAt: e.startDate, allDay: e.allDay, place: placeBrief(e.place), isDemo });
      }
      n = 0;
      // Un tour par centre d'intérêt : aucune catégorie n'occupe toute la liste.
      const queues: { i: Interest; rows: Prisma.PlaceGetPayload<{ include: ReturnType<typeof placeInclude> }>[] }[] = [];
      for (const i of interests) {
        const rows = await tx.place.findMany({ where: { isDemo, city: inCity, category: { in: MATCH[i.key].places } }, include: placeInclude(), orderBy: [{ name: 'asc' }, { id: 'asc' }], take: 60 });
        queues.push({ i, rows: rows.sort((x, y) => ACCESS_ORDER.indexOf(placeBrief(x)!.accessLevel) - ACCESS_ORDER.indexOf(placeBrief(y)!.accessLevel)) });
      }
      const seen = new Set<string>();
      while (n < MAX_EACH && queues.some((q) => q.rows.length)) {
        for (const { i, rows } of queues) {
          const p = rows.shift();
          if (!p || n === MAX_EACH || seen.has(p.id)) continue;
          seen.add(p.id); n += 1;
          items.push({ id: p.id, kind: 'PLACE', interest: i.key, why: whyOf(i), title: p.name, location: p.name, startAt: null, allDay: false, place: placeBrief(p), isDemo });
        }
      }
    }
    return { ...base, missing: null, items };
  }));
}));
