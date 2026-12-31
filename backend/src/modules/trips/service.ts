import { randomUUID } from 'node:crypto';
import type { Prisma, Trip } from '@prisma/client';
import { z } from 'zod';
import { prisma, type Tx } from '../../lib/prisma';
import { HttpError, notFound } from '../../lib/errors';
import { daysBetween, fmtDayFr, fromLocalDateStr, isoInZone, LOCAL_DATE_RE, localDateStr, fmtHm } from '../../lib/tz';
import { isImmovable } from '../calendar/conflicts';
import { loadSlots } from '../calendar/routes';
import { journeyOptions } from '../move/service';
import { earliestArrival, OutOfValidityError, snapshotAt } from '../move/transit';
import type { PlanContent } from '../planner/engine';
import { assertNeedsConsent } from '../profile/consent';
import { forTrip } from '../lodgings/service';
import { getFullProfile, type FullProfile } from '../profile/service';
import { evaluate, hopsOf, keysUntil, nextDay, pretty, span, type Hop, type Issue, type Item, type Link, type Stay, type TripContent } from './calc';

/** Voyages : un changement est toujours montré avant d'être gardé, et rien n'est réservé, échangé ni envoyé. */
const json = (v: unknown) => v as Prisma.InputJsonValue;
const MAX_TRIPS = 20;
const MAX_ITEMS = 60;
const MAX_DAYS = 21;

// ── Schémas ──
const day = z.string().regex(LOCAL_DATE_RE, 'Date au format AAAA-MM-JJ');
const hm = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'Heure au format HH:MM');
const text = (max: number) => z.string().trim().max(max).nullable().default(null).transform((t) => t || null);
const name = z.string().trim().min(1).max(120);
const base = {
  date: day,
  title: name,
  address: text(200),
  lat: z.number().min(-90).max(90).nullable().default(null),
  lon: z.number().min(-180).max(180).nullable().default(null),
  contact: z.object({ name, phone: z.string().trim().regex(/^[+\d][\d .()-]{4,24}$/, 'Numéro non compris').nullable().default(null) }).strict().nullable().default(null),
  note: text(500),
  travelMinutes: z.number().int().min(0).max(24 * 60).nullable().default(null),
  fixed: z.boolean().default(false),
  /** `keepRef` : la référence déjà gardée ne change pas ; elle n'est jamais renvoyée en clair par la fiche. */
  booking: z.object({ state: z.enum(['booked', 'to_book']), ref: text(60), keepRef: z.boolean().default(false) }).strict().nullable().default(null),
};
export const itemSchema = z.discriminatedUnion('kind', [
  z.object({ kind: z.literal('leg'), ...base, direction: z.enum(['out', 'back', 'local']), from: name, to: name, mode: z.enum(['TRAIN', 'COACH', 'PLANE', 'CAR', 'TAXI', 'OTHER']), start: hm, endDate: day, end: hm }).strict(),
  z.object({ kind: z.literal('stay'), ...base, start: hm.default('15:00'), until: hm.nullable().default(null), endDate: day, end: hm.default('11:00') }).strict(),
  z.object({ kind: z.literal('activity'), ...base, start: hm, end: hm, placeId: z.string().uuid().nullable().default(null), planId: z.string().uuid().nullable().default(null) }).strict(),
  z.object({ kind: z.literal('assist'), ...base, start: hm, end: hm, who: text(120) }).strict(),
]);
type ItemInput = z.infer<typeof itemSchema>;
export const tripSchema = z.object({ clientId: z.string().uuid(), title: name, startsOn: day, endsOn: day, planId: z.string().uuid().nullable().default(null) }).strict()
  .refine((t) => t.endsOn >= t.startsOn, { message: 'Le retour doit être après le départ', path: ['endsOn'] })
  .refine((t) => t.endsOn < nextDay(t.startsOn, MAX_DAYS), { message: `Au plus ${MAX_DAYS} jours`, path: ['endsOn'] });
