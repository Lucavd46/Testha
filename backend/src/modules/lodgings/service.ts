import { randomUUID } from 'node:crypto';
import type { Lodging, Prisma } from '@prisma/client';
import { z } from 'zod';
import { HttpError, notFound } from '../../lib/errors';
import { prisma, type Tx } from '../../lib/prisma';
import { daysBetween, fmtDayFr, fromLocalDateStr, LOCAL_DATE_RE, localDateStr } from '../../lib/tz';
import { assertNeedsConsent } from '../profile/consent';
import { getFullProfile, type FullProfile } from '../profile/service';
import { board, CATALOG, cm, criteriaOf, settingOf, SOURCES, TO_ASK, valueText, type Content, type Criterion, type Fact, type Source } from './calc';

/** Fiches privées de chambres. Rien n'est publié dans Explorer, réservé ni envoyé à l'hôtel. */
const json = (v: unknown) => v as Prisma.InputJsonValue;
const MAX = { lodgings: 40, rooms: 8, facts: 300, custom: 10 };

const label = (max = 80) => z.string().trim().min(1).max(max);
const text = (max: number) => z.string().trim().max(max).nullable().default(null).transform((t) => t || null);
const measure = z.object({ value: z.number().min(0).max(100_000), unit: z.enum(['cm', 'mm']) }).strict();
const side = z.enum(['left', 'right', 'both']);
export const lodgingSchema = z.object({ clientId: z.string().uuid(), name: label(120), placeId: z.string().uuid().nullable().default(null), tripId: z.string().uuid().nullable().default(null), itemId: z.string().uuid().nullable().default(null) }).strict();
const factSchema = z.object({
  key: z.string().max(60),
  roomId: z.string().uuid().nullable().default(null),
  value: z.union([measure, z.enum(['yes', 'no']), side]),
  source: z.enum(Object.keys(SOURCES).filter((s) => s !== 'place') as [Source, ...Source[]]),
  by: text(80),
  note: text(300),
  on: z.string().regex(LOCAL_DATE_RE).nullable().default(null),
}).strict();
export const opSchema = z.discriminatedUnion('op', [
  z.object({ op: z.literal('rename'), name: label(120) }).strict(),
  z.object({ op: z.literal('link'), tripId: z.string().uuid().nullable(), itemId: z.string().uuid().nullable() }).strict(),
  z.object({ op: z.literal('addRoom'), label: label(40) }).strict(),
  /** Le numéro était mal écrit : c'est la même chambre, ses mesures restent. */
  z.object({ op: z.literal('fixRoom'), roomId: z.string().uuid(), label: label(40) }).strict(),
  z.object({ op: z.literal('removeRoom'), roomId: z.string().uuid() }).strict(),
  /** Chambre réservée ou envisagée. En changer rouvre la vérification. */
  z.object({ op: z.literal('choose'), roomId: z.string().uuid().nullable() }).strict(),
  z.object({ op: z.literal('review') }).strict(),
  z.object({ op: z.literal('margin'), value: measure }).strict(),
  z.object({ op: z.literal('criterion'), key: z.string().max(60), ignored: z.boolean().optional(), want: z.union([measure, side]).nullable().optional() }).strict(),
  z.object({ op: z.literal('addCriterion'), label: label(80), scope: z.enum(['building', 'room']), kind: z.enum(['yes', 'min', 'max']) }).strict(),
  z.object({ op: z.literal('removeCriterion'), key: z.string().max(60) }).strict(),
  z.object({ op: z.literal('addFact'), fact: factSchema }).strict(),
  z.object({ op: z.literal('aside'), factId: z.string().uuid(), aside: z.boolean() }).strict(),
  z.object({ op: z.literal('removeFact'), factId: z.string().uuid() }).strict(),
]);
type Op = z.infer<typeof opSchema>;
export const changeSchema = z.object({ version: z.number().int().positive(), change: opSchema }).strict();

const contentOf = (l: Pick<Lodging, 'content'>) => l.content as unknown as Content;

