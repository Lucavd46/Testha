import { Router } from 'express';
import { z } from 'zod';
import { EventCategory, HelperRole, RecurrenceFreq, type Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { ah, HttpError, notFound } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { addLocalDays, fromLocalDateStr, LOCAL_DATE_RE, localDateStr, zoned, isValidTimeZone } from '../../lib/tz';
import { getFullProfile } from '../profile/service';
import { assertNeedsConsent } from '../profile/consent';
import { revealsCare } from '../profile/consentText';
import { assertOwnHelper } from '../calendar/routes';
import { ALWAYS_FIXED, overlaps } from '../calendar/conflicts';
import { agendaFor, loadAgendaItems, type AgendaItem } from './agenda';
import { daySummary, remindersFor } from './summary';
import { describeRecurrence, occursOn } from './recurrence';
import { buildIcs, buildItemIcs, IMPORT_CATEGORY, itemUid, parseIcs } from './ics';
import { nextSteps } from '../home/next';
import { createShare, listShares, publicBase, revokeShare } from '../share/service';

/**
 * Freedom Life : organisation quotidienne (routines, aides humaines, contraintes, conflits,
 * rappels, synchronisation, partage sélectif). Toutes les routes sont limitées au compte connecté.
 */
export const lifeRouter = Router();

const time = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'Heure au format HH:MM');
const localDate = z.string().regex(LOCAL_DATE_RE, 'Date au format AAAA-MM-JJ');
const id = z.string().uuid();

export const agendaRangeSchema = z
  .object({ from: z.coerce.date(), to: z.coerce.date() })
  .refine((r) => r.to > r.from, 'Intervalle invalide')
  .refine((r) => r.to.getTime() - r.from.getTime() <= 45 * 86400_000, 'Intervalle limité à 45 jours (vue mensuelle)');

const serializeItem = (i: AgendaItem) => i;

lifeRouter.get(
  '/agenda',
  ah(async (req, res) => {
    const { from, to } = agendaRangeSchema.parse(req.query);
    const a = await agendaFor(uid(req), from, to);
    res.json({ timeZone: a.timeZone, settings: a.settings, items: a.items.map(serializeItem), conflicts: a.conflicts, issues: a.issues, helpers: a.helpers });
  }),
);

lifeRouter.get(
  '/day',
  ah(async (req, res) => {
    const { date } = z.object({ date: localDate.optional() }).parse(req.query);
    res.json(await daySummary(uid(req), date));
  }),
);

export const remindersRangeSchema = z
  .object({ from: z.coerce.date(), to: z.coerce.date() })
  .refine((r) => r.to > r.from && r.to.getTime() - r.from.getTime() <= 14 * 86400_000, 'Intervalle de 14 jours maximum');

lifeRouter.get(
  '/reminders',
  ah(async (req, res) => {
    const { from, to } = remindersRangeSchema.parse(req.query);
    res.json(await remindersFor(uid(req), from, to));
  }),
);

// ── Résolution d'un conflit (choix explicite de l'utilisateur) ──
export const targetSchema = z.discriminatedUnion('type', [
  z.object({ type: z.literal('event'), id }),
  z.object({ type: z.literal('occurrence'), routineId: id, date: localDate }),
]);
export const resolveSchema = z
  .object({ target: targetSchema, startAt: z.coerce.date(), endAt: z.coerce.date() })
  .refine((r) => r.endAt > r.startAt && r.endAt.getTime() - r.startAt.getTime() <= 24 * 3600_000, { message: 'Créneau invalide (24 h maximum)', path: ['endAt'] });

