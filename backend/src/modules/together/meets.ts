// F11 : organiser une sortie à plusieurs. L'organisateur propose des créneaux, chacun répond pour soi.
// La faisabilité est calculée pour la personne qui la demande, renvoyée à elle seule et jamais enregistrée.
import { Router, type Request } from 'express';
import { z } from 'zod';
import { type Tx } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import { fmtHm, localDateStr } from '../../lib/tz';
import { getFullProfile, type FullProfile } from '../profile/service';
import { checkOuting, doorSchema } from '../planner/outingCheck';
import { notifyGroup } from '../push/service';
import { duplicateConflict, groupAccess, groupUnavailable, groupWrite, serial, snapshot, type GroupAccess } from './core';
import { canManage, lifeLimit, visiblePlace } from './groupLife';
import { meetDto, meetSelect, meetsOf, optionState, voters, type MeetRow } from './meetView';

export const meetsRouter = Router();
const id = (req: Request, name = 'id') => z.string().uuid().parse(req.params[name]);
const MAX_OPTIONS = 8;
const DAY = 86400_000;

// ── Schémas ──
const when = z.string().datetime({ offset: true });
const optionSchema = z.object({ startAt: when, endAt: when.optional(), label: z.string().trim().max(120).default(''), placeId: z.string().uuid().optional() }).strict()
  .refine((o) => !!o.label || !!o.placeId, 'Indiquez un lieu')
  .refine((o) => !o.endAt || (new Date(o.endAt) > new Date(o.startAt) && new Date(o.endAt).getTime() - new Date(o.startAt).getTime() <= DAY), 'La fin doit suivre le début, dans les 24 heures');
const keyOf = (o: { startAt: string | Date; label?: string; placeId?: string | null }) => `${new Date(o.startAt).toISOString()}|${o.placeId ?? (o.label ?? '').toLocaleLowerCase('fr')}`;
const meetFields = {
  title: z.string().trim().min(3).max(80),
  options: z.array(optionSchema).min(2, 'Proposez au moins deux créneaux ou lieux').max(6).refine((l) => new Set(l.map(keyOf)).size === l.length, 'Deux propositions sont identiques'),
};
export const meetPreviewSchema = z.object(meetFields).strict();
export const meetSchema = z.object({
  ...meetFields,
  clientId: z.string().uuid(),
  /** Mon plan de départ : jamais montré au groupe, jamais modifié par lui. */
  planId: z.string().uuid().optional(),
}).strict();
export const meetAnswerSchema = z.object({
  declined: z.boolean().default(false),
  /** Aucun motif n'est accepté : un non se suffit. */
  choices: z.array(z.object({ optionId: z.string().uuid(), ok: z.boolean() }).strict()).max(MAX_OPTIONS).default([]),
  share: z.boolean().default(false),
}).strict().refine((b) => !b.declined || (!b.choices.length && !b.share), 'Si vous ne venez pas, aucune disponibilité n’est enregistrée')
  .refine((b) => new Set(b.choices.map((c) => c.optionId)).size === b.choices.length, 'Réponse en double');
export const meetPointSchema = z.object({ text: z.string().trim().max(120).nullable() }).strict();
export const meetChooseSchema = z.object({
  optionId: z.string().uuid(),
  meetingPoint: z.string().trim().max(120).optional(),
  /** L'organisateur a vu qu'il manque des réponses ; ces personnes restent « sans réponse ». */
  withoutAnswers: z.boolean().default(false),
}).strict();
export const meetOptionSchema = optionSchema;
export const meetFeasibilitySchema = z.object({ door: doorSchema.default({}) }).strict();
export const meetAlternativesSchema = z.object({ optionId: z.string().uuid(), door: doorSchema.default({}) }).strict();
export const memberRoleSchema = z.object({ role: z.enum(['PARTICIPANT', 'READER']) }).strict();

// ── Accès ──
async function meetIn(tx: Tx, a: GroupAccess, req: Request) {
  const meet = await tx.togetherMeet.findFirst({ where: { id: id(req, 'meetId'), groupId: a.group.id }, select: meetSelect });
  if (!meet) throw notFound('Proposition');
  return meet;
}
async function openMeet(tx: Tx, req: Request) {
  const a = await groupWrite(tx, uid(req), id(req));
  const meet = await meetIn(tx, a, req);
  if (meet.status !== 'OPEN') throw new HttpError(409, 'meet_closed', 'Ce choix est terminé. Répondez maintenant dans la sortie.');
  return { a, meet };
}