export const opSchema = z.discriminatedUnion('op', [
  z.object({ op: z.literal('add'), item: itemSchema }).strict(),
  z.object({ op: z.literal('addPlan'), planId: z.string().uuid() }).strict(),
  z.object({ op: z.literal('edit'), id: z.string().uuid(), item: itemSchema }).strict(),
  z.object({ op: z.literal('remove'), id: z.string().uuid() }).strict(),
  z.object({ op: z.literal('move'), id: z.string().uuid(), date: day }).strict(),
  z.object({ op: z.literal('duplicateDay'), from: day, to: day }).strict(),
  z.object({ op: z.literal('settings'), title: name.optional(), startsOn: day.optional(), endsOn: day.optional(), homeMinutes: z.number().int().min(0).max(24 * 60).nullable().optional(), marginMinutes: z.number().int().min(0).max(180).optional(), inCalendar: z.boolean().optional() }).strict(),
]);
export type Op = z.infer<typeof opSchema>;
export const changeSchema = z.object({ version: z.number().int().positive(), change: opSchema, apply: z.boolean().default(false), acknowledge: z.boolean().default(false) }).strict();

// ── Lecture ──
export async function ownTrip(userId: string, id: string) {
  const t = await prisma.trip.findFirst({ where: { id, userId }, include: { documents: { select: { id: true, itemId: true, name: true, mime: true, size: true, createdAt: true }, orderBy: { createdAt: 'asc' } } } });
  if (!t) throw notFound('Voyage');
  return t;
}
const contentOf = (t: Pick<Trip, 'content'>) => t.content as unknown as TripContent;
const masked = (ref: string | null) => (ref ? `•••• ${ref.length > 4 ? ref.slice(-2) : ''}`.trim() : null);
const eventUid = (tripId: string, itemId = '') => `trip:${tripId}:${itemId}`;

async function busy(userId: string, tripId: string | null, c: TripContent, tz: string) {
  const { slots, events } = await loadSlots(userId, fromLocalDateStr(c.startsOn, tz), fromLocalDateStr(nextDay(c.endsOn), tz));
  const mine = new Set(events.filter((e) => tripId && e.externalUid?.startsWith(eventUid(tripId))).map((e) => e.id));
  return slots.filter((s) => !mine.has(s.id) && (isImmovable(s) || !s.virtual));
}
/** `full` : dossier demandé par la personne, avec ses références ; sinon elles sont masquées. */
export async function view(userId: string, t: Trip & { documents?: object[] }, profile: FullProfile, full = false) {
  const tz = profile.timeZone;
  const c = contentOf(t);
  const r = evaluate(c, tz, await busy(userId, t.id, c, tz));
  const z = (x: string | null) => x && isoInZone(x, tz);
  return {
    id: t.id, title: t.title, version: t.version, updatedAt: t.updatedAt, timeZone: tz,
    startsOn: c.startsOn, endsOn: c.endsOn, homeMinutes: c.homeMinutes, marginMinutes: c.marginMinutes, inCalendar: c.inCalendar,
    items: c.items.map((i) => ({ ...i, booking: i.booking && { state: i.booking.state, original: i.booking.original ?? null, hasRef: !!i.booking.ref, refMasked: masked(i.booking.ref), ...(full ? { ref: i.booking.ref } : {}) } })),
    days: r.days.map((d) => ({ ...d, steps: d.steps.map((s) => ({ ...s, startAt: z(s.startAt), endAt: z(s.endAt) })) })),
    issues: r.issues, leaveHome: z(r.leaveHome), home: z(r.home),
    documents: t.documents ?? [],
    rooms: await forTrip(userId, t.id, profile),
  };
}
export async function listTrips(userId: string) {
  const rows = await prisma.trip.findMany({ where: { userId }, orderBy: { createdAt: 'desc' } });
  return rows.map((t) => ({ id: t.id, title: t.title, startsOn: contentOf(t).startsOn, endsOn: contentOf(t).endsOn })).sort((a, b) => b.startsOn.localeCompare(a.startsOn));
}

