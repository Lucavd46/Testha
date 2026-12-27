import { randomUUID } from 'node:crypto';
import type { Prisma } from '@prisma/client';
import { z } from 'zod';
import { HttpError, notFound } from '../../lib/errors';
import { prisma, type Tx } from '../../lib/prisma';
import { atLocalTime, fmtDayFr, fmtHm, fromLocalDateStr, LOCAL_DATE_RE, localDateStr, addLocalDays } from '../../lib/tz';
import { needsStepFree } from '../places/accessibility';
import { assertPlaceVisible } from '../places/service';
import type { PlanContent } from '../planner/engine';
import { assertNeedsConsent } from '../profile/consent';
import { getFullProfile, type FullProfile } from '../profile/service';
import { checkDoor, lastDay, route, SOURCES, worst, type Content, type Door, type Leg, type Needs, type Source } from './calc';
import { feedFor } from './feed';

/** Carnet privé des portes d'un lieu. Rien n'est publié dans Explorer. */
const json = (v: unknown) => v as Prisma.InputJsonValue;
const MAX = { places: 100, doors: 12, stops: 4, sections: 10 };
const HM = /^([01]\d|2[0-3]):[0-5]\d$/;
const hm = z.string().regex(HM);
const day = z.string().regex(LOCAL_DATE_RE);
const label = (max = 80) => z.string().trim().min(1).max(max);
const text = (max: number) => z.string().trim().max(max).nullable().default(null).transform((t) => t || null);
const ref = z.string().max(60);
const source = z.enum(Object.keys(SOURCES).filter((s) => s !== 'feed') as [Source, ...Source[]]);
const proof = { source, on: day.nullable().default(null), validUntil: day.nullable().default(null), note: text(300) };
const hours = z.object({ days: z.array(z.number().int().min(1).max(7)).min(1).max(7).transform((d) => [...new Set(d)].sort()), from: hm, to: hm }).strict().refine((h) => h.from !== h.to, 'Les deux heures sont identiques');

const doorSchema = z.object({
  id: z.string().uuid().nullable().default(null), label: label(60), use: z.enum(['both', 'in', 'out']), hours: z.array(hours).max(14).nullable(),
  steps: z.number().int().min(0).max(200).nullable(), sillCm: z.number().min(0).max(60).nullable().default(null), widthCm: z.number().min(30).max(500).nullable().default(null), slopePct: z.number().min(0).max(40).nullable().default(null),
  worksUntil: day.nullable().default(null), meeting: text(160), ...proof,
}).strict();
const section = z.object({ text: label(200), minutes: z.number().int().min(0).max(120).nullable(), stepFree: z.enum(['yes', 'no']).nullable(), landmark: text(160), indoor: z.boolean().default(false) }).strict();
export const opSchema = z.discriminatedUnion('op', [
  z.object({ op: z.literal('addStop'), label: label(80) }).strict(),
  z.object({ op: z.literal('removeStop'), stopId: z.string().uuid() }).strict(),
  z.object({ op: z.literal('door'), door: doorSchema }).strict(),
  z.object({ op: z.literal('removeDoor'), doorId: z.string().uuid() }).strict(),
  z.object({ op: z.literal('leg'), doorId: ref, end: ref, way: z.enum(['both', 'out', 'back']), sections: z.array(section).max(MAX.sections), ...proof }).strict(),
]);
type Op = z.infer<typeof opSchema>;
/** version 0 : premier enregistrement pour ce lieu. */
export const changeSchema = z.object({ version: z.number().int().min(0), change: opSchema }).strict();
export const viewQuery = z.object({ planId: z.string().uuid().optional(), date: day.optional(), out: hm.optional(), back: hm.optional() }).strict();

const EMPTY: Content = { stops: [], doors: [], legs: [] };
export const needsOf = (p: FullProfile): Needs => ({ stepFree: needsStepFree(p) || p.sensitive.maxStepCm != null, maxStepCm: p.sensitive.maxStepCm, minDoorWidthCm: p.sensitive.minDoorWidthCm });

async function placeOf(id: string) {
  await assertPlaceVisible(id);
  return prisma.place.findUniqueOrThrow({ where: { id }, select: { id: true, name: true, isDemo: true, phone: true, website: true } });
}

