// F11 : ce que chacun lit d'un créneau à plusieurs. Une seule fonction pour l'écran, l'aperçu avant partage et l'export.
import { Prisma } from '@prisma/client';
import { type Tx } from '../../lib/prisma';
import { } from '../places/service';
import { openReports } from '../places/reports';
import { accessLevel } from '../places/accessibility';
import { threadOrder, type GroupAccess } from './core';

export const meetSelect = {
  id: true, title: true, status: true, creatorId: true, planId: true, chosenOptionId: true, outingId: true, createdAt: true,
  options: {
    orderBy: { position: 'asc' },
    select: { id: true, position: true, label: true, startAt: true, endAt: true, suggested: true, place: { include: { attributes: true, reports: openReports() } }, choices: { select: { memberId: true, ok: true } } },
  },
  answers: { select: { memberId: true, declined: true, share: true, meetingPoint: true } },
} satisfies Prisma.TogetherMeetSelect;
export type MeetRow = Prisma.TogetherMeetGetPayload<{ select: typeof meetSelect }>;
type OptionRow = MeetRow['options'][number];

/** Personnes dont la réponse compte : membres arrivés, hors lecteurs et hors personnes qui ne viennent pas. */
export const voters = (m: Pick<MeetRow, 'answers'>, a: GroupAccess) => {
  const out = new Set(m.answers.filter((x) => x.declined).map((x) => x.memberId));
  return a.group.members.filter((x) => x.joinedAt && x.role !== 'READER' && !out.has(x.id));
};

/**
 * COMMON : tout le monde a dit oui. CONFLICT : au moins une personne ne peut pas, quel que soit le nombre de oui.
 * WAITING : il manque une réponse, et le silence n'est jamais un accord.
 */
export function optionState(o: Pick<OptionRow, 'choices'>, people: { id: string }[]) {
  const said = people.map((p) => o.choices.find((c) => c.memberId === p.id)?.ok);
  const waiting = said.filter((v) => v === undefined).length;
  return { yes: said.filter((v) => v === true).length, waiting, state: said.includes(false) ? 'CONFLICT' as const : waiting || !people.length ? 'WAITING' as const : 'COMMON' as const };
}

export function meetDto(m: MeetRow, a: GroupAccess) {
  const people = voters(m, a);
  const mine = m.answers.find((x) => x.memberId === a.own.id);
  const alias = (memberId: string | null) => a.group.members.find((x) => x.id === memberId && x.joinedAt)?.profile;
  const author = m.creatorId === a.own.id ? undefined : alias(m.creatorId);
  // Seulement les pseudos des personnes qui l'ont choisi, et seulement là où elles sont disponibles.
  const shown = new Set(m.answers.filter((x) => x.share && !x.declined).map((x) => x.memberId));
  return {
    id: m.id, title: m.title, status: m.status, createdAt: m.createdAt,
    author: author ? { id: author.id, alias: author.alias } : null,
    canManage: a.isOwner || m.creatorId === a.own.id,
    canAnswer: a.own.role !== 'READER' && m.status === 'OPEN',
    // Le plan de départ n'appartient qu'à son auteur : les autres ne savent même pas qu'il existe.
    planId: m.creatorId === a.own.id ? m.planId : null,
    people: people.length,
    declined: m.answers.filter((x) => x.declined).length,
    myAnswer: mine?.declined ? 'DECLINED' : m.options.some((o) => o.choices.some((c) => c.memberId === a.own.id)) ? 'ANSWERED' : 'NONE',
    share: mine?.share ?? false,
    options: m.options.map((o) => {
      const s = optionState(o, people);
      return {
        id: o.id, label: o.label, startAt: o.startAt, endAt: o.endAt, suggested: o.suggested, past: o.startAt <= new Date(),
        place: o.place && { id: o.place.id, name: o.place.name, city: o.place.city, isDemo: o.place.isDemo, accessLevel: accessLevel(o.place.attributes, new Date(), o.place.reports.map((r) => r.type)) },
        mine: mine?.declined ? null : (o.choices.find((c) => c.memberId === a.own.id)?.ok ?? null),
        ...s,
        names: o.choices.filter((c) => c.ok && c.memberId !== a.own.id && shown.has(c.memberId)).flatMap((c) => alias(c.memberId)?.alias ?? []).sort((x, y) => x.localeCompare(y, 'fr')),
      };
    }),
    meetingPoints: m.answers.filter((x) => x.meetingPoint && alias(x.memberId)).map((x) => ({ text: x.meetingPoint!, alias: alias(x.memberId)!.alias, mine: x.memberId === a.own.id })),
    chosenOptionId: m.chosenOptionId, outingId: m.outingId,
  };
}

export async function meetsOf(tx: Tx, a: GroupAccess) {
  const rows = await tx.togetherMeet.findMany({ where: { groupId: a.group.id }, orderBy: threadOrder, select: meetSelect });
  return rows.map((m) => meetDto(m, a));
}