lifeRouter.post(
  '/resolve',
  ah(async (req, res) => {
    const { target, startAt, endAt } = resolveSchema.parse(req.body);
    const userId = uid(req);
    let prepMinutes = 0;
    let selfId: string;
    if (target.type === 'event') {
      const e = await prisma.calendarEvent.findFirst({ where: { id: target.id, userId } });
      if (!e) throw notFound('Événement');
      if (e.isFixed || e.prescribed || ALWAYS_FIXED.includes(e.category)) throw new HttpError(409, 'immovable', 'Cet élément n’est pas déplaçable par l’application');
      prepMinutes = e.prepMinutes;
      selfId = e.id;
    } else {
      const r = await prisma.lifeRoutine.findFirst({ where: { id: target.routineId, userId } });
      if (!r) throw notFound('Routine');
      if (r.isFixed || r.prescribed || ALWAYS_FIXED.includes(r.category)) throw new HttpError(409, 'immovable', 'Cette routine n’est pas déplaçable par l’application');
      if (!occursOn(r, target.date)) throw new HttpError(400, 'no_occurrence', 'Aucune occurrence à cette date');
      prepMinutes = r.prepMinutes;
      selfId = `occ:${r.id}:${target.date}`;
    }
    // Revérification au moment d'appliquer : le créneau a pu être pris depuis la proposition.
    const window = { startAt: new Date(startAt.getTime() - prepMinutes * 60_000), endAt };
    const { items } = await loadAgendaItems(userId, new Date(window.startAt.getTime() - 86400_000), new Date(endAt.getTime() + 86400_000));
    const clash = items.find((i) => i.id !== selfId && i.parentId !== selfId && overlaps(i, window));
    if (clash) throw new HttpError(409, 'slot_conflict', `Ce créneau chevauche « ${clash.title} »`);
    if (target.type === 'event') {
      res.json({ ok: true, event: await prisma.calendarEvent.update({ where: { id: target.id }, data: { startAt, endAt } }) });
    } else {
      const ex = await prisma.routineException.upsert({
        where: { routineId_date: { routineId: target.routineId, date: target.date } },
        create: { routineId: target.routineId, date: target.date, kind: 'MOVE', newStartAt: startAt, newEndAt: endAt },
        update: { kind: 'MOVE', newStartAt: startAt, newEndAt: endAt },
      });
      res.json({ ok: true, exception: ex });
    }
  }),
);

// ── Routines récurrentes ──
const routineBase = z.object({
  title: z.string().trim().min(1).max(120),
  category: z.nativeEnum(EventCategory),
  prescribed: z.boolean().default(false),
  isFixed: z.boolean().default(true),
  freq: z.nativeEnum(RecurrenceFreq),
  interval: z.number().int().min(1).max(12).default(1),
  byWeekday: z.array(z.number().int().min(0).max(6)).max(7).default([]),
  byMonthDay: z.number().int().min(1).max(31).nullable().default(null),
  startTime: time,
  durationMinutes: z.number().int().min(5).max(24 * 60),
  startsOn: localDate,
  endsOn: localDate.nullable().default(null),
  helperId: id.nullable().default(null),
  prepMinutes: z.number().int().min(0).max(240).default(0),
  reminderMinutes: z.array(z.number().int().min(0).max(10080)).max(5).optional(),
  location: z.string().trim().max(200).nullable().default(null),
  notes: z.string().trim().max(2000).nullable().default(null),
});
const routineChecks = <T extends z.ZodType<z.infer<typeof routineBase>>>(s: T) =>
  s
    .refine((r) => r.freq !== 'WEEKLY' || r.byWeekday.length > 0, { message: 'Choisissez au moins un jour', path: ['byWeekday'] })
    .refine((r) => !r.endsOn || r.endsOn >= r.startsOn, { message: 'La fin doit être après le début', path: ['endsOn'] });
export const routineSchema = routineChecks(routineBase);

const routineView = (r: Prisma.LifeRoutineGetPayload<{ include: { exceptions: true; helper: true } }>) => ({
  ...r,
  helperName: r.helper?.name ?? null,
  helper: undefined,
  recurrenceLabel: describeRecurrence(r),
  // Les soins et l'aide humaine restent toujours non déplaçables.
  isFixed: r.isFixed || r.prescribed || ALWAYS_FIXED.includes(r.category),
});

lifeRouter.get(
  '/routines',
  ah(async (req, res) => {
    const rows = await prisma.lifeRoutine.findMany({ where: { userId: uid(req) }, include: { exceptions: { orderBy: { date: 'asc' } }, helper: true }, orderBy: { createdAt: 'asc' } });
    res.json({ items: rows.map(routineView) });
  }),
);

lifeRouter.post(
  '/routines',
  ah(async (req, res) => {
    const userId = uid(req);
    const body = routineSchema.parse(req.body);
    await assertOwnHelper(userId, body.helperId);
    if (revealsCare(body)) await assertNeedsConsent(userId);
    if ((await prisma.lifeRoutine.count({ where: { userId } })) >= 100) throw new HttpError(409, 'too_many_routines', 'Limite de 100 routines atteinte');
    const reminderMinutes = body.reminderMinutes ?? (await getFullProfile(userId)).sensitive.life.defaultReminderMinutes;
    const r = await prisma.lifeRoutine.create({
      data: { ...body, reminderMinutes, userId, isFixed: body.isFixed || body.prescribed || ALWAYS_FIXED.includes(body.category) },
      include: { exceptions: true, helper: true },
    });
    res.status(201).json(routineView(r));
  }),
);