// ── Trajets entre étapes : seuls ceux qui ont changé sont recalculés ──
export function published(h: Hop, profile: FullProfile): Pick<Link, 'minutes' | 'basis' | 'text'> {
  if (h.said != null) return { minutes: h.said, basis: 'declared', text: null };
  const none = { minutes: null, basis: 'unknown' as const, text: null };
  const f = h.from, t = h.to;
  // La position d'un trajet est celle de son arrivée : on ne sait pas d'où il part.
  if (!f || t.kind === 'leg' || f.lat == null || f.lon == null || t.lat == null || t.lon == null) return none;
  const a = snapshotAt({ lat: f.lat, lon: f.lon }), b = snapshotAt({ lat: t.lat, lon: t.lon });
  if (!a || a !== b) return none;
  const o = journeyOptions(profile);
  try {
    const j = earliestArrival(a, { lat: f.lat, lon: f.lon, label: f.title }, { lat: t.lat, lon: t.lon, label: t.title }, h.leaveAt, { ...o, boardingBufferS: o.transferBufferS });
    if (!j) return none;
    const minutes = Math.ceil((+new Date(j.arrival) - +h.leaveAt) / 60_000);
    return minutes > 180 ? none : { minutes, basis: 'published', text: `Horaires publiés du réseau ${a.network.short}, attente comprise. Accessibilité du trajet à vérifier.` };
  } catch (e) {
    if (e instanceof OutOfValidityError) return none;
    throw e;
  }
}
export function relink(c: TripContent, tz: string, find: (h: Hop) => Pick<Link, 'minutes' | 'basis' | 'text'>, now = new Date()) {
  const old = new Map(c.links.map((l) => [l.id, l]));
  const touched: string[] = [];
  const links = hopsOf(c, tz).map((h): Link => {
    const was = old.get(h.id);
    if (was?.key === h.key) return was;
    touched.push(h.id);
    return { id: h.id, key: h.key, ...find(h), at: now.toISOString() };
  });
  return { content: { ...c, links }, touched, kept: links.length - touched.length };
}

// ── Création ──
export async function createTrip(userId: string, b: z.infer<typeof tripSchema>, profile: FullProfile) {
  const same = await prisma.trip.findUnique({ where: { userId_clientId: { userId, clientId: b.clientId } } });
  if (same) return same;
  if ((await prisma.trip.count({ where: { userId } })) >= MAX_TRIPS) throw new HttpError(409, 'too_many', 'Supprimez un ancien voyage avant d’en ajouter');
  let c: TripContent = { startsOn: b.startsOn, endsOn: b.endsOn, homeMinutes: null, marginMinutes: 15, inCalendar: false, items: [], links: [] };
  if (b.planId) c = { ...c, items: [await fromPlan(userId, b.planId, profile.timeZone, c)] };
  const { content } = relink(c, profile.timeZone, (h) => published(h, profile));
  try {
    return await prisma.trip.create({ data: { userId, clientId: b.clientId, title: b.title, content: json(content) } });
  } catch (e) {
    if ((e as { code?: string }).code !== 'P2002') throw e;
    return prisma.trip.findUniqueOrThrow({ where: { userId_clientId: { userId, clientId: b.clientId } } });
  }
}
/** Plan existant : un hôtel devient une nuit, une sortie devient une activité. Le plan d'origine ne change pas. */
async function fromPlan(userId: string, planId: string, tz: string, c: TripContent): Promise<Item> {
  const plan = await prisma.plan.findFirst({ where: { id: planId, userId } });
  if (!plan || plan.status === 'CANCELLED') throw notFound('Plan');
  const p = plan.content as unknown as PlanContent;
  if (!p.place || !p.window) throw new HttpError(422, 'plan_blocked', 'Ce plan n’a pas encore de lieu');
  const place = p.place.virtualVenue ? null : await prisma.place.findUnique({ where: { id: p.place.placeId }, select: { address: true, latitude: true, longitude: true, phone: true, category: true } });
  const start = new Date(p.window.start), end = new Date(p.window.end);
  const date = localDateStr(start, tz);
  const common = { id: randomUUID(), date, title: p.place.event?.title ?? p.place.name, address: place?.address ?? null, lat: place?.latitude ?? null, lon: place?.longitude ?? null, contact: place?.phone ? { name: p.place.name, phone: place.phone } : null, note: null, travelMinutes: null, fixed: !!p.place.event, booking: null };
  if (p.intent.nights) return { ...common, kind: 'stay', start: fmtHm(start, tz), until: null, endDate: localDateStr(end, tz), end: fmtHm(end, tz) };
  if (date < c.startsOn || date > c.endsOn) throw new HttpError(422, 'out_of_trip', `Ce plan est ${fmtDayFr(start, tz)}, en dehors du voyage`);
  return { ...common, kind: 'activity', start: fmtHm(start, tz), end: fmtHm(end, tz), placeId: place ? p.place.placeId : null, planId };
}