type OptionInput = z.infer<typeof optionSchema>;
async function checkOptions(tx: Tx, options: OptionInput[]) {
  const now = Date.now();
  const names: string[] = [];
  for (const o of options) {
    const t = new Date(o.startAt).getTime();
    if (t <= now || t > now + 366 * DAY) throw new HttpError(400, 'invalid_outing_date', 'Choisissez des dates futures dans les douze prochains mois.');
    if (o.placeId) await visiblePlace(tx, o.placeId);
    // Le nom affiché est celui du lieu dont on montre l'accessibilité.
    names.push(o.placeId ? (await tx.place.findUniqueOrThrow({ where: { id: o.placeId }, select: { name: true } })).name.slice(0, 120) : o.label);
  }
  return names;
}

// ── Proposer ──
meetsRouter.get('/groups/:id/meets', ah(async (req, res) => {
  res.json(await snapshot(async (tx) => ({ items: await meetsOf(tx, await groupAccess(tx, uid(req), id(req))) })));
}));

meetsRouter.get('/groups/:id/meets/:meetId', ah(async (req, res) => {
  res.json(await snapshot(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    return { ...meetDto(await meetIn(tx, a, req), a), groupName: a.group.name };
  }));
}));

/** Aperçu : exactement ce que liront les autres membres, sans rien enregistrer. */
meetsRouter.post('/groups/:id/meets/preview', ah(async (req, res) => {
  const body = meetPreviewSchema.parse(req.body);
  res.json(await snapshot(async (tx) => {
    const a = await groupWrite(tx, uid(req), id(req));
    if (!a.isOwner && !a.group.membersCanPropose) throw groupUnavailable();
    const names = await checkOptions(tx, body.options);
    const places = await tx.place.findMany({ where: { id: { in: body.options.flatMap((o) => o.placeId ?? []) } }, include: meetSelect.options.select.place.include });
    const others = a.group.members.filter((m) => m.joinedAt && m.id !== a.own.id);
    const row: MeetRow = {
      id: '', title: body.title, status: 'OPEN', creatorId: a.own.id, planId: null, chosenOptionId: null, outingId: null, createdAt: new Date(), answers: [],
      options: body.options.map((o, i) => ({ id: String(i), position: i, label: names[i], startAt: new Date(o.startAt), endAt: o.endAt ? new Date(o.endAt) : null, suggested: false, place: places.find((p) => p.id === o.placeId) ?? null, choices: [] })),
    };
    // Vu par quelqu'un d'autre que moi.
    const reader = { ...a, isOwner: false, own: { ...a.own, id: 'autre', role: 'PARTICIPANT' as const } };
    return { meet: meetDto(row, reader), readers: others.map((m) => m.profile.alias).sort((x, y) => x.localeCompare(y, 'fr')) };
  }));
}));

meetsRouter.post('/groups/:id/meets', ah(async (req, res) => {
  const body = meetSchema.parse(req.body);
  const { created, ...data } = await serial(async (tx) => {
    const a = await groupWrite(tx, uid(req), id(req));
    if (!a.isOwner && !a.group.membersCanPropose) throw groupUnavailable();
    const key = { groupId: a.group.id, clientId: body.clientId };
    const previous = await tx.togetherMeet.findUnique({ where: { groupId_clientId: key }, select: meetSelect });
    if (previous) {
      const first = previous.options.filter((o) => !o.suggested);
      const same = previous.creatorId === a.own.id && previous.title === body.title && first.length === body.options.length
        && first.every((o, i) => keyOf({ ...o, placeId: o.place?.id }) === keyOf({ ...body.options[i], ...(body.options[i].placeId ? {} : { label: body.options[i].label }) }));
      if (!same) throw duplicateConflict();
      return { id: previous.id, created: false };
    }
    if (body.planId && !(await tx.plan.count({ where: { id: body.planId, userId: uid(req), status: { not: 'CANCELLED' } } }))) throw notFound('Plan');
    const names = await checkOptions(tx, body.options);
    if ((await tx.togetherMeet.count({ where: { groupId: a.group.id } })) >= 50) throw lifeLimit('50 choix de créneaux par groupe');
    const meet = await tx.togetherMeet.create({ data: { ...key, creatorId: a.own.id, planId: body.planId ?? null, title: body.title }, select: { id: true } });
    await tx.togetherMeetOption.createMany({ data: body.options.map((o, position) => ({
      meetId: meet.id, position, label: names[position], startAt: new Date(o.startAt), endAt: o.endAt ? new Date(o.endAt) : null, placeId: o.placeId ?? null,
    })) });
    return { id: meet.id, created: true };
  });
  res.status(created ? 201 : 200).json(data);
  if (created) notifyGroup(uid(req), id(req));
}));