lifeRouter.patch(
  '/routines/:id',
  ah(async (req, res) => {
    const rid = id.parse(req.params.id);
    const userId = uid(req);
    const existing = await prisma.lifeRoutine.findFirst({ where: { id: rid, userId } });
    if (!existing) throw notFound('Routine');
    const { id: _i, userId: _u, createdAt: _c, updatedAt: _up, ...editable } = existing;
    const merged = routineSchema.parse({ ...editable, ...req.body });
    await assertOwnHelper(userId, merged.helperId);
    if (revealsCare(merged)) await assertNeedsConsent(userId);
    const scheduleChanged = ['freq', 'interval', 'startTime', 'durationMinutes', 'startsOn', 'endsOn'].some((k) => JSON.stringify((merged as Record<string, unknown>)[k]) !== JSON.stringify((existing as Record<string, unknown>)[k])) || merged.byWeekday.join() !== existing.byWeekday.join() || merged.byMonthDay !== existing.byMonthDay;
    if (existing.prescribed && (scheduleChanged || !merged.prescribed) && req.query.confirm !== 'prescribed') {
      throw new HttpError(409, 'prescribed_confirmation_required', 'Ce soin est indiqué comme prescrit : confirmez que le changement a été convenu avec les soignants.');
    }
    const r = await prisma.lifeRoutine.update({
      where: { id: rid },
      data: { ...merged, isFixed: merged.isFixed || merged.prescribed || ALWAYS_FIXED.includes(merged.category) },
      include: { exceptions: true, helper: true },
    });
    res.json(routineView(r));
  }),
);

lifeRouter.delete(
  '/routines/:id',
  ah(async (req, res) => {
    const rid = id.parse(req.params.id);
    const userId = uid(req);
    const existing = await prisma.lifeRoutine.findFirst({ where: { id: rid, userId }, select: { prescribed: true } });
    if (!existing) throw notFound('Routine');
    if (existing.prescribed && req.query.confirm !== 'prescribed') throw new HttpError(409, 'prescribed_confirmation_required', 'Ce soin est indiqué comme prescrit : confirmez sa suppression.');
    await prisma.lifeRoutine.deleteMany({ where: { id: rid, userId } });
    res.status(204).end();
  }),
);

export const exceptionSchema = z.discriminatedUnion('kind', [
  z.object({ kind: z.literal('SKIP') }),
  z.object({ kind: z.literal('MOVE'), startAt: z.coerce.date(), endAt: z.coerce.date() }).refine((x) => x.endAt > x.startAt, { message: 'La fin doit être après le début', path: ['endAt'] }),
]);

lifeRouter.put(
  '/routines/:id/exceptions/:date',
  ah(async (req, res) => {
    const rid = id.parse(req.params.id);
    const date = localDate.parse(req.params.date);
    const body = exceptionSchema.parse(req.body);
    const r = await prisma.lifeRoutine.findFirst({ where: { id: rid, userId: uid(req) } });
    if (!r) throw notFound('Routine');
    if (!occursOn(r, date)) throw new HttpError(400, 'no_occurrence', 'Aucune occurrence de cette routine à cette date');
    if (r.prescribed && req.query.confirm !== 'prescribed') throw new HttpError(409, 'prescribed_confirmation_required', 'Ce soin est indiqué comme prescrit : confirmez que l’exception a été convenue avec les soignants.');
    const data = body.kind === 'SKIP' ? { kind: 'SKIP' as const, newStartAt: null, newEndAt: null } : { kind: 'MOVE' as const, newStartAt: body.startAt, newEndAt: body.endAt };
    const ex = await prisma.routineException.upsert({ where: { routineId_date: { routineId: rid, date } }, create: { routineId: rid, date, ...data }, update: data });
    res.json(ex);
  }),
);

lifeRouter.delete(
  '/routines/:id/exceptions/:date',
  ah(async (req, res) => {
    const rid = id.parse(req.params.id);
    const date = localDate.parse(req.params.date);
    const r = await prisma.lifeRoutine.findFirst({ where: { id: rid, userId: uid(req) }, select: { id: true } });
    if (!r) throw notFound('Routine');
    await prisma.routineException.deleteMany({ where: { routineId: rid, date } });
    res.status(204).end();
  }),
);