// ── Changements ──
function check(i: Item | ItemInput, c: TripContent, tz: string) {
  if (i.date < c.startsOn || i.date > c.endsOn) throw new HttpError(422, 'out_of_trip', 'Ce jour est en dehors du voyage. Changez d’abord les dates du voyage.');
  const s = span({ ...i, id: '' } as Item, tz);
  if (i.kind === 'stay' && i.endDate <= i.date) throw new HttpError(422, 'bad_dates', 'Un hébergement compte au moins une nuit');
  if (s.end <= s.start) throw new HttpError(422, 'bad_dates', 'La fin doit être après le début');
  if ('endDate' in i && i.endDate > nextDay(c.endsOn, 1)) throw new HttpError(422, 'out_of_trip', 'La fin est en dehors du voyage. Changez d’abord les dates du voyage.');
}
const timesOf = (i: Item) => ({ date: i.date, start: i.start, endDate: 'endDate' in i ? i.endDate : i.date, end: i.end });
/** Une réservation garde les heures de son billet quand le plan s'en écarte ; revenir aux mêmes heures efface l'écart. */
function keepTicket(before: Item, after: Item): Item {
  const b = after.booking;
  if (!b || b.state !== 'booked' || before.booking?.state !== 'booked') return after;
  const original = before.booking.original ?? timesOf(before);
  return { ...after, booking: { ...b, original: JSON.stringify(original) === JSON.stringify(timesOf(after)) ? null : original } };
}
const toItem = (id: string, i: ItemInput, old?: Item): Item => ({ ...i, id, booking: i.booking && { state: i.booking.state, ref: i.booking.keepRef ? (old?.booking?.ref ?? null) : i.booking.ref } }) as Item;

