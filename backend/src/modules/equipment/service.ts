import { createHash, randomUUID } from 'node:crypto';
import type { Prisma } from '@prisma/client';
import { z } from 'zod';
import { encryptJson } from '../../lib/crypto';
import { HttpError, notFound } from '../../lib/errors';
import { prisma, type Tx } from '../../lib/prisma';
import { fmtDayFr, fmtHm, fromLocalDateStr, LOCAL_DATE_RE, localDateStr } from '../../lib/tz';
import { checkDoor, SOURCES, worst, type Content as Accesses, type State } from '../accesses/calc';
import { needsOf } from '../accesses/service';
import type { Journey } from '../move/transit';
import { checkNeeds, type NeedCheck } from '../places/accessibility';
import { openReports } from '../places/reports';
import { assertPlaceVisible, demoFilter } from '../places/service';
import { loadAnswers, usable, withAnswers } from '../planner/answers';
import type { PlanContent } from '../planner/engine';
import { refreshDraft } from '../planner/routes';
import { assertNeedsConsent } from '../profile/consent';
import { getFullProfile, sensitiveSchema, type FullProfile } from '../profile/service';
import { distance, EMPTY, judgeCharge, KIT_DEFAULT, KIT_LABEL, kitLines, KINDS, sizeText, type ChargeSource, type Content, type Item, type Kind, type KitType, type OutingNote } from './calc';

/** Inventaire privé des équipements. Changer d'équipement passe toujours par un aperçu ; un plan validé n'est jamais réécrit. */
const MAX = { items: 10, outings: 60, charges: 100 };
const json = (v: unknown) => v as Prisma.InputJsonValue;
const day = z.string().regex(LOCAL_DATE_RE).refine((d) => !Number.isNaN(Date.parse(d)), 'Date inconnue');
const label = (max: number) => z.string().trim().min(1).max(max);
const text = (max: number) => z.string().trim().max(max).nullable().default(null).transform((t) => t || null);
const size = (min: number, max: number) => z.number().min(min).max(max).nullable().default(null);
const kinds = Object.keys(KINDS) as [Kind, ...Kind[]];
const kitType = z.enum(Object.keys(KIT_LABEL) as [KitType, ...KitType[]]);
const phone = z.string().trim().max(30).regex(/^[+\d][\d .()-]*$/, 'Numéro de téléphone à vérifier').nullable().default(null);
const distanceKm = z.number().min(0).max(200).nullable();

const itemSchema = z.object({
  id: z.string().uuid().nullable().default(null), kind: z.enum(kinds), name: label(60), model: text(80),
  widthCm: size(20, 200), lengthCm: size(20, 300), heightCm: size(20, 250), weightKg: size(0.5, 500),
  passageCm: z.number().int().min(50).max(150).nullable().default(null), stepCm: z.number().int().min(0).max(30).nullable().default(null), rangeKm: size(0.1, 200),
  accessories: z.array(label(80)).max(20).default([]), charger: text(120),
  documents: z.array(z.object({ label: label(80), where: text(120) }).strict()).max(20).default([]),
  provider: z.object({ name: label(80), phone, hours: text(80) }).strict().nullable().default(null),
  dates: z.array(z.object({ label: label(80), on: day }).strict()).max(20).default([]),
}).strict();
const chargeSchema = z.object({
  id: z.string().uuid().nullable().default(null), placeId: z.string().uuid(), label: label(80), available: z.enum(['yes', 'no']).nullable(), compatible: z.enum(['yes', 'no']).nullable(),
  source: z.enum(['guess', ...Object.keys(SOURCES).filter((s) => s !== 'feed')] as [ChargeSource, ...ChargeSource[]]), on: day.nullable().default(null), validUntil: day.nullable().default(null), note: text(300),
}).strict();
export const opSchema = z.discriminatedUnion('op', [
  z.object({ op: z.literal('item'), item: itemSchema }).strict(),
  z.object({ op: z.literal('removeItem'), id: z.string().uuid() }).strict(),
  /** null : revenir à la liste proposée. */
  z.object({ op: z.literal('kit'), type: kitType, lines: z.array(label(80)).max(40).nullable() }).strict(),
  z.object({ op: z.literal('outing'), planId: z.string().uuid(), kit: kitType.optional(), done: z.array(z.string().max(140)).max(80).optional(), homeKm: distanceKm.optional(), tripKm: distanceKm.optional(), siteKm: distanceKm.optional(), marginKm: distanceKm.optional() }).strict(),
  z.object({ op: z.literal('charge'), charge: chargeSchema }).strict(),
  z.object({ op: z.literal('removeCharge'), id: z.string().uuid() }).strict(),
]);
type Op = z.infer<typeof opSchema>;
export const changeSchema = z.object({ version: z.number().int().min(0), change: opSchema }).strict();
/** `token` : empreinte de l'aperçu lu par la personne. Si l'aperçu a changé, rien n'est appliqué. */
export const switchSchema = z.object({ version: z.number().int().min(1), id: z.string().uuid(), token: z.string().regex(/^[0-9a-f]{12}$/) }).strict();
export const previewQuery = z.object({ id: z.string().uuid() }).strict();
export const breakdownQuery = z.object({ planId: z.string().uuid().optional() }).strict();