// ── Aides humaines et accompagnateurs ──
const availabilitySchema = z.object({ weekday: z.number().int().min(0).max(6), startTime: time, endTime: time });
export const helperSchema = z.object({
  name: z.string().trim().min(1).max(80),
  role: z.nativeEnum(HelperRole),
  phone: z.string().trim().max(30).nullable().default(null),
  notes: z.string().trim().max(1000).nullable().default(null),
  availabilities: z.array(availabilitySchema).max(42).default([]),
});
export const absenceSchema = z
  .object({ startAt: z.coerce.date(), endAt: z.coerce.date(), note: z.string().trim().max(200).nullable().optional() })
  .refine((a) => a.endAt > a.startAt, { message: 'La fin doit être après le début', path: ['endAt'] })
  .refine((a) => a.endAt.getTime() - a.startAt.getTime() <= 366 * 86400_000, { message: 'Absence limitée à un an', path: ['endAt'] });

const helperInclude = { availabilities: { orderBy: [{ weekday: 'asc' as const }, { startTime: 'asc' as const }] }, absences: { orderBy: { startAt: 'asc' as const } } };

lifeRouter.get(
  '/helpers',
  ah(async (req, res) => {
    res.json({ items: await prisma.helper.findMany({ where: { userId: uid(req) }, include: helperInclude, orderBy: { createdAt: 'asc' } }) });
  }),
);

lifeRouter.post(
  '/helpers',
  ah(async (req, res) => {
    const userId = uid(req);
    const { availabilities, ...body } = helperSchema.parse(req.body);
    await assertNeedsConsent(userId);
    if ((await prisma.helper.count({ where: { userId } })) >= 30) throw new HttpError(409, 'too_many_helpers', 'Limite de 30 personnes atteinte');
    const h = await prisma.helper.create({ data: { ...body, userId, availabilities: { create: availabilities } }, include: helperInclude });
    res.status(201).json(h);
  }),
);

lifeRouter.patch(
  '/helpers/:id',
  ah(async (req, res) => {
    const hid = id.parse(req.params.id);
    const userId = uid(req);
    const existing = await prisma.helper.findFirst({ where: { id: hid, userId }, include: { availabilities: true } });
    if (!existing) throw notFound('Personne');
    await assertNeedsConsent(userId);
    const { availabilities, ...body } = helperSchema.parse({
      name: existing.name,
      role: existing.role,
      phone: existing.phone,
      notes: existing.notes,
      availabilities: existing.availabilities.map((a) => ({ weekday: a.weekday, startTime: a.startTime, endTime: a.endTime })),
      ...req.body,
    });
    const h = await prisma.$transaction(async (tx) => {
      await tx.helperAvailability.deleteMany({ where: { helperId: hid } });
      if (availabilities.length) await tx.helperAvailability.createMany({ data: availabilities.map((a) => ({ ...a, helperId: hid })) });
      return tx.helper.update({ where: { id: hid }, data: body, include: helperInclude });
    });
    res.json(h);
  }),
);

lifeRouter.delete(
  '/helpers/:id',
  ah(async (req, res) => {
    const r = await prisma.helper.deleteMany({ where: { id: id.parse(req.params.id), userId: uid(req) } });
    if (!r.count) throw notFound('Personne');
    res.status(204).end();
  }),
);

lifeRouter.post(
  '/helpers/:id/absences',
  ah(async (req, res) => {
    const hid = id.parse(req.params.id);
    const body = absenceSchema.parse(req.body);
    const h = await prisma.helper.findFirst({ where: { id: hid, userId: uid(req) }, select: { id: true } });
    if (!h) throw notFound('Personne');
    await assertNeedsConsent(uid(req));
    res.status(201).json(await prisma.helperAbsence.create({ data: { helperId: hid, startAt: body.startAt, endAt: body.endAt, note: body.note ?? null } }));
  }),
);

lifeRouter.delete(
  '/helpers/:id/absences/:absenceId',
  ah(async (req, res) => {
    const hid = id.parse(req.params.id);
    const aid = id.parse(req.params.absenceId);
    const h = await prisma.helper.findFirst({ where: { id: hid, userId: uid(req) }, select: { id: true } });
    if (!h) throw notFound('Personne');
    const r = await prisma.helperAbsence.deleteMany({ where: { id: aid, helperId: hid } });
    if (!r.count) throw notFound('Absence');
    res.status(204).end();
  }),
);