export async function applyOp(userId: string, title: string, c: TripContent, op: Op, tz: string): Promise<{ title: string; content: TripContent; notes: string[] }> {
  const notes: string[] = [];
  const find = (id: string) => {
    const i = c.items.find((x) => x.id === id);
    if (!i) throw new HttpError(409, 'item_gone', 'Cette étape n’existe plus : rechargez le voyage');
    return i;
  };
  const swap = (i: Item) => c.items.map((x) => (x.id === i.id ? i : x));
  const same = (items: Item[]) => {
    if (items.length > MAX_ITEMS) throw new HttpError(409, 'too_many', `Au plus ${MAX_ITEMS} étapes par voyage`);
    return { title, content: { ...c, items }, notes };
  };
  switch (op.op) {
    case 'add': {
      if (op.item.kind === 'assist') await assertNeedsConsent(userId);
      check(op.item, c, tz);
      return same([...c.items, toItem(randomUUID(), op.item)]);
    }
    case 'addPlan': {
      if (c.items.some((i) => i.kind === 'activity' && i.planId === op.planId)) throw new HttpError(409, 'already_there', 'Ce plan est déjà dans le voyage');
      const i = await fromPlan(userId, op.planId, tz, c);
      check(i, c, tz);
      notes.push('Le plan d’origine ne change pas. S’il change, l’étape du voyage est à corriger.');
      return same([...c.items, i]);
    }
    case 'edit': {
      const old = find(op.id);
      if (old.kind !== op.item.kind) throw new HttpError(422, 'kind_changed', 'Le type d’une étape ne change pas : ajoutez-en une autre');
      if (old.fixed && op.item.fixed && old.date !== op.item.date) throw new HttpError(409, 'fixed', 'Cette étape est fixe : libérez-la avant de la changer de jour');
      check(op.item, c, tz);
      const next = keepTicket(old, toItem(op.id, op.item, old));
      if (next.booking?.original && !old.booking?.original) notes.push('Votre billet n’est ni échangé ni annulé : ses heures d’origine restent notées.');
      return same(swap(next));
    }
    case 'remove': {
      const old = find(op.id);
      if (old.booking?.state === 'booked') notes.push('La réservation elle-même n’est pas annulée : contactez l’organisme si besoin.');
      return same(c.items.filter((x) => x.id !== op.id));
    }
    case 'move': {
      const old = find(op.id);
      if (old.kind === 'stay') throw new HttpError(422, 'stay_dates', 'Changez les dates d’un hébergement depuis sa fiche');
      if (old.fixed) throw new HttpError(409, 'fixed', 'Cette étape est fixe : libérez-la avant de la changer de jour');
      const shift = old.kind === 'leg' ? { endDate: nextDay(op.date, daysBetween(old.date, old.endDate)) } : {};
      const next = keepTicket(old, { ...old, ...shift, date: op.date } as Item);
      check(next, c, tz);
      if (next.booking?.original) notes.push('Votre billet n’est ni échangé ni annulé : ses heures d’origine restent notées.');
      return same(swap(next));
    }
    case 'duplicateDay': {
      const from = c.items.filter((i) => i.date === op.from && (i.kind === 'activity' || i.kind === 'assist'));
      if (!from.length) throw new HttpError(422, 'empty_day', 'Aucune activité à copier ce jour-là');
      if (op.from === op.to) throw new HttpError(422, 'same_day', 'Choisissez un autre jour');
      const copies = from.map((i) => ({ ...i, id: randomUUID(), date: op.to, fixed: false, booking: null, ...(i.kind === 'activity' ? { planId: null } : {}) }) as Item);
      copies.forEach((i) => check(i, c, tz));
      notes.push('Copiés : les activités et les aides, avec leurs heures. Pas copiés : les trajets, les nuits, les réservations et les billets.');
      return same([...c.items, ...copies]);
    }
    case 'settings': {
      const next = { ...c, startsOn: op.startsOn ?? c.startsOn, endsOn: op.endsOn ?? c.endsOn, homeMinutes: op.homeMinutes === undefined ? c.homeMinutes : op.homeMinutes, marginMinutes: op.marginMinutes ?? c.marginMinutes, inCalendar: op.inCalendar ?? c.inCalendar };
      if (next.endsOn < next.startsOn || next.endsOn >= nextDay(next.startsOn, MAX_DAYS)) throw new HttpError(422, 'bad_dates', `Le voyage doit durer de 1 à ${MAX_DAYS} jours`);
      const out = next.items.find((i) => i.date < next.startsOn || i.date > next.endsOn);
      if (out) throw new HttpError(422, 'items_outside', `« ${out.title} » serait en dehors du voyage : déplacez ou retirez d’abord cette étape`);
      return { title: op.title ?? title, content: next, notes };
    }
  }
}