async function load(userId: string) {
  const row = await prisma.equipmentSet.findUnique({ where: { userId } });
  return { version: row?.version ?? 0, c: { ...EMPTY, ...((row?.content as unknown as Content) ?? {}) } };
}
const current = (c: Content) => c.items.find((i) => i.id === c.currentId) ?? null;
const moved = () => new HttpError(409, 'equipment_changed', 'Vos équipements ont changé entre-temps : rechargez la page');
const longDay = (d: string, tz: string) => fmtDayFr(fromLocalDateStr(d, tz), tz);

/** Critères du profil une fois l'équipement choisi. Une valeur non renseignée garde le critère actuel. */
function withItem(p: FullProfile, i: Item): FullProfile {
  const others = p.mobilityModes.filter((m) => m !== 'walking' && !(kinds as string[]).includes(m));
  const modes = i.kind === 'other' ? p.mobilityModes : [i.kind, ...others];
  return { ...p, mobilityModes: modes as FullProfile['mobilityModes'], sensitive: { ...p.sensitive, minDoorWidthCm: i.passageCm ?? p.sensitive.minDoorWidthCm, maxStepCm: i.stepCm ?? p.sensitive.maxStepCm } };
}
function criteria(p: FullProfile, i: Item) {
  const after = withItem(p, i), cm = (n: number | null) => (n === null ? 'non renseigné' : `${n} cm`);
  const modes = (m: string[]) => m.filter((x) => x in KINDS).map((x) => KINDS[x as Kind].toLowerCase()).join(', ') || 'non renseigné';
  const line = (l: string, before: string, next: string, kept: boolean) => ({ label: l, before, after: next, changed: before !== next, note: kept ? 'Non renseigné sur cet équipement : le critère actuel est gardé.' : null });
  return [
    line('Largeur de passage', cm(p.sensitive.minDoorWidthCm), cm(after.sensitive.minDoorWidthCm), i.passageCm === null),
    line('Marche franchissable', cm(p.sensitive.maxStepCm), cm(after.sensitive.maxStepCm), i.stepCm === null),
    line('Façon de se déplacer', modes(p.mobilityModes), modes(after.mobilityModes), i.kind === 'other'),
  ];
}

export async function view(userId: string, now = new Date()) {
  const [{ version, c }, p] = await Promise.all([load(userId), getFullProfile(userId)]);
  const today = localDateStr(now, p.timeZone), cur = current(c);
  return {
    version, currentId: cur?.id ?? null,
    /** L'équipement utilisé, ou le profil, a été modifié depuis : à revoir avec un aperçu. */
    outOfSync: !!cur && criteria(p, cur).some((x) => x.changed),
    items: c.items.map((i) => ({ ...i, kindText: KINDS[i.kind], sizeText: sizeText(i), dates: [...i.dates].sort((a, b) => a.on.localeCompare(b.on)).map((d) => ({ ...d, onText: longDay(d.on, p.timeZone), past: d.on < today })) })),
    kits: (Object.keys(KIT_LABEL) as KitType[]).map((type) => ({ type, label: KIT_LABEL[type], lines: c.kits[type] ?? KIT_DEFAULT[type], custom: !!c.kits[type] })),
  };
}