/** Proposer un autre créneau vaut disponibilité pour soi, et pour personne d'autre. */
meetsRouter.post('/groups/:id/meets/:meetId/options', ah(async (req, res) => {
  const body = optionSchema.parse(req.body);
  const data = await serial(async (tx) => {
    const { a, meet } = await openMeet(tx, req);
    const [label] = await checkOptions(tx, [body]);
    const same = meet.options.find((o) => keyOf({ ...o, placeId: o.place?.id }) === keyOf({ ...body, label }));
    if (same) return { id: same.id };
    if (meet.options.length >= MAX_OPTIONS) throw lifeLimit(`${MAX_OPTIONS} créneaux par choix`);
    if (meet.answers.some((x) => x.memberId === a.own.id && x.declined)) throw new HttpError(409, 'meet_declined', 'Vous avez dit ne pas venir. Changez d’abord votre réponse.');
    const option = await tx.togetherMeetOption.create({ data: {
      meetId: meet.id, position: Math.max(...meet.options.map((o) => o.position)) + 1, label, startAt: new Date(body.startAt), endAt: body.endAt ? new Date(body.endAt) : null, placeId: body.placeId ?? null, suggested: true,
    }, select: { id: true } });
    await tx.togetherMeetChoice.create({ data: { optionId: option.id, memberId: a.own.id, ok: true } });
    return option;
  });
  res.json(data);
  notifyGroup(uid(req), id(req));
}));

// ── Répondre ──
meetsRouter.put('/groups/:id/meets/:meetId/answer', ah(async (req, res) => {
  const body = meetAnswerSchema.parse(req.body);
  await serial(async (tx) => {
    const { a, meet } = await openMeet(tx, req);
    if (body.choices.some((c) => !meet.options.some((o) => o.id === c.optionId))) throw notFound('Proposition');
    const key = { meetId: meet.id, memberId: a.own.id };
    await tx.togetherMeetChoice.deleteMany({ where: { memberId: a.own.id, option: { meetId: meet.id } } });
    await tx.togetherMeetChoice.createMany({ data: body.choices.map((c) => ({ ...c, memberId: a.own.id })) });
    const data = { declined: body.declined, share: body.share, ...(body.declined ? { meetingPoint: null } : {}) };
    await tx.togetherMeetAnswer.upsert({ where: { meetId_memberId: key }, create: { ...key, groupId: a.group.id, ...data }, update: data });
  });
  res.status(204).end();
}));

meetsRouter.put('/groups/:id/meets/:meetId/meeting-point', ah(async (req, res) => {
  const text = meetPointSchema.parse(req.body).text || null;
  await serial(async (tx) => {
    const { a, meet } = await openMeet(tx, req);
    const key = { meetId: meet.id, memberId: a.own.id };
    if (meet.answers.some((x) => x.memberId === a.own.id && x.declined)) throw new HttpError(409, 'meet_declined', 'Vous avez dit ne pas venir. Changez d’abord votre réponse.');
    await tx.togetherMeetAnswer.upsert({ where: { meetId_memberId: key }, create: { ...key, groupId: a.group.id, meetingPoint: text }, update: { meetingPoint: text } });
  });
  res.status(204).end();
}));