/** Une unité oubliée change tout : 85 mm au lieu de 85 cm. On le demande plutôt que de corriger. */
export function toMm(m: z.infer<typeof measure>, k?: Criterion) {
  const mm = Math.round(m.unit === 'cm' ? m.value * 10 : m.value);
  const [min, max] = k?.range ?? [0, 20_000];
  if (mm < min || mm > max) {
    const other = m.unit === 'cm' ? 'mm' : 'cm';
    const swap = m.unit === 'cm' ? m.value : m.value * 10;
    const fits = swap >= min && swap <= max;
    throw new HttpError(422, 'check_unit', `${String(m.value).replace('.', ',')} ${m.unit} : cette mesure semble impossible.${fits ? ` Est-ce ${String(m.value).replace('.', ',')} ${other} ?` : ' Vérifiez le nombre et l’unité.'}`);
  }
  return mm;
}

/** Repères repris du profil, à la création seulement : la personne les change ensuite chambre par chambre. */
function defaults(p: FullProfile): Content['settings'] {
  const { minDoorWidthCm: door, maxStepCm: step } = p.sensitive;
  return Object.fromEntries(CATALOG.flatMap((k) => (k.profile === 'door' && door != null ? [[k.key, { ignored: false, want: door * 10 }]] : k.profile === 'step' && step != null ? [[k.key, { ignored: false, want: step * 10 }]] : [])));
}

const PLACE_KEYS = { ENTRANCE_STEP_FREE: 'street_path', ELEVATOR: 'lift', DOOR_WIDTH_CM: 'entrance_width' } as const;
/** Ce qu'Explorer sait de l'immeuble, relu à chaque fois : jamais recopié, jamais appliqué à une chambre. */
async function placeFacts(placeId: string | null, tz: string): Promise<Fact[]> {
  if (!placeId) return [];
  const attrs = await prisma.accessibilityAttribute.findMany({ where: { placeId, key: { in: Object.keys(PLACE_KEYS) as (keyof typeof PLACE_KEYS)[] }, contested: false, status: { not: 'UNKNOWN' } } });
  return attrs.flatMap((a): Fact[] => {
    const key = PLACE_KEYS[a.key as keyof typeof PLACE_KEYS];
    const on = a.verifiedAt ?? a.collectedAt;
    const n = key === 'entrance_width' ? Number(a.value) : null;
    // Sans date, impossible de dire si l'information est encore bonne.
    if (!on || (n == null ? a.value !== 'yes' && a.value !== 'no' : !(n > 0))) return [];
    // Une entrée sans marche ne dit rien du chemin entre la rue et la réception ; une marche à l'entrée, si.
    if (key === 'street_path' && a.value === 'yes') return [];
    return [{ id: `place:${a.key}`, key, roomId: null, value: n == null ? (a.value as 'yes' | 'no') : Math.round(n * 10), given: n == null ? null : { value: n, unit: 'cm' }, source: 'place', by: a.status === 'VERIFIED' ? 'Vérifié' : 'Déclaré', note: a.source, on: localDateStr(on, tz), aside: false }];
  });
}

export async function own(userId: string, id: string) {
  const l = await prisma.lodging.findFirst({ where: { id, userId } });
  if (!l) throw notFound('Hébergement');
  return l;
}

export async function view(l: Lodging, p: FullProfile, now = new Date()) {
  const tz = p.timeZone, today = localDateStr(now, tz);
  const c = contentOf(l);
  const [extra, place] = await Promise.all([placeFacts(l.placeId, tz), l.placeId ? prisma.place.findUnique({ where: { id: l.placeId }, select: { phone: true, website: true, isDemo: true } }) : null]);
  const b = board(c, extra, today, daysBetween);
  const facts = [...c.facts, ...extra].map((f) => ({ ...f, text: valueText(f), sourceText: SOURCES[f.source], dayText: fmtDayFr(fromLocalDateStr(f.on, tz), tz), old: daysBetween(f.on, today) > 180, readOnly: f.source === 'place' }));
  return {
    id: l.id, name: l.name, version: l.version, placeId: l.placeId, tripId: l.tripId, itemId: l.itemId, updatedAt: l.updatedAt,
    marginMm: c.marginMm, marginText: cm(c.marginMm), chosenId: b.chosen?.id ?? null, review: b.review, reviewedAt: b.review === 'done' ? c.reviewed!.at : null,
    rooms: b.rooms.map(({ seen: _s, ...r }) => r), rows: b.rows, facts,
    contact: place && (place.phone || place.website) ? { phone: place.phone, website: place.website } : null, isDemo: place?.isDemo ?? false,
    ...questions(c, b),
    note: 'Fiche privée : ni l’hôtel ni les autres personnes ne la voient. Une information peut être fausse ou avoir changé.',
  };
}