const RESULT = { met: 'convient', unmet: 'ne convient pas', unknown: 'à vérifier' } as const;
const RANK = { met: 0, unknown: 1, unmet: 2 };
const DOOR_RANK: Record<State, number> = { ok: 0, unknown: 1, no: 2 };
export interface PlanEffect { id: string; title: string; place: string; dateText: string; status: string; state: 'worse' | 'better'; lines: string[] }

/** Ce que l'équipement changerait, sans rien enregistrer. */
export async function preview(userId: string, id: string, now = new Date()) {
  const [{ version, c }, p] = await Promise.all([load(userId), getFullProfile(userId)]);
  const item = c.items.find((i) => i.id === id);
  if (!item) throw notFound('Équipement');
  const next = withItem(p, item), tz = p.timeZone;
  const future = (await prisma.plan.findMany({ where: { userId, status: { in: ['DRAFT', 'CONFIRMED'] }, date: { gt: now } }, orderBy: { date: 'asc' } }))
    .map((plan) => ({ plan, content: plan.content as unknown as PlanContent })).filter((x) => x.content.place && !x.content.place.virtualVenue);
  const ids = [...new Set(future.map((x) => x.content.place!.placeId))];
  const [places, maps, answers] = await Promise.all([
    prisma.place.findMany({ where: { id: { in: ids }, ...demoFilter() }, select: { id: true, attributes: true, reports: openReports() } }),
    prisma.accessMap.findMany({ where: { userId, placeId: { in: ids } } }), loadAnswers(userId),
  ]);
  const plans: PlanEffect[] = [];
  for (const { plan, content } of future) {
    const shown = content.place!, place = places.find((x) => x.id === shown.placeId), w = content.window, start = new Date(w?.start ?? plan.date);
    const lines: { text: string; delta: number }[] = [];
    if (place) {
      const reports = [...new Set(place.reports.map((r) => r.type))], mine = usable(answers, place.id, localDateStr(start, tz), tz);
      const judge = (x: FullProfile): NeedCheck[] => withAnswers(checkNeeds(place.attributes, x.sensitive, now, reports), mine, x.sensitive);
      const [before, after] = [judge(p), judge(next)];
      for (const n of after) {
        const b = before.find((x) => x.need === n.need);
        // Un critère qui n'existait pas n'était pas jugé : il ne compte que s'il ne convient pas ou reste à vérifier.
        if (b?.result === n.result || (!b && n.result === 'met')) continue;
        lines.push({ text: `${n.label} : ${b ? `${RESULT[b.result]} aujourd’hui, ${RESULT[n.result]} avec cet équipement` : `${RESULT[n.result]} avec cet équipement`}`, delta: RANK[n.result] - (b ? RANK[b.result] : 0) });
      }
    }
    for (const d of (maps.find((m) => m.placeId === shown.placeId)?.content as unknown as Accesses | undefined)?.doors ?? []) {
      for (const way of ['out', 'back'] as const) {
        const at = way === 'out' ? start : new Date(w?.end ?? start), [b, a] = [checkDoor(d, way, at, tz, needsOf(p)), checkDoor(d, way, at, tz, needsOf(next))];
        const delta = DOOR_RANK[worst(a.map((x) => x.state))] - DOOR_RANK[worst(b.map((x) => x.state))];
        if (!delta) continue;
        const why = a.find((x) => x.state === worst(a.map((y) => y.state)))!.text.toLowerCase();
        const said = `« ${d.label} » : ${delta > 0 ? `${worst(a.map((x) => x.state)) === 'no' ? 'ne convient plus' : 'à vérifier'}, ${why}` : 'conviendrait'}`;
        if (!lines.some((l) => l.text === said)) lines.push({ text: said, delta });
      }
    }
    if (lines.length) plans.push({ id: plan.id, title: plan.title, place: shown.name, dateText: longDay(localDateStr(start, tz), tz), status: plan.status, state: lines.some((l) => l.delta > 0) ? 'worse' : 'better', lines: lines.map((l) => l.text) });
  }
  const body = { criteria: criteria(p, item), plans };
  return {
    version, item: { id: item.id, name: item.name, kindText: KINDS[item.kind] }, ...body, checked: future.length,
    note: 'Un plan validé n’est pas réécrit : il affichera ce qui ne convient plus. Vos brouillons à venir seront recalculés. Les plans passés ne changent pas.',
    token: createHash('sha256').update(JSON.stringify([version, item, body])).digest('hex').slice(0, 12),
  };
}