// ── Choisir, arrêter ──
meetsRouter.post('/groups/:id/meets/:meetId/choose', ah(async (req, res) => {
  const body = meetChooseSchema.parse(req.body);
  const { created, ...data } = await serial(async (tx) => {
    const a = await groupWrite(tx, uid(req), id(req));
    const meet = await meetIn(tx, a, req);
    if (!canManage(a, meet)) throw groupUnavailable();
    const option = meet.options.find((o) => o.id === body.optionId);
    if (!option) throw notFound('Proposition');
    if (meet.status === 'CHOSEN' && meet.chosenOptionId === option.id && meet.outingId) return { outingId: meet.outingId, created: false };
    if (meet.status !== 'OPEN') throw new HttpError(409, 'meet_closed', 'Ce choix est déjà terminé.');
    if (option.startAt <= new Date()) throw new HttpError(409, 'outing_state', 'Ce créneau est passé.');
    const s = optionState(option, voters(meet, a));
    // Une majorité ne suffit pas : la personne empêchée peut dire « sans moi », personne ne le décide pour elle.
    if (s.state === 'CONFLICT') throw new HttpError(409, 'not_common', 'Au moins une personne ne peut pas à ce moment. Proposez un autre créneau, ou attendez qu’elle dise que le groupe peut sortir sans elle.');
    if (s.waiting && !body.withoutAnswers) throw new HttpError(409, 'answers_missing', `Il manque ${s.waiting} réponse${s.waiting > 1 ? 's' : ''}. Une absence de réponse n’est pas un accord.`);
    if ((await tx.togetherGroupOuting.count({ where: { groupId: a.group.id } })) >= 100) throw lifeLimit('100 sorties par groupe');
    const outing = await tx.togetherGroupOuting.create({ data: {
      groupId: a.group.id, clientId: meet.id, creatorId: a.own.id, title: meet.title, location: option.label, startAt: option.startAt, placeId: option.place?.id ?? null, meetingPoint: body.meetingPoint || null,
    }, select: { id: true } });
    await tx.togetherMeet.update({ where: { id: meet.id }, data: { status: 'CHOSEN', chosenOptionId: option.id, outingId: outing.id } });
    // Être disponible n'est pas s'engager : chacun confirme ensuite sa venue, y compris l'organisateur.
    return { outingId: outing.id, created: true };
  });
  res.status(created ? 201 : 200).json(data);
  if (created) notifyGroup(uid(req), id(req));
}));

meetsRouter.post('/groups/:id/meets/:meetId/cancel', ah(async (req, res) => {
  await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    const meet = await meetIn(tx, a, req);
    if (!canManage(a, meet)) throw groupUnavailable();
    if (meet.status === 'CHOSEN') throw new HttpError(409, 'meet_closed', 'Le créneau est choisi : annulez la sortie elle-même.');
    if (meet.status === 'OPEN') await tx.togetherMeet.update({ where: { id: meet.id }, data: { status: 'CANCELLED' } });
  });
  res.status(204).end();
}));

meetsRouter.delete('/groups/:id/meets/:meetId', ah(async (req, res) => {
  await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    const meet = await meetIn(tx, a, req);
    if (!canManage(a, meet)) throw groupUnavailable();
    await tx.togetherMeet.delete({ where: { id: meet.id } });
  });
  res.status(204).end();
}));

// ── Faisabilité, pour moi seul ──
type Slot = { startAt: Date; endAt: Date | null; placeId: string | null };
export interface Feasibility { verdict: 'ok' | 'to_confirm' | 'refused' | 'unknown'; reasons: string[]; returnText: string | null; questions: string[] }

/** Même calcul que « Vérifier ma sortie » : aucune estimation à part. Un lieu hors annuaire reste inconnu. */
export async function feasibility(userId: string, slot: Slot, door: z.infer<typeof doorSchema>, profile: FullProfile, now = new Date()): Promise<Feasibility> {
  const unknown = (reason: string): Feasibility => ({ verdict: 'unknown', reasons: [reason], returnText: null, questions: [] });
  if (!slot.placeId) return unknown('Ce lieu n’est pas dans l’annuaire : le trajet et l’accès ne peuvent pas être vérifiés.');
  const tz = profile.timeZone;
  try {
    const { answer } = await checkOuting(userId, {
      placeId: slot.placeId, date: localDateStr(slot.startAt, tz), startTime: fmtHm(slot.startAt, tz), door: { ...(slot.endAt ? { leaveAt: fmtHm(slot.endAt, tz) } : {}), ...door },
    }, now, profile);
    const best = answer.proposals[0];
    const questions = answer.questions.map((q) => q.text);
    if (!best) return { ...unknown('Aucun trajet ne peut être calculé pour ce créneau.'), questions };
    const reasons = [...best.issues.map((i) => i.text), ...best.toConfirm, ...answer.access.map((x) => `${x.topic} : ${x.text}`)];
    return { verdict: best.verdict, reasons: [...new Set(reasons)].slice(0, 6), returnText: best.returnText, questions };
  } catch (e) {
    if (e instanceof HttpError && e.status < 500) return e.code === 'plan_expired' ? { verdict: 'refused', reasons: [e.message], returnText: null, questions: [] } : unknown(e.message);
    throw e;
  }
}
const PRIVATE_NOTE = 'Calculé pour vous seul. Ni ce résultat ni ses raisons ne sont enregistrés ou envoyés au groupe.';
const readMeet = (req: Request) => snapshot(async (tx) => meetIn(tx, await groupAccess(tx, uid(req), id(req)), req));