/** Ce qui reste à demander : l'immeuble une seule fois, puis chaque chambre encore en lice. */
function questions(c: Content, b: ReturnType<typeof board>) {
  const rooms = b.chosen ? [b.chosen] : b.rooms;
  const list = b.rows.filter((r) => !r.ignored).flatMap((r) => (r.scope === 'building' ? [{ key: r.key, roomId: null as string | null, room: null as string | null, question: r.question, state: r.cells.building.state }] : rooms.map((x) => ({ key: r.key, roomId: x.id, room: x.label, question: r.question, state: r.cells[x.id].state })))).filter((q) => TO_ASK.has(q.state));
  const cap = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);
  const lines = list.map((q, i) => `${i + 1}. ${q.room ? `Chambre ${q.room} : ${q.question}` : cap(q.question)}`);
  return { questions: list, message: lines.length ? `Bonjour,\n\nAvant de réserver, pouvez-vous me préciser ${lines.length > 1 ? 'ces points' : 'ce point'} ?\n\n${lines.join('\n')}\n\nMerci d’indiquer si la mesure a été prise sur place.` : null };
}

export async function create(userId: string, b: z.infer<typeof lodgingSchema>, p: FullProfile) {
  await assertNeedsConsent(userId);
  const same = await prisma.lodging.findUnique({ where: { userId_clientId: { userId, clientId: b.clientId } } });
  if (same) return same;
  if ((await prisma.lodging.count({ where: { userId } })) >= MAX.lodgings) throw new HttpError(409, 'too_many', 'Supprimez une ancienne fiche avant d’en ajouter');
  if (b.placeId && !(await prisma.place.count({ where: { id: b.placeId } }))) throw notFound('Lieu');
  await assertStay(userId, b.tripId, b.itemId);
  const content: Content = { rooms: [], chosenId: null, reviewed: null, marginMm: 0, settings: defaults(p), custom: [], facts: [] };
  try {
    return await prisma.lodging.create({ data: { userId, ...b, content: json(content) } });
  } catch (e) {
    if ((e as { code?: string }).code !== 'P2002') throw e;
    return prisma.lodging.findUniqueOrThrow({ where: { userId_clientId: { userId, clientId: b.clientId } } });
  }
}
async function assertStay(userId: string, tripId: string | null, itemId: string | null) {
  if (!tripId && !itemId) return;
  const t = tripId && (await prisma.trip.findFirst({ where: { id: tripId, userId } }));
  const items = (t && (t.content as { items?: { id: string; kind: string }[] }).items) || [];
  if (!items.some((i) => i.id === itemId && i.kind === 'stay')) throw new HttpError(422, 'no_stay', 'Cet hébergement n’est plus dans le voyage');
}