export async function switchTo(userId: string, b: z.infer<typeof switchSchema>) {
  await assertNeedsConsent(userId);
  const seen = await preview(userId, b.id);
  if (seen.version !== b.version) throw moved();
  if (seen.token !== b.token) throw new HttpError(409, 'preview_changed', 'L’aperçu a changé : relisez-le avant de confirmer');
  const [{ c }, p] = await Promise.all([load(userId), getFullProfile(userId)]);
  const next = withItem(p, c.items.find((i) => i.id === b.id)!);
  await prisma.$transaction(async (tx) => {
    if (!(await tx.equipmentSet.updateMany({ where: { userId, version: b.version }, data: { content: json({ ...c, currentId: b.id }), version: { increment: 1 } } })).count) throw moved();
    await tx.profile.update({ where: { userId }, data: { mobilityModes: next.mobilityModes, sensitiveEnc: encryptJson(sensitiveSchema.parse(next.sensitive)) } });
  });
  const drafts = await prisma.plan.findMany({ where: { userId, status: 'DRAFT', date: { gt: new Date() } } });
  // Un brouillon qui ne se recalcule pas reste tel quel ; il l'est de toute façon à la validation.
  for (const d of drafts) await refreshDraft(userId, d).catch(() => undefined);
  return view(userId);
}

async function apply(userId: string, c: Content, op: Op, today: string): Promise<Content> {
  const gone = () => new HttpError(409, 'equipment_gone', 'Cet élément n’existe plus : rechargez la page');
  switch (op.op) {
    case 'item': {
      const { id, ...rest } = op.item;
      if (id && !c.items.some((i) => i.id === id)) throw gone();
      if (!id && c.items.length >= MAX.items) throw new HttpError(409, 'too_many', `Au plus ${MAX.items} équipements`);
      if (c.items.some((i) => i.id !== id && i.name.toLowerCase() === rest.name.toLowerCase())) throw new HttpError(409, 'item_exists', 'Un équipement porte déjà ce nom');
      if (rest.passageCm != null && rest.widthCm != null && rest.passageCm < rest.widthCm) throw new HttpError(422, 'passage_too_small', 'Le passage nécessaire ne peut pas être plus étroit que l’équipement');
      const item: Item = { id: id ?? randomUUID(), ...rest };
      return { ...c, items: id ? c.items.map((i) => (i.id === id ? item : i)) : [...c.items, item] };
    }
    case 'removeItem':
      if (!c.items.some((i) => i.id === op.id)) throw gone();
      return { ...c, items: c.items.filter((i) => i.id !== op.id), currentId: c.currentId === op.id ? null : c.currentId };
    case 'kit': {
      const kits = { ...c.kits };
      if (op.lines) kits[op.type] = [...new Set(op.lines)];
      else delete kits[op.type];
      return { ...c, kits };
    }
    case 'outing': {
      const { op: _, planId, ...patch } = op;
      if (!(await prisma.plan.count({ where: { id: planId, userId } }))) throw notFound('Plan');
      const old = c.outings.find((o) => o.planId === planId) ?? blank(planId);
      return { ...c, outings: [...c.outings.filter((o) => o.planId !== planId), { ...old, ...patch }].slice(-MAX.outings) };
    }
    case 'charge': {
      const { id, on, ...rest } = op.charge;
      if (id && !c.charges.some((x) => x.id === id)) throw gone();
      if (!id && c.charges.length >= MAX.charges) throw new HttpError(409, 'too_many', 'Effacez une ancienne prise avant d’en ajouter');
      await assertPlaceVisible(rest.placeId);
      if (on && on > today) throw new HttpError(422, 'future_fact', 'Cette date est dans le futur');
      if (rest.validUntil && rest.validUntil < (on ?? today)) throw new HttpError(422, 'bad_dates', 'La fin de validité est avant le jour de l’information');
      const charge = { id: id ?? randomUUID(), on: on ?? today, ...rest };
      return { ...c, charges: id ? c.charges.map((x) => (x.id === id ? charge : x)) : [...c.charges, charge] };
    }
    case 'removeCharge':
      if (!c.charges.some((x) => x.id === op.id)) throw gone();
      return { ...c, charges: c.charges.filter((x) => x.id !== op.id) };
  }
}
const blank = (planId: string): OutingNote => ({ planId, kit: null, done: [], homeKm: null, tripKm: null, siteKm: null, marginKm: null });

