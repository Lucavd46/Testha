import { visiblePlan } from '../../lib/catalogue';
import { Prisma, type OutingSession } from '@prisma/client';
import { Router } from 'express';
import { z } from 'zod';
import { requireAuth, uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import { prisma } from '../../lib/prisma';
import { isoInZone } from '../../lib/tz';
import { isImmovable } from '../calendar/conflicts';
import { loadSlots } from '../calendar/routes';
import { alternativesAt } from '../move/networks';
import { doorToDoor } from '../planner/doorToDoor';
import type { PlanContent } from '../planner/engine';
import { getFullProfile } from '../profile/service';
import { arrivalGap } from './reviews';
import { endSession } from './session';
import { contactsOf, dayStart, inZone, ISSUES, replan, stillPossible, summary, VENUE, type Live, type Proposal } from './live';

export const outingRouter = Router();
outingRouter.use(requireAuth);

type Pending = Omit<ReturnType<typeof replan>, 'live'> & { version: number };
type Session = Omit<OutingSession, 'content' | 'pending'> & { content: Live; pending: Pending | null };
const json = (v: unknown) => v as Prisma.InputJsonValue;
const id = (req: { params: Record<string, string> }) => z.string().uuid().parse(req.params.id);

const NOTE = 'Aucune surveillance en temps réel : l’app ne reçoit ni retards, ni pannes, ni votre position. Vous dites où vous en êtes.';

export const startSchema = z.object({ planId: z.string().uuid() });
export const stepSchema = z.object({ step: z.number().int().min(0).max(60), version: z.number().int().min(1) });
export const replanSchema = z
  .object({
    version: z.number().int().min(1),
    issue: z.enum(ISSUES),
    minutes: z.number().int().min(1).max(240).optional(),
    stopId: z.string().min(1).max(80).optional(),
    tripMinutes: z.number().int().min(1).max(600).nullable().optional(),
    costEuros: z.number().min(0).max(2000).nullable().optional(),
  })
  .refine((b) => b.issue !== 'delay' || b.minutes, { message: 'Indiquez le retard en minutes', path: ['minutes'] })
  .refine((b) => b.issue !== 'elevator' || b.stopId, { message: 'Indiquez quel ascenseur', path: ['stopId'] });
export const applySchema = z.object({ proposalId: z.string().regex(/^[0-9a-f]{12}$/), version: z.number().int().min(1) });
export const restoreSchema = z.object({ number: z.number().int().min(1), version: z.number().int().min(1) });
export const remindersSchema = z.object({ on: z.boolean() });

async function own(userId: string, sessionId: string) {
  const s = await prisma.outingSession.findFirst({ where: { id: sessionId, userId }, include: { plan: { select: { content: true } } } });
  if (!s || !visiblePlan(s.plan)) throw notFound('Sortie');
  const { plan: _parent, ...session } = s;
  return session as unknown as Session;
}
function active(s: Session, version?: number) {
  if (s.state !== 'ACTIVE') throw new HttpError(409, 'ended', 'Cette sortie est terminée');
  if (version != null && s.version !== version) throw new HttpError(409, 'outdated', 'Le déroulé a changé entre-temps : relisez-le');
}

async function view(s: Session, now = new Date()) {
  const l = s.content;
  const z1 = (x: string | null) => x && isoInZone(x, l.timeZone);
  const revisions = await prisma.outingRevision.findMany({ where: { sessionId: s.id }, orderBy: { number: 'desc' } });
  const sum = summary(l);
  const lifts = new Map<string, string>();
  for (const x of l.steps.slice(s.step)) if (x.ride) for (const [i, k] of [x.ride.from, x.ride.to].entries()) lifts.set(k, x.label.split(', de ')[1]?.split(' à ')[i] ?? 'Arrêt');
  return {
    id: s.id,
    planId: s.planId,
    state: s.state,
    step: s.step,
    version: s.version,
    remindersOn: s.remindersOn,
    place: l.place,
    reason: l.reason,
    steps: inZone(l.steps, l.timeZone),
    home: z1(sum.home),
    deadline: z1(l.deadline),
    /** null : inconnue. Un ascenseur dit en panne peut fermer le dernier trajet : elle n'est plus annoncée. */
    exitBy: l.unavailable.stops.length ? null : z1(l.exitBy ?? null),
    marginMinutes: sum.marginMinutes,
    returnState: sum.state,
    costEuros: l.costEuros,
    incidents: l.incidents.map((i) => ({ ...i, at: z1(i.at) })),
    contacts: l.contacts,
    elevators: [{ id: VENUE, name: l.place }, ...[...lifts].map(([k, name]) => ({ id: k, name }))].filter((x) => !l.unavailable.stops.includes(x.id)),
    data: { text: l.data.text, at: z1(l.data.at) },
    revisions: revisions.map((r) => {
      const c = r.content as unknown as Live;
      return { number: r.number, reason: c.reason, home: z1(summary(c).home), problem: stillPossible(c, s.step, l.unavailable.stops, now) };
    }),
    servedAt: isoInZone(now.toISOString(), l.timeZone),
    note: NOTE,
  };
}

/** Déroulé de départ : les étapes porte à porte du plan validé, sans rien recalculer. */
export async function liveFromPlan(content: PlanContent, companion: boolean): Promise<Live> {
  const c = content;
  const place = c.place!;
  const w = c.window!;
  const at = place.virtualVenue && c.cultureEvent
    ? await prisma.cultureEvent.findUnique({ where: { id: c.cultureEvent.id }, select: { lat: true, lon: true } })
    : await prisma.place.findUnique({ where: { id: place.placeId }, select: { latitude: true, longitude: true } }).then((p) => p && { lat: p.latitude, lon: p.longitude });
  const phone = place.virtualVenue ? null : ((await prisma.place.findUnique({ where: { id: place.placeId }, select: { phone: true } }))?.phone ?? null);
  const venue = at?.lat != null && at.lon != null ? { lat: at.lat, lon: at.lon } : null;
  const door = c.adjustments?.door ?? {};
  const d = c.door ?? (c.travel
    ? doorToDoor({ door, travel: c.travel, start: new Date(w.start), leaveVenue: new Date(w.end), deadline: c.returnDeadline ? new Date(c.returnDeadline) : null, arriveTarget: new Date(w.start), settleMinutes: 0, place: place.name, activity: c.intent.activityLabel[0].toUpperCase() + c.intent.activityLabel.slice(1) })
    : null);
  if (!d) throw new HttpError(422, 'no_steps', 'Ce plan n’a pas de déroulé à suivre');
  const t = c.travel;
  return {
    // Une ancienne version du plan ne connaît pas les arrêts : on les retrouve dans son trajet.
    steps: d.segments.map((s) => {
      if (s.kind !== 'ride' || s.ride || t?.method !== 'calculated') return s;
      const leg = [t.outbound, t.inbound, t.lateInbound].flatMap((j) => j?.legs ?? []).find((x) => x.kind === 'ride' && x.departure === s.from);
      return leg?.kind === 'ride' ? { ...s, ride: { line: leg.line, from: leg.from.id, to: leg.to.id } } : s;
    }),
    place: place.name,
    activity: c.intent.activityLabel[0].toUpperCase() + c.intent.activityLabel.slice(1),
    timeZone: c.timeZone ?? 'Europe/Paris',
    venue,
    homeStop: t?.method === 'calculated' ? (t.returnByRoad ? null : (t.returnStop ?? t.homeStop)) : null,
    start: w.start,
    leaveVenue: d.leaveVenue,
    deadline: d.deadline,
    exitBy: d.deadline ? (d.latestExit ?? null) : null,
    door,
    mode: t?.method === 'calculated' ? 'public_transport' : (c.adjustments?.transport ?? 'other'),
    costEuros: null,
    companion,
    unavailable: { stops: [], modes: c.adjustments?.unavailableTransport ?? [] },
    incidents: [],
    contacts: [...(phone ? [{ name: place.name, phone, source: 'Fiche du lieu' }] : []), ...contactsOf(venue ? alternativesAt(venue) : [])],
    data: { text: t?.method === 'calculated' ? `Horaires publiés ${t.source.name}` : 'Durées données par vous ou supposées', at: c.generatedAt },
    reason: 'Plan validé',
  };
}

/** Lancer la sortie, le jour J. Rejouable : un second appui rend la même sortie. */
export async function startSession(userId: string, planId: string, now = new Date()) {
  const plan = await prisma.plan.findFirst({ where: { id: planId, userId }, include: { outingSession: true } });
  if (!plan || !visiblePlan(plan)) throw notFound('Plan');
  const existing = plan.outingSession as unknown as Session | null;
  if (existing) return existing;
  const c = plan.content as unknown as PlanContent;
  if (plan.status !== 'CONFIRMED' || !c.window || !c.place) throw new HttpError(409, 'not_confirmed', 'Validez d’abord ce plan');
  if (now < dayStart(new Date(c.window.departure), c.timeZone ?? 'Europe/Paris')) throw new HttpError(409, 'too_early', 'La sortie se lance le jour même');
  if (now.getTime() > new Date(c.window.homeArrival).getTime() + 6 * 3600_000) throw new HttpError(409, 'plan_expired', 'Cette sortie est passée');
  const profile = await getFullProfile(userId);
  const content = await liveFromPlan(c, profile.sensitive.needsCompanion && !c.adjustments?.withoutCompanion);
  try {
    return (await prisma.outingSession.create({ data: { userId, planId, content: json(content) } })) as unknown as Session;
  } catch (e) {
    if (!(e instanceof Prisma.PrismaClientKnownRequestError) || e.code !== 'P2002') throw e;
    const same = await prisma.outingSession.findUnique({ where: { planId } });
    if (same) return same as unknown as Session;
    throw new HttpError(409, 'other_active', 'Une autre sortie est en cours : terminez-la d’abord');
  }
}

/** Soin, aide ou engagement fixe touché par le nouvel horaire : dit, jamais déplacé. */
async function clashes(userId: string, planId: string, l: Live, after: string | null, tz: string) {
  if (!after) return [];
  const { slots, events } = await loadSlots(userId, new Date(l.start), new Date(after));
  const mine = new Set(events.filter((e) => e.planId === planId).map((e) => e.id));
  const hits = slots.filter((s) => !mine.has(s.id) && isImmovable(s) && s.startAt < new Date(after) && s.endAt > new Date(l.start));
  return hits.length ? [`${hits.length > 1 ? 'Des soins, aides ou engagements fixes tombent' : 'Un soin, une aide ou un engagement fixe tombe'} avant ce retour (${hits.map((h) => h.startAt.toLocaleTimeString('fr-FR', { timeZone: tz, hour: '2-digit', minute: '2-digit' })).join(', ')}). L’app n’y touche pas.`] : [];
}

/** Calcule la suite sans rien changer : les propositions attendent un choix. */
export async function proposeNext(userId: string, sessionId: string, body: z.infer<typeof replanSchema>, now = new Date()) {
  const s = await own(userId, sessionId);
  active(s, body.version);
  const l = s.content;
  if (s.step >= l.steps.length) throw new HttpError(409, 'finished', 'Toutes les étapes sont faites');
  const profile = await getFullProfile(userId);
  const { live, ...r } = replan(l, s.step, body, profile, now);
  const planned = new Set((await clashes(userId, s.planId, l, summary(l).home, l.timeZone)));
  for (const p of r.proposals) p.toConfirm.push(...(await clashes(userId, s.planId, p.live, p.home, l.timeZone)).filter((t) => !planned.has(t)));
  // Ce qui est dit indisponible le reste, même si aucune proposition n'est choisie.
  const noted: Live = { ...l, unavailable: live.unavailable, incidents: body.issue === 'elevator' ? live.incidents : l.incidents };
  const pending: Pending = { ...r, version: s.version };
  const saved = await prisma.outingSession.updateMany({ where: { id: s.id, userId, state: 'ACTIVE', version: s.version }, data: { pending: json(pending), content: json(noted) } });
  if (!saved.count) throw new HttpError(409, 'outdated', 'Le déroulé a changé entre-temps : relisez-le');
  const z1 = (x: string | null) => x && isoInZone(x, l.timeZone);
  const b = summary(l);
  return {
    ...r,
    at: z1(r.at),
    version: s.version,
    before: { home: z1(b.home), marginMinutes: b.marginMinutes, costEuros: l.costEuros },
    proposals: r.proposals.map(({ live: _live, ...p }) => ({ ...p, home: z1(p.home), steps: inZone(p.steps, l.timeZone) })),
    contacts: l.contacts,
  };
}

async function replace(s: Session, next: Live, proposalId: string) {
  await prisma.$transaction(async (tx) => {
    // Verrou optimiste : le second appui trouve une version déjà changée.
    const r = await tx.outingSession.updateMany({ where: { id: s.id, state: 'ACTIVE', version: s.version }, data: { content: json(next), pending: Prisma.DbNull, version: { increment: 1 } } });
    if (!r.count) throw new HttpError(409, 'outdated', 'Le déroulé a changé entre-temps : relisez-le');
    await tx.outingRevision.create({ data: { sessionId: s.id, number: s.version, proposalId, content: json(s.content) } });
    // Le planning suit le retour annoncé. Les autres éléments ne bougent pas.
    const events = await tx.calendarEvent.findMany({ where: { planId: s.planId, userId: s.userId }, orderBy: { startAt: 'asc' } });
    const outing = events.find((e) => e.category === 'OUTING');
    const back = events.filter((e) => e.category === 'TRANSPORT').at(-1);
    const { home } = summary(next);
    const leave = new Date(next.leaveVenue);
    if (outing && leave > outing.startAt) await tx.calendarEvent.update({ where: { id: outing.id }, data: { endAt: leave } });
    if (back && back.startAt > (outing?.startAt ?? back.startAt) && home && new Date(home) > leave) await tx.calendarEvent.update({ where: { id: back.id }, data: { startAt: leave, endAt: new Date(home) } });
  });
  return own(s.userId, s.id);
}

export async function applyProposal(userId: string, sessionId: string, body: z.infer<typeof applySchema>, now = new Date()) {
  const s = await own(userId, sessionId);
  if (s.state === 'ACTIVE' && s.version === body.version + 1) {
    // Double appui : la même proposition vient d'être retenue.
    const last = await prisma.outingRevision.findUnique({ where: { sessionId_number: { sessionId: s.id, number: body.version } } });
    if (last?.proposalId === body.proposalId) return s;
  }
  active(s, body.version);
  const p = s.pending?.proposals.find((x: Proposal) => x.id === body.proposalId);
  if (!p) throw new HttpError(409, 'stale_proposal', 'Cette proposition n’est plus à jour : relancez le calcul');
  const gone = stillPossible(p.live, s.step, p.live.unavailable.stops, now);
  if (gone) throw new HttpError(409, 'stale_proposal', `${gone} Relancez le calcul.`);
  return replace(s, p.live, p.id).catch(async (e) => {
    // Deux appuis exactement en même temps : le premier a gagné, le second rend le même résultat.
    const cur = await own(userId, sessionId);
    const last = await prisma.outingRevision.findUnique({ where: { sessionId_number: { sessionId: s.id, number: body.version } } });
    if (cur.version === body.version + 1 && last?.proposalId === body.proposalId) return cur;
    throw e;
  });
}

export async function restoreRevision(userId: string, sessionId: string, body: z.infer<typeof restoreSchema>, now = new Date()) {
  const s = await own(userId, sessionId);
  active(s, body.version);
  const r = await prisma.outingRevision.findUnique({ where: { sessionId_number: { sessionId: s.id, number: body.number } } });
  if (!r) throw notFound('Version');
  const old = r.content as unknown as Live;
  const problem = stillPossible(old, s.step, s.content.unavailable.stops, now);
  if (problem) throw new HttpError(409, 'no_longer_possible', `Ce déroulé ne peut plus être repris. ${problem}`);
  return replace(s, { ...old, unavailable: s.content.unavailable, incidents: s.content.incidents, reason: `Retour à : ${old.reason}` }, `restore-${body.number}`);
}

outingRouter.post('/', ah(async (req, res) => {
  const s = await startSession(uid(req), startSchema.parse(req.body).planId);
  res.status(201).json(await view(s));
}));
outingRouter.get('/current', ah(async (req, res) => {
  const row = await prisma.outingSession.findFirst({ where: { userId: uid(req), state: 'ACTIVE' }, include: { plan: { select: { content: true } } } });
  const s = row && visiblePlan(row.plan) ? row as unknown as Session : null;
  res.json({ session: s && (await view(s)) });
}));
outingRouter.get('/:id', ah(async (req, res) => { res.json(await view(await own(uid(req), id(req)))); }));
outingRouter.put('/:id/step', ah(async (req, res) => {
  const body = stepSchema.parse(req.body);
  const s = await own(uid(req), id(req));
  active(s, body.version);
  if (body.step > s.content.steps.length) throw new HttpError(422, 'no_step', 'Cette étape n’existe pas');
  // Avancer ou revenir en arrière : les propositions calculées pour une autre étape ne valent plus.
  // Arrivée chez soi : l'écart en minutes, seulement si la personne a accepté ce calcul.
  const gap = body.step === s.content.steps.length && s.step < body.step ? await arrivalGap(s.userId, summary(s.content).home, new Date()) : null;
  await prisma.outingSession.updateMany({ where: { id: s.id, version: s.version, state: 'ACTIVE' }, data: { step: body.step, ...(gap == null ? {} : { content: json({ ...s.content, arrivalGapMinutes: gap }) }), ...(body.step === s.step ? {} : { pending: Prisma.DbNull }) } });
  res.json(await view(await own(uid(req), s.id)));
}));
outingRouter.post('/:id/replan', ah(async (req, res) => { res.json(await proposeNext(uid(req), id(req), replanSchema.parse(req.body))); }));
outingRouter.post('/:id/apply', ah(async (req, res) => { res.json(await view(await applyProposal(uid(req), id(req), applySchema.parse(req.body)))); }));
outingRouter.post('/:id/restore', ah(async (req, res) => { res.json(await view(await restoreRevision(uid(req), id(req), restoreSchema.parse(req.body)))); }));
outingRouter.put('/:id/reminders', ah(async (req, res) => {
  const s = await own(uid(req), id(req));
  active(s);
  await prisma.outingSession.updateMany({ where: { id: s.id }, data: { remindersOn: remindersSchema.parse(req.body).on } });
  res.json(await view(await own(uid(req), s.id)));
}));
outingRouter.post('/:id/end', ah(async (req, res) => {
  const s = await own(uid(req), id(req));
  await endSession(prisma, { id: s.id, userId: s.userId });
  res.json(await view(await own(s.userId, s.id)));
}));