// ── Synchronisation iCalendar ──
const SHAREABLE = [...Object.values(EventCategory)] as [EventCategory, ...EventCategory[]];
export const exportQuerySchema = z.object({
  from: z.coerce.date().optional(),
  days: z.coerce.number().int().min(1).max(62).default(31),
  detail: z.enum(['busy', 'titles']).default('titles'),
});

lifeRouter.get(
  '/export.ics',
  ah(async (req, res) => {
    const q = exportQuerySchema.parse(req.query);
    const from = q.from ?? new Date();
    const { items } = await loadAgendaItems(uid(req), from, new Date(from.getTime() + q.days * 86400_000));
    res.setHeader('Content-Type', 'text/calendar; charset=utf-8');
    res.setHeader('Content-Disposition', 'attachment; filename="unlimited-planning.ics"');
    res.setHeader('Cache-Control', 'no-store');
    res.send(buildIcs(items, { name: 'UNLIMITED — mon planning', detail: q.detail, includeLocation: q.detail === 'titles' }));
  }),
);

/** Prochaines étapes pour le widget d'écran d'accueil : le téléphone les garde et choisit celle à montrer, même sans réseau. */
lifeRouter.get('/next-steps', ah(async (req, res) => void res.set('Cache-Control', 'no-store').json(await nextSteps(uid(req)))));

export const itemExportSchema = z.object({
  id: z.string().min(1).max(200),
  /** Début lu par la personne : s'il a changé entre-temps, elle doit relire avant d'exporter. */
  startAt: z.coerce.date(),
  detail: z.enum(['busy', 'title', 'place']),
  title: z.string().trim().min(1).max(120).nullable().default(null),
}).strict();
/** Un élément choisi, avec le texte exact qui en sortira. Ni note, ni aide, ni besoin. Aucun accès à l'agenda du téléphone. */
lifeRouter.post(
  '/export/item',
  ah(async (req, res) => {
    const b = itemExportSchema.parse(req.body);
    const { items, profile } = await loadAgendaItems(uid(req), new Date(b.startAt.getTime() - 86400_000), new Date(b.startAt.getTime() + 86400_000));
    const i = items.find((x) => x.id === b.id && x.kind !== 'prep');
    if (!i || +i.startAt !== +b.startAt) throw new HttpError(409, 'item_changed', 'Cet élément a changé ou n’existe plus : relisez votre planning.');
    const title = b.detail === 'busy' ? 'Occupé' : (b.title ?? (revealsCare(i) ? 'Rendez-vous' : i.title));
    const location = b.detail === 'place' ? i.location : null;
    // Un soin ou une aide sort sous un nom neutre, sauf si la personne écrit elle-même un titre.
    res.set('Cache-Control', 'no-store').json({ title, neutral: b.detail !== 'busy' && !b.title && revealsCare(i), location, startAt: i.startAt, endAt: i.endAt, timeZone: profile.timeZone, uid: itemUid(i.id), ics: buildItemIcs({ id: i.id, title, location, startAt: i.startAt, endAt: i.endAt }) });
  }),
);

export const importSchema = z.object({ ics: z.string().min(10).max(500_000), dryRun: z.boolean().default(true) });

lifeRouter.post(
  '/import/ics',
  ah(async (req, res) => {
    const { ics, dryRun } = importSchema.parse(req.body);
    if (!/BEGIN:VCALENDAR/.test(ics)) throw new HttpError(400, 'invalid_ics', 'Ce fichier n’est pas un calendrier iCalendar (.ics)');
    const userId = uid(req);
    const profile = await getFullProfile(userId);
    const tz = profile.timeZone;
    const toInstant = (n: Date, tzid?: string) => zoned(n.getUTCFullYear(), n.getUTCMonth() + 1, n.getUTCDate(), n.getUTCHours(), n.getUTCMinutes(), tzid && isValidTimeZone(tzid) ? tzid : tz);
    const parsed = parseIcs(ics, toInstant);
    const uids = parsed.events.map((e) => e.uid).filter((u): u is string => !!u);
    const existing = new Set((await prisma.calendarEvent.findMany({ where: { userId, externalUid: { in: uids } }, select: { externalUid: true } })).map((e) => e.externalUid));
    const fresh = parsed.events.filter((e) => !e.uid || !existing.has(e.uid)).slice(0, 500);
    if (!dryRun && fresh.length) {
      await prisma.calendarEvent.createMany({
        data: fresh.map((e) => ({ userId, title: e.title, category: IMPORT_CATEGORY, startAt: e.startAt, endAt: e.endAt, location: e.location, source: 'ics_import', externalUid: e.uid, reminderMinutes: [] })),
      });
    }
    res.json({
      dryRun,
      toImport: fresh.length,
      alreadyImported: parsed.events.length - fresh.length,
      skippedRecurring: parsed.recurring,
      invalid: parsed.invalid,
      preview: fresh.slice(0, 20).map((e) => ({ title: e.title, startAt: e.startAt, endAt: e.endAt, allDay: e.allDay })),
    });
  }),
);