meetsRouter.post('/groups/:id/meets/:meetId/feasibility', ah(async (req, res) => {
  const { door } = meetFeasibilitySchema.parse(req.body ?? {});
  const meet = await readMeet(req);
  const profile = await getFullProfile(uid(req));
  const items = [];
  for (const o of meet.options) items.push({ optionId: o.id, ...(await feasibility(uid(req), { startAt: o.startAt, endAt: o.endAt, placeId: o.place?.id ?? null }, door, profile)) });
  res.json({ items, note: PRIVATE_NOTE });
}));

/** Autres moments essayés, du plus proche au plus lointain. */
const SHIFTS_MIN = [-60, 60, -120, 120, 24 * 60, 48 * 60, 7 * 24 * 60];
meetsRouter.post('/groups/:id/meets/:meetId/alternatives', ah(async (req, res) => {
  const { optionId, door } = meetAlternativesSchema.parse(req.body);
  const meet = await readMeet(req);
  const base = meet.options.find((o) => o.id === optionId);
  if (!base) throw notFound('Proposition');
  const profile = await getFullProfile(uid(req));
  const taken = new Set(meet.options.map((o) => keyOf({ ...o, placeId: o.place?.id })));
  const items = [];
  for (const shift of SHIFTS_MIN) {
    if (items.length === 3) break;
    const move = (d: Date) => new Date(d.getTime() + shift * 60_000);
    const slot = { startAt: move(base.startAt), endAt: base.endAt && move(base.endAt), placeId: base.place?.id ?? null };
    if (slot.startAt <= new Date() || taken.has(keyOf({ ...slot, label: base.label }))) continue;
    const f = await feasibility(uid(req), slot, door, profile);
    // Un lieu hors annuaire ne se vérifie pas : aucune suggestion inventée.
    if (f.verdict === 'ok' || f.verdict === 'to_confirm') items.push({ ...slot, label: base.label, verdict: f.verdict, reasons: f.reasons });
  }
  res.json({ items, checked: base.place !== null, note: PRIVATE_NOTE });
}));

// ── Rôles ──
meetsRouter.put('/groups/:id/members/:memberId/role', ah(async (req, res) => {
  const { role } = memberRoleSchema.parse(req.body);
  await serial(async (tx) => {
    const a = await groupAccess(tx, uid(req), id(req));
    const other = a.group.members.find((m) => m.id === id(req, 'memberId') && m.profileId !== a.group.ownerId);
    if (!a.isOwner || !other) throw groupUnavailable();
    if (other.role === role) return;
    await tx.togetherGroupMember.update({ where: { id: other.id }, data: { role } });
    if (role === 'PARTICIPANT') return;
    // Un lecteur ne s'engage plus : ses réponses à venir disparaissent, ses tâches redeviennent libres.
    const coming = { startAt: { gt: new Date() } };
    await tx.togetherGroupRsvp.deleteMany({ where: { memberId: other.id, outing: coming } });
    await tx.togetherRide.deleteMany({ where: { memberId: other.id, outing: coming } });
    await tx.togetherRideRequest.deleteMany({ where: { memberId: other.id, ride: { outing: coming } } });
    await tx.togetherOutingTask.updateMany({ where: { assigneeId: other.id, doneAt: null, outing: coming }, data: { assigneeId: null } });
    await tx.togetherMeetAnswer.deleteMany({ where: { memberId: other.id, meet: { status: 'OPEN' } } });
    await tx.togetherMeetChoice.deleteMany({ where: { memberId: other.id, option: { meet: { status: 'OPEN' } } } });
    await tx.togetherConsultAnswer.deleteMany({ where: { memberId: other.id } });
    await tx.togetherPollVote.deleteMany({ where: { memberId: other.id, option: { poll: { closedAt: null } } } });
  });
  res.status(204).end();
}));