/** Heures à vérifier : celles demandées, sinon celles du plan. Un retour avant l'aller est le lendemain. */
async function times(userId: string, q: z.infer<typeof viewQuery>, tz: string, now: Date) {
  const plan = q.planId ? await prisma.plan.findFirst({ where: { id: q.planId, userId } }) : null;
  if (q.planId && !plan) throw notFound('Plan');
  const w = plan && (plan.content as unknown as PlanContent).window;
  const date = q.date ?? (plan ? localDateStr(w ? new Date(w.start) : plan.date, tz) : localDateStr(now, tz));
  const outHm = q.out ?? (w && !q.date ? fmtHm(new Date(w.start), tz) : '20:00'), backHm = q.back ?? (w && !q.date ? fmtHm(new Date(w.end), tz) : '23:00');
  const base = fromLocalDateStr(date, tz), out = atLocalTime(base, outHm, tz);
  const back = atLocalTime(backHm <= outHm ? addLocalDays(base, 1, tz) : base, backHm, tz);
  return { date, out, back, outHm, backHm };
}

export async function view(userId: string, placeId: string, q: z.infer<typeof viewQuery>, now = new Date()) {
  const [place, p, row] = await Promise.all([placeOf(placeId), getFullProfile(userId), prisma.accessMap.findUnique({ where: { userId_placeId: { userId, placeId } } })]);
  const tz = p.timeZone, n = needsOf(p), t = await times(userId, q, tz, now);
  const mine = (row?.content as unknown as Content) ?? EMPTY, feed = feedFor(place, localDateStr(now, tz)) ?? EMPTY;
  // Ce que la personne décrit pour un même chemin passe avant la source externe.
  const c: Content = { stops: [...mine.stops, ...feed.stops], doors: [...mine.doors, ...feed.doors], legs: [...mine.legs, ...feed.legs] };
  const long = (d: string) => fmtDayFr(fromLocalDateStr(d, tz), tz);
  const said = (x: Door | Leg) => ({ sourceText: SOURCES[x.source], onText: long(x.on), untilText: long(lastDay(x)) });
  const missing = c.doors.flatMap((d) => [d.hours === null ? 'horaires' : null, d.steps === null ? 'marches' : null].filter(Boolean).map((m) => `${d.label} : ${m}`));
  return {
    place, version: row?.version ?? 0, date: t.date, dateText: long(t.date), outTime: t.outHm, backTime: t.backHm, planId: q.planId ?? null,
    out: route(c, 'out', t.out, tz, n), back: route(c, 'back', t.back, tz, n),
    stops: c.stops,
    doors: c.doors.map((d) => {
      const [out, back] = [checkDoor(d, 'out', t.out, tz, n), checkDoor(d, 'back', t.back, tz, n)];
      return { ...d, readOnly: !!d.readOnly, ...said(d), outState: worst(out.map((x) => x.state)), backState: worst(back.map((x) => x.state)), legs: c.legs.filter((l) => l.doorId === d.id).map((l) => ({ ...l, readOnly: !!l.readOnly, ...said(l) })) };
    }),
    message: c.doors.length && missing.length ? `Bonjour,\n\nPouvez-vous me préciser ces points sur les accès de ${place.name} ?\n\n${missing.map((m) => `• ${m}`).join('\n')}\n\nEt par quelle porte peut-on sortir après ${t.backHm.replace(':', ' h ')} ?\n\nMerci beaucoup.` : null,
    note: 'Carnet privé. Un accès peut changer sans prévenir : panne, travaux, porte fermée. L’app ne le vérifie pas en direct.',
  };
}