/** Aperçu, puis enregistrement seulement si la personne l'a demandé et a vu les nouveaux blocages. */
export async function changeTrip(userId: string, id: string, b: z.infer<typeof changeSchema>) {
  const [trip, profile] = await Promise.all([ownTrip(userId, id), getFullProfile(userId)]);
  if (trip.version !== b.version) throw new HttpError(409, 'trip_changed', 'Ce voyage a changé entre-temps : rechargez-le');
  const tz = profile.timeZone;
  const before = contentOf(trip);
  const { title, content, notes } = await applyOp(userId, trip.title, before, b.change, tz);
  const r = relink(content, tz, (h) => published(h, profile));
  const taken = await busy(userId, id, r.content, tz);
  const was = evaluate(before, tz, taken).issues, is = evaluate(r.content, tz, taken).issues;
  const ids = (l: Issue[]) => new Set(l.map((i) => i.id));
  const [a, z] = [ids(was), ids(is)];
  const diff = { added: is.filter((i) => !a.has(i.id)), solved: was.filter((i) => !z.has(i.id)), recalculated: r.touched.length, kept: r.kept, notes };
  if (b.apply) {
    const bad = diff.added.filter((i) => i.level === 'blocking');
    if (bad.length && !b.acknowledge) throw new HttpError(409, 'conflicts', 'Ce changement crée un problème : relisez-le avant de l’enregistrer', { issues: bad.map((i) => i.text) });
    await prisma.$transaction(async (tx) => {
      const done = await tx.trip.updateMany({ where: { id, userId, version: b.version }, data: { title, content: json(r.content), version: { increment: 1 } } });
      if (!done.count) throw new HttpError(409, 'trip_changed', 'Ce voyage a changé entre-temps : rechargez-le');
      // Un billet suit son étape ; sans étape, il reste dans le dossier.
      if (b.change.op === 'remove') await tx.tripDocument.updateMany({ where: { tripId: id, itemId: b.change.id }, data: { itemId: null } });
      if (b.change.op === 'remove') await tx.lodging.updateMany({ where: { userId, itemId: b.change.id }, data: { tripId: null, itemId: null } });
      await syncCalendar(tx, userId, id, r.content, tz);
    });
  }
  const shown = b.apply ? await ownTrip(userId, id) : { ...trip, title, content: json(r.content) as Trip['content'] };
  return { applied: b.apply, trip: await view(userId, shown, profile), change: diff };
}

/** Étapes dans le planning, si la personne l'a choisi. Les autres éléments du planning ne sont jamais touchés. */
async function syncCalendar(tx: Tx, userId: string, tripId: string, c: TripContent, tz: string) {
  await tx.calendarEvent.deleteMany({ where: { userId, externalUid: { startsWith: eventUid(tripId) } } });
  if (!c.inCalendar) return;
  await tx.calendarEvent.createMany({ data: c.items.filter((i) => i.kind !== 'stay').map((i) => ({ userId, title: i.title, category: 'OUTING' as const, startAt: span(i, tz).start, endAt: span(i, tz).end, location: i.address ?? null, isFixed: i.fixed || i.booking?.state === 'booked', source: 'trip', externalUid: eventUid(tripId, i.id) })) });
}
export async function deleteTrip(userId: string, id: string) {
  await ownTrip(userId, id);
  await prisma.$transaction([prisma.calendarEvent.deleteMany({ where: { userId, externalUid: { startsWith: eventUid(id) } } }), prisma.lodging.updateMany({ where: { userId, tripId: id }, data: { tripId: null, itemId: null } }), prisma.trip.deleteMany({ where: { id, userId } })]);
}

// ── Arrivée tardive ──
/** Brouillon à relire : aucun nom, aucune référence, aucun besoin n'y est mis d'office. Rien n'est envoyé. */
export async function lateArrival(userId: string, id: string, itemId: string) {
  const [trip, profile] = await Promise.all([ownTrip(userId, id), getFullProfile(userId)]);
  const tz = profile.timeZone, c = contentOf(trip);
  const stay = c.items.find((i): i is Stay => i.id === itemId && i.kind === 'stay');
  if (!stay) throw notFound('Hébergement');
  const step = evaluate(c, tz).days.flatMap((d) => d.steps).find((s) => s.kind === 'check_in' && s.itemId === itemId);
  const until = keysUntil(stay, stay.date, tz);
  const arrive = step?.startAt ? new Date(step.startAt) : null;
  const night = fmtDayFr(fromLocalDateStr(stay.date, tz), tz);
  const body = [
    'Bonjour,',
    `J’ai réservé une chambre chez vous pour la nuit du ${night}.`,
    arrive ? `Je prévois maintenant d’arriver vers ${pretty(arrive, tz)}${until ? `, après l’heure limite de ${pretty(until, tz)}` : ''}.` : 'Je risque d’arriver plus tard que prévu. Je vous préciserai l’heure.',
    'Est-il possible de récupérer la clé à cette heure ? Si oui, comment faire, et y a-t-il un supplément ?',
    'Merci de me répondre par écrit.',
  ].join('\n');
  return { text: body, contact: stay.contact ?? null, arriveAt: arrive && isoInZone(arrive.toISOString(), tz), until: until && isoInZone(until.toISOString(), tz), note: 'Brouillon à relire. Rien n’est envoyé par UNLIMITED. Votre nom et votre référence sont à ajouter vous-même.' };
}