// ── Partage sélectif du planning et abonnement iCalendar ──
export const scheduleShareSchema = z.discriminatedUnion('kind', [
  z.object({
    kind: z.literal('SCHEDULE'),
    label: z.string().trim().max(60).nullable().optional(),
    categories: z.array(z.enum(SHAREABLE)).min(1),
    detail: z.enum(['busy', 'titles']).default('busy'),
    includeLocation: z.boolean().default(false),
    days: z.number().int().min(1).max(31).default(7),
    expiresInHours: z.number().int().min(1).max(30 * 24).default(72),
  }),
  z.object({
    kind: z.literal('ICS_FEED'),
    label: z.string().trim().max(60).nullable().optional(),
    categories: z.array(z.enum(SHAREABLE)).min(1),
    detail: z.enum(['busy', 'titles']).default('busy'),
    expiresInDays: z.number().int().min(1).max(365).default(90),
  }),
]);

lifeRouter.get(
  '/shares',
  ah(async (req, res) => {
    res.json({ items: await listShares(uid(req), ['SCHEDULE', 'ICS_FEED']) });
  }),
);

lifeRouter.post(
  '/shares',
  ah(async (req, res) => {
    const body = scheduleShareSchema.parse(req.body);
    const userId = uid(req);
    const expiresAt = new Date(Date.now() + (body.kind === 'SCHEDULE' ? body.expiresInHours * 3600_000 : body.expiresInDays * 86400_000));
    const scope = body.kind === 'SCHEDULE'
      ? { categories: body.categories, detail: body.detail, includeLocation: body.detail === 'titles' && body.includeLocation, days: body.days }
      : { categories: body.categories, detail: body.detail, days: 62 };
    const { share, token } = await createShare(userId, body.kind, { scope, expiresAt, label: body.label });
    const base = publicBase(req);
    const url = body.kind === 'SCHEDULE' ? `${base}/s/${token}` : `${base}/api/v1/public/ics/${token}.ics`;
    res.status(201).json({ id: share.id, kind: share.kind, url, expiresAt, scope, note: 'Ce lien n’est affiché qu’une fois. Toute personne qui le possède peut voir ce que vous avez choisi jusqu’à son expiration ou sa révocation.' });
  }),
);

lifeRouter.delete(
  '/shares/:id',
  ah(async (req, res) => {
    await revokeShare(uid(req), id.parse(req.params.id), ['SCHEDULE', 'ICS_FEED']);
    res.status(204).end();
  }),
);

/** Vue filtrée d'un planning partagé : seulement les catégories choisies, jamais les notes ni les aides. */
export async function sharedScheduleView(userId: string, scope: { categories: string[]; detail: 'busy' | 'titles'; includeLocation?: boolean; days: number }, now = new Date()) {
  const profile = await getFullProfile(userId);
  const tz = profile.timeZone;
  const from = fromLocalDateStr(localDateStr(now, tz), tz);
  const to = addLocalDays(from, scope.days, tz);
  const { items } = await loadAgendaItems(userId, from, to, profile);
  const cats = new Set(scope.categories);
  const shown = items.filter((i) => i.kind !== 'prep' && cats.has(i.category as string));
  return {
    timeZone: tz,
    from,
    to,
    items: shown.map((i) => ({
      startAt: i.startAt,
      endAt: i.endAt,
      title: scope.detail === 'titles' ? i.title : 'Occupé',
      ...(scope.detail === 'titles' ? { category: i.category } : {}),
      ...(scope.detail === 'titles' && scope.includeLocation && i.location ? { location: i.location } : {}),
    })),
    rawItems: shown,
  };
}