export async function change(userId: string, b: z.infer<typeof changeSchema>) {
  await assertNeedsConsent(userId);
  const [{ version, c }, p] = await Promise.all([load(userId), getFullProfile(userId)]);
  if (version !== b.version) throw moved();
  const content = json(await apply(userId, c, b.change, localDateStr(new Date(), p.timeZone)));
  if (!version) await prisma.equipmentSet.create({ data: { userId, content } }).catch((e: { code?: string }) => { throw e.code === 'P2002' ? moved() : e; });
  else if (!(await prisma.equipmentSet.updateMany({ where: { userId, version }, data: { content, version: { increment: 1 } } })).count) throw moved();
  return view(userId);
}

async function planOf(userId: string, id: string) {
  const plan = await prisma.plan.findFirst({ where: { id, userId } });
  if (!plan) throw notFound('Plan');
  return { plan, content: plan.content as unknown as PlanContent };
}

/** Préparer une sortie : liste, distance connue et manquante, recharge documentée. */
export async function outing(userId: string, planId: string) {
  const [{ version, c }, p, { plan, content }] = await Promise.all([load(userId), getFullProfile(userId), planOf(userId, planId)]);
  const item = current(c), n = c.outings.find((o) => o.planId === planId) ?? blank(planId), tz = p.timeZone;
  const start = new Date(content.window?.start ?? plan.date), end = content.window ? fmtHm(new Date(content.window.homeArrival), tz) : null;
  const type = n.kit ?? (end && (end >= '21:00' || end < '05:00') || fmtHm(start, tz) >= '18:30' ? 'evening' : 'short'), placeId = content.place && !content.place.virtualVenue ? content.place.placeId : null;
  const lines = kitLines(c, type, item), charges = placeId ? c.charges.filter((x) => x.placeId === placeId).map((x) => judgeCharge(x, localDateStr(start, tz), item)) : [];
  const ok = charges.filter((x) => x.state === 'ok');
  return {
    version, planId, title: plan.title, placeId, item: item && { id: item.id, name: item.name, kindText: KINDS[item.kind], charger: item.charger },
    kit: { type, label: KIT_LABEL[type], types: (Object.keys(KIT_LABEL) as KitType[]).map((t) => ({ type: t, label: KIT_LABEL[t] })), lines: lines.map((l) => ({ text: l, done: n.done.includes(l) })), left: lines.filter((l) => !n.done.includes(l)).length },
    distance: distance(content, n, item),
    charge: { state: ok.length ? 'ok' as const : 'unknown' as const, title: ok.length ? `Recharge documentée : ${ok.map((x) => x.label).join(', ')}` : 'Aucune recharge documentée sur place', points: charges },
  };
}