function apply(c: Content, op: Op, l: { name: string; tripId: string | null; itemId: string | null }, today: string, extra: Fact[]): Content {
  const room = (id: string | null) => {
    if (id && !c.rooms.some((r) => r.id === id)) throw new HttpError(409, 'room_gone', 'Cette chambre n’existe plus : rechargez la fiche');
    return id;
  };
  const known = (key: string) => {
    const k = criteriaOf(c).find((x) => x.key === key);
    if (!k) throw new HttpError(422, 'unknown_criterion', 'Critère inconnu');
    return k;
  };
  const free = (name: string, but?: string) => {
    if (c.rooms.some((r) => r.id !== but && r.label.toLowerCase() === name.toLowerCase())) throw new HttpError(409, 'room_exists', `La chambre ${name} est déjà dans la fiche`);
  };
  const mine = (id: string) => {
    if (!c.facts.some((f) => f.id === id)) throw new HttpError(409, 'fact_gone', 'Cette information n’existe plus : rechargez la fiche');
  };
  switch (op.op) {
    case 'rename': l.name = op.name; return c;
    case 'link': l.tripId = op.tripId; l.itemId = op.itemId; return c;
    case 'addRoom':
      free(op.label);
      if (c.rooms.length >= MAX.rooms) throw new HttpError(409, 'too_many', `Au plus ${MAX.rooms} chambres par hébergement`);
      return { ...c, rooms: [...c.rooms, { id: randomUUID(), label: op.label }] };
    case 'fixRoom': room(op.roomId); free(op.label, op.roomId); return { ...c, rooms: c.rooms.map((r) => (r.id === op.roomId ? { ...r, label: op.label } : r)) };
    case 'removeRoom': room(op.roomId); return { ...c, rooms: c.rooms.filter((r) => r.id !== op.roomId), facts: c.facts.filter((f) => f.roomId !== op.roomId), chosenId: c.chosenId === op.roomId ? null : c.chosenId };
    // La relecture précédente portait sur une autre chambre : elle ne vaut plus. Ses mesures restent.
    case 'choose': return { ...c, chosenId: room(op.roomId), reviewed: op.roomId === c.chosenId ? c.reviewed : null };
    case 'review': {
      const b = board(c, extra, today, daysBetween);
      if (!b.chosen) throw new HttpError(422, 'choose_first', 'Choisissez d’abord une chambre');
      return { ...c, reviewed: { roomId: b.chosen.id, seen: b.chosen.seen, at: new Date().toISOString() } };
    }
    case 'margin': {
      const mm = toMm(op.value);
      if (mm > 500) throw new HttpError(422, 'check_unit', 'Une marge de plus de 50 cm semble impossible : vérifiez l’unité.');
      return { ...c, marginMm: mm };
    }
    case 'criterion': {
      const k = known(op.key), s = settingOf(c, op.key);
      let want = s.want;
      if (op.want !== undefined) {
        const wantsSide = typeof op.want === 'string';
        if (op.want !== null && (k.kind === 'yes' || (k.kind === 'side') !== wantsSide)) throw new HttpError(422, 'bad_value', 'Ce repère ne convient pas à ce critère');
        want = op.want === null || typeof op.want === 'string' ? op.want : toMm(op.want, k);
      }
      return { ...c, settings: { ...c.settings, [op.key]: { ignored: op.ignored ?? s.ignored, want } } };
    }
    case 'addCriterion':
      if (c.custom.length >= MAX.custom) throw new HttpError(409, 'too_many', `Au plus ${MAX.custom} critères ajoutés`);
      if (criteriaOf(c).some((k) => k.label.toLowerCase() === op.label.toLowerCase())) throw new HttpError(409, 'criterion_exists', 'Ce critère existe déjà');
      return { ...c, custom: [...c.custom, { key: `own:${randomUUID()}`, scope: op.scope, kind: op.kind, label: op.label, question: op.kind === 'yes' ? `pouvez-vous confirmer ce point : ${op.label} ?` : `quelle est cette mesure, en cm : ${op.label} ?` }] };
    case 'removeCriterion': {
      if (!c.custom.some((k) => k.key === op.key)) throw new HttpError(422, 'not_custom', 'Ce critère ne se supprime pas : vous pouvez l’ignorer');
      const { [op.key]: _gone, ...settings } = c.settings;
      return { ...c, custom: c.custom.filter((k) => k.key !== op.key), facts: c.facts.filter((f) => f.key !== op.key), settings };
    }
    case 'addFact': {
      const f = op.fact, k = known(f.key);
      if ((k.scope === 'room') !== !!f.roomId) throw new HttpError(422, 'bad_scope', k.scope === 'room' ? 'Cette information concerne une chambre : indiquez laquelle' : 'Cette information concerne tout l’immeuble');
      room(f.roomId);
      const number = typeof f.value === 'object';
      if (number !== (k.kind === 'min' || k.kind === 'max') || (!number && (k.kind === 'side') === (f.value === 'yes' || f.value === 'no'))) throw new HttpError(422, 'bad_value', 'Cette réponse ne convient pas à ce critère');
      if (number && f.source === 'photo') throw new HttpError(422, 'photo_measure', 'Une photo ne suffit pas pour une mesure. Demandez-la à l’hôtel.');
      const on = f.on ?? today;
      if (on > today) throw new HttpError(422, 'future_fact', 'Cette date est dans le futur');
      if (c.facts.length >= MAX.facts) throw new HttpError(409, 'too_many', 'Retirez d’anciennes informations avant d’en ajouter');
      const value = typeof f.value === 'object' ? toMm(f.value, k) : f.value;
      return { ...c, facts: [...c.facts, { id: randomUUID(), key: f.key, roomId: f.roomId, value, given: typeof f.value === 'object' ? f.value : null, source: f.source, by: f.by, note: f.note, on, aside: false }] };
    }
    case 'aside': mine(op.factId); return { ...c, facts: c.facts.map((f) => (f.id === op.factId ? { ...f, aside: op.aside } : f)) };
    case 'removeFact': mine(op.factId); return { ...c, facts: c.facts.filter((f) => f.id !== op.factId) };
  }
}