function apply(c: Content, op: Op, feed: Content, today: string): Content {
  const dated = (x: { source: Source; on: string | null; validUntil: string | null; note: string | null }) => {
    if (x.on && x.on > today) throw new HttpError(422, 'future_fact', 'Cette date est dans le futur');
    if (x.validUntil && x.validUntil < (x.on ?? today)) throw new HttpError(422, 'bad_dates', 'La fin de validité est avant le jour de l’information');
    return { source: x.source, on: x.on ?? today, validUntil: x.validUntil, note: x.note };
  };
  const gone = () => new HttpError(409, 'access_gone', 'Cette porte ou cet arrêt n’existe plus : rechargez la page');
  switch (op.op) {
    case 'addStop':
      if (c.stops.length >= MAX.stops) throw new HttpError(409, 'too_many', `Au plus ${MAX.stops} arrêts par lieu`);
      if ([...c.stops, ...feed.stops].some((s) => s.label.toLowerCase() === op.label.toLowerCase())) throw new HttpError(409, 'stop_exists', 'Cet arrêt est déjà noté');
      return { ...c, stops: [...c.stops, { id: randomUUID(), label: op.label }] };
    case 'removeStop':
      if (!c.stops.some((s) => s.id === op.stopId)) throw gone();
      return { ...c, stops: c.stops.filter((s) => s.id !== op.stopId), legs: c.legs.filter((l) => l.end !== op.stopId) };
    case 'door': {
      const { id, source: src, on, validUntil, note, ...rest } = op.door;
      if (id && !c.doors.some((d) => d.id === id)) throw gone();
      if (!id && c.doors.length >= MAX.doors) throw new HttpError(409, 'too_many', `Au plus ${MAX.doors} portes par lieu`);
      if ([...c.doors, ...feed.doors].some((d) => d.id !== id && d.label.toLowerCase() === rest.label.toLowerCase())) throw new HttpError(409, 'door_exists', 'Une porte porte déjà ce nom');
      if (rest.steps === 0 && (rest.sillCm ?? 0) > 5) throw new HttpError(422, 'bad_steps', 'Un seuil de plus de 5 cm compte comme une marche : indiquez 1 marche');
      const door: Door = { id: id ?? randomUUID(), ...rest, ...dated({ source: src, on, validUntil, note }) };
      return { ...c, doors: id ? c.doors.map((d) => (d.id === id ? door : d)) : [...c.doors, door] };
    }
    case 'removeDoor':
      if (!c.doors.some((d) => d.id === op.doorId)) throw gone();
      return { ...c, doors: c.doors.filter((d) => d.id !== op.doorId), legs: c.legs.filter((l) => l.doorId !== op.doorId) };
    case 'leg': {
      if (![...c.doors, ...feed.doors].some((d) => d.id === op.doorId) || (op.end !== 'inside' && ![...c.stops, ...feed.stops].some((s) => s.id === op.end))) throw gone();
      const others = c.legs.filter((l) => !(l.doorId === op.doorId && l.end === op.end && l.way === op.way));
      if (!op.sections.length) return { ...c, legs: others };
      return { ...c, legs: [...others, { id: randomUUID(), doorId: op.doorId, end: op.end, way: op.way, sections: op.sections, ...dated(op) }] };
    }
  }
}

export async function change(userId: string, placeId: string, b: z.infer<typeof changeSchema>, q: z.infer<typeof viewQuery>) {
  await assertNeedsConsent(userId);
  const [place, p] = await Promise.all([placeOf(placeId), getFullProfile(userId)]);
  const where = { userId_placeId: { userId, placeId } }, today = localDateStr(new Date(), p.timeZone);
  const row = await prisma.accessMap.findUnique({ where });
  const moved = () => new HttpError(409, 'access_changed', 'Ces accès ont changé entre-temps : rechargez la page');
  if ((row?.version ?? 0) !== b.version) throw moved();
  const content = json(apply((row?.content as unknown as Content) ?? EMPTY, b.change, feedFor(place, today) ?? EMPTY, today));
  if (!row) {
    if ((await prisma.accessMap.count({ where: { userId } })) >= MAX.places) throw new HttpError(409, 'too_many', 'Effacez les accès d’un ancien lieu avant d’en ajouter');
    await prisma.accessMap.create({ data: { userId, placeId, content } }).catch((e: { code?: string }) => { throw e.code === 'P2002' ? moved() : e; });
  } else if (!(await prisma.accessMap.updateMany({ where: { userId, placeId, version: b.version }, data: { content, version: { increment: 1 } } })).count) throw moved();
  return view(userId, placeId, q);
}
export const eraseAccesses = (tx: Tx, userId: string) => tx.accessMap.deleteMany({ where: { userId } });
export const accessesExport = (userId: string) => prisma.accessMap.findMany({ where: { userId }, omit: { userId: true } });