const journeyText = (j: Journey, tz: string) => {
  const ride = j.legs.find((l) => l.kind === 'ride'), at = (iso: string) => fmtHm(new Date(iso), tz).replace(':', ' h ');
  return ride?.kind === 'ride' ? `Départ à ${at(ride.departure)}, ligne ${ride.line}, arrêt ${ride.from.name}. Arrivée à ${at(j.arrival)}.` : `À pied ou en roulant, arrivée vers ${at(j.arrival)}.`;
};

/** Panne : contacts enregistrés, fiche minimale à relire, retours déjà connus. Rien n'est envoyé, aucune consigne de réparation. */
export async function breakdown(userId: string, planId?: string, now = new Date()) {
  const [{ c }, p, helpers] = await Promise.all([load(userId), getFullProfile(userId), prisma.helper.findMany({ where: { userId, phone: { not: null } }, orderBy: { createdAt: 'asc' } })]);
  const tz = p.timeZone, item = current(c);
  let found: Awaited<ReturnType<typeof planOf>> | null = planId ? await planOf(userId, planId) : null;
  if (!found) {
    const near = await prisma.plan.findMany({ where: { userId, status: 'CONFIRMED', date: { gt: new Date(+now - 24 * 36e5), lt: new Date(+now + 24 * 36e5) } }, orderBy: { date: 'asc' } });
    const live = near.map((plan) => ({ plan, content: plan.content as unknown as PlanContent })).find((x) => x.content.window && new Date(x.content.window.prepStart) <= now && new Date(x.content.window.homeArrival) >= now);
    found = live ?? null;
  }
  const t = found?.content.travel, returns: { title: string; text: string; past: boolean }[] = [];
  if (t?.method === 'calculated') {
    const add = (title: string, j: Journey | null | undefined) => {
      if (j && !returns.some((r) => r.text === journeyText(j, tz))) returns.push({ title, text: journeyText(j, tz), past: new Date(j.departure) < now });
    };
    add('Retour prévu', t.inbound);
    add('Dernier retour calculé', t.latestInbound);
  }
  const size = item && sizeText(item);
  const card = [
    { key: 'what', label: 'Ce qui se passe', text: `Mon équipement est en panne${item ? ` : ${KINDS[item.kind].toLowerCase()}` : ''}. J’ai besoin d’aide pour me déplacer ou rentrer.`, on: true },
    ...(size ? [{ key: 'size', label: 'Dimensions et poids', text: `Pour le transport : ${size}.`, on: true }] : []),
    ...(item?.model ? [{ key: 'model', label: 'Modèle', text: `Modèle : ${item.model}.`, on: false }] : []),
    ...(found?.content.place ? [{ key: 'place', label: 'Où je suis', text: `Je suis à ${found.content.place.name}, ${found.content.place.address}, ${found.content.place.city}.`, on: false }] : []),
    { key: 'name', label: 'Mon prénom', text: `Je m’appelle ${p.displayName}.`, on: false },
  ];
  return {
    item: item && { id: item.id, name: item.name, kindText: KINDS[item.kind] }, plan: found && { id: found.plan.id, title: found.plan.title },
    contacts: [
      ...(item?.provider ? [{ name: item.provider.name, role: 'Prestataire de l’équipement', phone: item.provider.phone, hours: item.provider.hours }] : []),
      ...helpers.map((h) => ({ name: h.name, role: 'Dans vos aides', phone: h.phone, hours: null })),
    ],
    card, returns, services: (t?.alternatives ?? []).map((a) => ({ name: a.name, phone: a.phone, details: a.details, source: a.source })),
    ask: item?.weightKg != null || size ? 'Avant de réserver un véhicule, demandez s’il peut prendre aussi votre équipement, avec son poids et ses dimensions.' : 'Avant de réserver un véhicule, demandez s’il peut prendre aussi votre équipement. Son poids et ses dimensions ne sont pas notés.',
    note: 'L’app ne commande pas votre équipement et ne donne pas de consigne de réparation. En danger immédiat, appelez le 112.',
  };
}
export const eraseEquipment = (tx: Tx, userId: string) => tx.equipmentSet.deleteMany({ where: { userId } });
export const equipmentExport = (userId: string) => prisma.equipmentSet.findUnique({ where: { userId }, omit: { userId: true } });