export async function change(userId: string, id: string, b: z.infer<typeof changeSchema>) {
  await assertNeedsConsent(userId);
  const [l, p] = await Promise.all([own(userId, id), getFullProfile(userId)]);
  const moved = () => new HttpError(409, 'lodging_changed', 'Cette fiche a changé entre-temps : rechargez-la');
  if (l.version !== b.version) throw moved();
  if (b.change.op === 'link') await assertStay(userId, b.change.tripId, b.change.itemId);
  const head = { name: l.name, tripId: l.tripId, itemId: l.itemId };
  const content = apply(contentOf(l), b.change, head, localDateStr(new Date(), p.timeZone), await placeFacts(l.placeId, p.timeZone));
  const done = await prisma.lodging.updateMany({ where: { id, userId, version: b.version }, data: { ...head, content: json(content), version: { increment: 1 } } });
  if (!done.count) throw moved();
  return view(await own(userId, id), p);
}

export async function list(userId: string, p: FullProfile, q: { placeId?: string; tripId?: string }) {
  const rows = await prisma.lodging.findMany({ where: { userId, ...q }, orderBy: { updatedAt: 'desc' } });
  return Promise.all(rows.map(async (l) => brief(await view(l, p))));
}
type View = Awaited<ReturnType<typeof view>>;
const brief = (v: View) => {
  const r = v.rooms.find((x) => x.id === v.chosenId) ?? null;
  return { id: v.id, name: v.name, placeId: v.placeId, tripId: v.tripId, itemId: v.itemId, rooms: v.rooms.length, chosen: r?.label ?? null, review: v.review, problems: r?.problems ?? [], toAsk: r?.toAsk ?? [] };
};
/** Pour le dossier de voyage : lisible sans réseau, sans rien à recalculer. */
export async function forTrip(userId: string, tripId: string, p: FullProfile) {
  const rows = await prisma.lodging.findMany({ where: { userId, tripId } });
  return Promise.all(rows.map(async (l) => {
    const v = await view(l, p);
    const lines = v.rows.filter((r) => !r.ignored).map((r) => ({ label: r.label, ...(r.cells[r.scope === 'building' ? 'building' : (v.chosenId ?? '')] ?? { state: 'unknown', text: 'Inconnu', why: null }) }));
    return { ...brief(v), lines: v.chosenId ? lines.map(({ label: name, state, text: t, why }) => ({ label: name, state, text: t, why })) : [] };
  }));
}
export const eraseLodgings = (tx: Tx, userId: string) => tx.lodging.deleteMany({ where: { userId } });
export const lodgingsExport = (userId: string) => prisma.lodging.findMany({ where: { userId }, omit: { userId: true } });