// ── Résumé à partager ──
export const summaryQuery = z.object({ address: z.enum(['0', '1']).default('0'), contact: z.enum(['0', '1']).default('0'), assist: z.enum(['0', '1']).default('0') }).strict();
/** Texte distinct du dossier : jamais de référence, de note, de billet ni de problème. Adresses, contacts et aides seulement si demandés. */
export async function summary(userId: string, id: string, q: z.infer<typeof summaryQuery>) {
  const [trip, profile] = await Promise.all([ownTrip(userId, id), getFullProfile(userId)]);
  const tz = profile.timeZone, c = contentOf(trip);
  const lines = [trip.title];
  for (const d of evaluate(c, tz).days) {
    const items = c.items.filter((i) => i.date === d.date && (i.kind !== 'assist' || q.assist === '1')).sort((a, b) => +span(a, tz).start - +span(b, tz).start);
    if (!items.length) continue;
    lines.push('', fmtDayFr(fromLocalDateStr(d.date, tz), tz).replace(/^./, (x) => x.toUpperCase()));
    for (const i of items) {
      const s = span(i, tz);
      lines.push(i.kind === 'stay' ? `- Nuit : ${i.title}, jusqu’au ${fmtDayFr(fromLocalDateStr(i.endDate, tz), tz)}` : `- ${pretty(s.start, tz)} à ${pretty(s.end, tz)} : ${i.title}${i.kind === 'leg' ? ` (${i.from} à ${i.to})` : ''}`);
      if (q.address === '1' && i.address) lines.push(`  ${i.address}`);
      if (q.contact === '1' && i.contact) lines.push(`  ${[i.contact.name, i.contact.phone].filter(Boolean).join(', ')}`);
    }
  }
  return { text: lines.join('\n'), left: ['Références de réservation', 'Notes', 'Billets et pièces', ...(q.address === '1' ? [] : ['Adresses']), ...(q.contact === '1' ? [] : ['Contacts']), ...(q.assist === '1' || !c.items.some((i) => i.kind === 'assist') ? [] : ['Aides prévues'])] };
}

/** Retrait de l'accord : les aides notées dans un voyage disparaissent, le reste du voyage demeure. */
export async function withoutAssistance(tx: Tx, userId: string) {
  for (const t of await tx.trip.findMany({ where: { userId } })) {
    const c = contentOf(t);
    if (!c.items.some((i) => i.kind === 'assist')) continue;
    const gone = c.items.filter((i) => i.kind === 'assist').map((i) => i.id);
    await tx.calendarEvent.deleteMany({ where: { userId, externalUid: { in: gone.map((g) => eventUid(t.id, g)) } } });
    await tx.tripDocument.deleteMany({ where: { tripId: t.id, itemId: { in: gone } } });
    await tx.trip.update({ where: { id: t.id }, data: { content: json({ ...c, items: c.items.filter((i) => i.kind !== 'assist') }), version: { increment: 1 } } });
  }
}
export const tripsExport = (userId: string) => prisma.trip.findMany({ where: { userId }, omit: { userId: true }, include: { documents: { omit: { data: true } } } });
