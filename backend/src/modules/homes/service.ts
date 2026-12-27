import { randomUUID } from 'node:crypto';
import type { HomeListing, Prisma } from '@prisma/client';
import { z } from 'zod';
import { HttpError, notFound } from '../../lib/errors';
import { prisma, type Tx } from '../../lib/prisma';
import { daysBetween, fmtDayFr, fromLocalDateStr, LOCAL_DATE_RE, localDateStr } from '../../lib/tz';
import { toMm } from '../lodgings/service';
import { valueText } from '../lodgings/calc';
import { needsStepFree } from '../places/accessibility';
import { assertNeedsConsent } from '../profile/consent';
import { getFullProfile, type FullProfile } from '../profile/service';
import { assess, CATALOG, cm, criteriaOf, EMPTY_HOME, EMPTY_SEARCH, euros, monthly, priceFor, questionsFor, settingOf, SOURCES, type Criterion, type Fact, type Home, type Search, type Setting, type Source } from './calc';

/** Carnet privé de recherche de logement. Rien n'est envoyé au bailleur ; aucune adresse web n'est ouverte. */
const json = (v: unknown) => v as Prisma.InputJsonValue;
const MAX = { homes: 60, facts: 200, custom: 10, destinations: 6, works: 20 };

const label = (max = 80) => z.string().trim().min(1).max(max);
const text = (max: number) => z.string().trim().max(max).nullable().transform((t) => t || null);
const measure = z.object({ value: z.number().min(0).max(100_000), unit: z.enum(['cm', 'mm']) }).strict();
const cents = z.number().int().min(0).max(100_000_000).nullable();
const day = z.string().regex(LOCAL_DATE_RE).nullable();
const answer = z.union([measure, z.enum(['yes', 'no'])]);
const uuid = z.string().uuid();
const minutes = z.number().int().min(0).max(1440).nullable();

export const searchOpSchema = z.discriminatedUnion('op', [
  z.object({ op: z.literal('budget'), maxCents: cents, must: z.boolean() }).strict(),
  z.object({ op: z.literal('moveIn'), day }).strict(),
  z.object({ op: z.literal('margin'), value: measure }).strict(),
  z.object({ op: z.literal('criterion'), key: z.string().max(60), level: z.enum(['must', 'wish', 'ignored']).optional(), want: measure.nullable().optional() }).strict(),
  z.object({ op: z.literal('addCriterion'), label: label(), group: z.enum(['building', 'home']), kind: z.enum(['yes', 'min', 'max']), level: z.enum(['must', 'wish']), want: measure.nullable().default(null) }).strict(),
  z.object({ op: z.literal('removeCriterion'), key: z.string().max(60) }).strict(),
  z.object({ op: z.literal('destination'), id: uuid, label: label(60), maxMinutes: minutes, must: z.boolean() }).strict(),
  z.object({ op: z.literal('removeDestination'), id: uuid }).strict(),
]);
export const searchChangeSchema = z.object({ version: z.number().int().min(0), change: searchOpSchema }).strict();

const factSchema = z.object({ key: z.string().max(60), value: answer, source: z.enum(Object.keys(SOURCES) as [Source, ...Source[]]), by: text(80).default(null), note: text(300).default(null), on: day.default(null) }).strict();
/** Une réponse déjà lue dans l'annonce, que la personne a confirmée. */
const adFacts = z.array(z.object({ key: z.enum(['street_path', 'lift', 'shower']), value: z.enum(['yes', 'no']) }).strict()).max(3).default([]);
const infoSchema = z.object({ rentCents: cents, chargesCents: cents, depositCents: cents, availableFrom: day, floor: z.number().int().min(-3).max(80).nullable(), area: text(120) }).strict();
export const homeSchema = z.object({ clientId: uuid, name: label(80), ad: text(8000).default(null), info: infoSchema, adFacts }).strict();
export const homeOpSchema = z.discriminatedUnion('op', [
  z.object({ op: z.literal('info'), name: label(80), info: infoSchema }).strict(),
  z.object({ op: z.literal('status'), status: z.enum(['open', 'taken', 'dropped']) }).strict(),
  z.object({ op: z.literal('notes'), notes: text(4000) }).strict(),
  z.object({ op: z.literal('remark'), key: z.string().max(60), text: text(600) }).strict(),
  z.object({ op: z.literal('ad'), ad: text(8000) }).strict(),
  z.object({ op: z.literal('travel'), destinationId: uuid, travel: z.object({ minutes, stepFree: z.enum(['yes', 'no']).nullable(), how: text(200) }).strict().nullable() }).strict(),
  z.object({ op: z.literal('work'), id: uuid, label: label(120), key: z.string().max(60).nullable(), costCents: cents, ask: z.boolean() }).strict(),
  z.object({ op: z.literal('removeWork'), id: uuid }).strict(),
  z.object({ op: z.literal('addFact'), fact: factSchema }).strict(),
  z.object({ op: z.literal('aside'), factId: uuid, aside: z.boolean() }).strict(),
  z.object({ op: z.literal('removeFact'), factId: uuid }).strict(),
]);
export const homeChangeSchema = z.object({ version: z.number().int().positive(), change: homeOpSchema }).strict();
export const visitSchema = z.object({
  visitId: uuid,
  on: z.string().regex(LOCAL_DATE_RE),
  answers: z.array(z.object({ key: z.string().max(60), /** Libellé affiché pendant la visite, si le critère a été retiré depuis. */ label: label(), value: answer.nullable(), note: text(600).default(null) }).strict()).min(1).max(60),
}).strict();

// ─── Critères de recherche ───────────────────────────────────────

/** Point de départ d'après le profil ; la personne change ensuite chaque niveau. */
function startSearch(p: FullProfile): Search {
  const { minDoorWidthCm: door, maxStepCm: step } = p.sensitive, flat = needsStepFree(p);
  return {
    ...EMPTY_SEARCH,
    settings: Object.fromEntries(CATALOG.flatMap((k): [string, Setting][] => {
      const want = k.profile === 'door' && door != null ? door * 10 : k.profile === 'step' && step != null ? step * 10 : null;
      return want != null ? [[k.key, { level: 'must', want }]] : flat && (k.key === 'street_path' || k.key === 'lift') ? [[k.key, { level: 'must', want: null }]] : [];
    })),
  };
}
async function loadSearch(userId: string, p: FullProfile): Promise<{ version: number; s: Search }> {
  const row = await prisma.homeSearch.findUnique({ where: { userId } });
  return row ? { version: row.version, s: row.content as unknown as Search } : { version: 0, s: startSearch(p) };
}
const searchView = (version: number, s: Search) => ({
  version, budget: s.budget, budgetText: s.budget.maxCents == null ? null : `${euros(s.budget.maxCents)} par mois, charges comprises`, moveIn: s.moveIn, marginMm: s.marginMm, marginText: cm(s.marginMm), destinations: s.destinations,
  criteria: criteriaOf(s).map((k) => ({ key: k.key, group: k.group, kind: k.kind, label: k.label, custom: s.custom.some((x) => x.key === k.key), ...settingOf(s, k.key) })),
});
export async function getSearch(userId: string) {
  const { version, s } = await loadSearch(userId, await getFullProfile(userId));
  return searchView(version, s);
}
const WANT_FIRST = 'Choisissez d’abord votre mesure : sans elle, ce critère ne peut pas être indispensable.';
const criterion = (s: Search, key: string): Criterion => {
  const k = criteriaOf(s).find((x) => x.key === key);
  if (!k) throw new HttpError(422, 'unknown_criterion', 'Ce critère n’existe plus : rechargez vos critères');
  return k;
};
function applySearch(s: Search, op: z.infer<typeof searchOpSchema>): Search {
  switch (op.op) {
    case 'budget': return { ...s, budget: { maxCents: op.maxCents, must: op.must && op.maxCents != null } };
    case 'moveIn': return { ...s, moveIn: op.day };
    case 'margin': {
      const mm = toMm(op.value);
      if (mm > 500) throw new HttpError(422, 'check_unit', 'Une marge de plus de 50 cm semble impossible : vérifiez l’unité.');
      return { ...s, marginMm: mm };
    }
    case 'criterion': {
      const k = criterion(s, op.key), before = settingOf(s, op.key);
      if (op.want && k.kind === 'yes') throw new HttpError(422, 'bad_value', 'Ce critère se répond par oui ou non');
      const next = { level: op.level ?? before.level, want: op.want === undefined ? before.want : op.want === null ? null : toMm(op.want, asRoom(k)) };
      // Un indispensable mesuré sans repère ne pourrait jamais rien exclure : on le demande.
      if (next.level === 'must' && k.kind !== 'yes' && next.want == null) throw new HttpError(422, 'want_first', WANT_FIRST);
      return { ...s, settings: { ...s.settings, [op.key]: next } };
    }
    case 'addCriterion': {
      if (s.custom.length >= MAX.custom) throw new HttpError(409, 'too_many', `Au plus ${MAX.custom} critères ajoutés`);
      if (criteriaOf(s).some((k) => k.label.toLowerCase() === op.label.toLowerCase())) throw new HttpError(409, 'criterion_exists', 'Ce critère existe déjà');
      const key = `own:${randomUUID()}`;
      const k: Criterion = { key, group: op.group, kind: op.kind, label: op.label, question: op.kind === 'yes' ? `pouvez-vous confirmer ce point : ${op.label} ?` : `quelle est cette mesure, en cm : ${op.label} ?` };
      const want = op.want && op.kind !== 'yes' ? toMm(op.want) : null;
      if (op.level === 'must' && op.kind !== 'yes' && want == null) throw new HttpError(422, 'want_first', WANT_FIRST);
      return { ...s, custom: [...s.custom, k], settings: { ...s.settings, [key]: { level: op.level, want } } };
    }
    case 'removeCriterion': {
      if (!s.custom.some((k) => k.key === op.key)) throw new HttpError(422, 'not_custom', 'Ce critère ne se supprime pas : vous pouvez l’ignorer');
      const { [op.key]: _gone, ...settings } = s.settings;
      return { ...s, custom: s.custom.filter((k) => k.key !== op.key), settings };
    }
    case 'destination': {
      const d = { id: op.id, label: op.label, maxMinutes: op.maxMinutes, must: op.must }, known = s.destinations.some((x) => x.id === op.id);
      if (!known && s.destinations.length >= MAX.destinations) throw new HttpError(409, 'too_many', `Au plus ${MAX.destinations} destinations`);
      return { ...s, destinations: known ? s.destinations.map((x) => (x.id === op.id ? d : x)) : [...s.destinations, d] };
    }
    case 'removeDestination': return { ...s, destinations: s.destinations.filter((d) => d.id !== op.id) };
  }
}
export async function changeSearch(userId: string, b: z.infer<typeof searchChangeSchema>) {
  await assertNeedsConsent(userId);
  const { version, s } = await loadSearch(userId, await getFullProfile(userId));
  const moved = () => new HttpError(409, 'search_changed', 'Vos critères ont changé entre-temps : rechargez-les');
  if (version !== b.version) throw moved();
  const content = json(applySearch(s, b.change));
  if (version === 0) {
    try {
      await prisma.homeSearch.create({ data: { userId, content } });
    } catch (e) {
      if ((e as { code?: string }).code === 'P2002') throw moved();
      throw e;
    }
  } else if (!(await prisma.homeSearch.updateMany({ where: { userId, version }, data: { content, version: { increment: 1 } } })).count) throw moved();
  return getSearch(userId);
}

// ─── Logements ───────────────────────────────────────────────────

const asRoom = (k: Criterion) => ({ ...k, scope: 'building' as const });
const homeOf = (h: Pick<HomeListing, 'content'>): Home => ({ ...EMPTY_HOME, ...(h.content as unknown as Partial<Home>) });
export async function own(userId: string, id: string) {
  const h = await prisma.homeListing.findFirst({ where: { id, userId } });
  if (!h) throw notFound('Logement');
  return h;
}
const floorText = (n: number | null) => (n == null ? null : n === 0 ? 'Rez-de-chaussée' : n < 0 ? `Sous-sol ${-n}` : n === 1 ? '1er étage' : `${n}e étage`);

function view(row: HomeListing, s: Search, p: FullProfile, now = new Date()) {
  const tz = p.timeZone, today = localDateStr(now, tz), h = homeOf(row), a = assess(s, h, today, daysBetween);
  const dayText = (d: string) => fmtDayFr(fromLocalDateStr(d, tz), tz);
  const costs = h.works.filter((w) => w.costCents != null).reduce((n, w) => n + w.costCents!, 0), unpriced = h.works.filter((w) => w.costCents == null).length;
  return {
    id: row.id, name: row.name, version: row.version, updatedAt: row.updatedAt, status: h.status, ad: h.ad, area: h.area, floor: h.floor, floorText: floorText(h.floor), money: h.money, monthlyText: a.month.text, monthlyCents: a.month.cents, monthlyComplete: a.month.complete, depositText: h.money.depositCents == null ? null : euros(h.money.depositCents),
    availableFrom: h.availableFrom, availableText: h.availableFrom == null ? 'Date inconnue' : h.availableFrom <= today ? 'Libre maintenant, d’après l’information notée' : `Libre à partir du ${dayText(h.availableFrom)}`,
    verdict: a.verdict, blocked: a.blocked, toCheck: a.toCheck, less: a.less, price: a.price, rows: a.rows, travels: a.travels,
    facts: h.facts.map((f) => ({ ...f, text: valueText(f), sourceText: SOURCES[f.source], dayText: dayText(f.on), old: daysBetween(f.on, today) > 180 })),
    works: h.works.map((w) => ({ ...w, costText: w.costCents == null ? null : euros(w.costCents), about: w.key ? (criteriaOf(s).find((k) => k.key === w.key)?.label ?? null) : null })),
    worksText: h.works.length ? [costs ? `${euros(costs)} notés` : null, unpriced ? `${unpriced} sans prix` : null].filter(Boolean).join(', ') : null,
    notes: h.notes, visits: h.visits.map((v) => ({ ...v, dayText: dayText(v.on) })), ...questionsFor(h, a),
    note: 'Carnet privé : le bailleur ne le voit pas. Une information peut être fausse ou avoir changé.',
  };
}
export type View = ReturnType<typeof view>;
export async function getHome(userId: string, id: string) {
  const p = await getFullProfile(userId), [row, { s }] = await Promise.all([own(userId, id), loadSearch(userId, p)]);
  return view(row, s, p);
}

const RANK = { ok: 0, to_check: 1, blocked: 2 };
export async function list(userId: string, maxCents: number | null) {
  const p = await getFullProfile(userId), { version, s } = await loadSearch(userId, p);
  const rows = await prisma.homeListing.findMany({ where: { userId }, orderBy: { createdAt: 'asc' } });
  const all = rows.map((r) => ({ v: view(r, s, p), money: homeOf(r).money }));
  const fits = (m: Home['money']) => maxCents == null || priceFor(m, maxCents) !== 'over';
  const brief = ({ v, money }: (typeof all)[number]) => ({
    id: v.id, name: v.name, area: v.area, floorText: v.floorText, status: v.status, verdict: v.verdict, monthlyText: v.monthlyText, monthlyCents: v.monthlyCents, availableText: v.availableText, blocked: v.blocked, toCheck: v.toCheck, less: v.less, worksText: v.worksText, questions: v.questions.length, visited: v.visits.at(-1)?.dayText ?? null,
    // Filtre demandé, mais montant incomplet : gardé dans la liste, et dit.
    priceUnknown: maxCents != null && priceFor(money, maxCents) === 'unknown',
  });
  const items = all.filter((x) => fits(x.money)).map(brief).sort((a, b) => Number(a.status !== 'open') - Number(b.status !== 'open') || RANK[a.verdict] - RANK[b.verdict] || (a.monthlyCents ?? Infinity) - (b.monthlyCents ?? Infinity));
  return { search: searchView(version, s), items, hidden: all.length - items.length };
}

const adFact = (key: string, value: 'yes' | 'no', on: string): Fact => ({ id: randomUUID(), key, value, given: null, source: 'ad', by: null, note: null, on, aside: false });
const infoOf = ({ rentCents, chargesCents, depositCents, ...rest }: z.infer<typeof infoSchema>) => ({ ...rest, money: { rentCents, chargesCents, depositCents } });
export async function create(userId: string, b: z.infer<typeof homeSchema>) {
  await assertNeedsConsent(userId);
  const where = { userId_clientId: { userId, clientId: b.clientId } };
  let row = await prisma.homeListing.findUnique({ where });
  if (!row) {
    if ((await prisma.homeListing.count({ where: { userId } })) >= MAX.homes) throw new HttpError(409, 'too_many', 'Supprimez un ancien logement avant d’en ajouter');
    const today = localDateStr(new Date(), (await getFullProfile(userId)).timeZone);
    const content: Home = { ...EMPTY_HOME, ...infoOf(b.info), ad: b.ad, facts: b.adFacts.map((f) => adFact(f.key, f.value, today)) };
    try {
      row = await prisma.homeListing.create({ data: { userId, clientId: b.clientId, name: b.name, content: json(content) } });
    } catch (e) {
      if ((e as { code?: string }).code !== 'P2002') throw e;
      row = await prisma.homeListing.findUniqueOrThrow({ where });
    }
  }
  return getHome(userId, row.id);
}

function factOf(k: Criterion, f: { value: z.infer<typeof answer>; source: Source; by: string | null; note: string | null; on: string }): Fact {
  const number = typeof f.value === 'object';
  if (number !== (k.kind !== 'yes')) throw new HttpError(422, 'bad_value', 'Cette réponse ne convient pas à ce critère', { key: k.key });
  if (number && f.source === 'photo') throw new HttpError(422, 'photo_measure', 'Une photo ne suffit pas pour une mesure. Demandez-la, ou mesurez sur place.');
  let value: Fact['value'];
  try {
    value = typeof f.value === 'object' ? toMm(f.value, asRoom(k)) : f.value;
  } catch (e) {
    throw e instanceof HttpError ? new HttpError(e.status, e.code, `${k.label}. ${e.message}`, { key: k.key }) : e;
  }
  return { ...f, id: randomUUID(), key: k.key, value, given: typeof f.value === 'object' ? f.value : null, aside: false };
}

function apply(h: Home, op: z.infer<typeof homeOpSchema>, head: { name: string }, s: Search, today: string): Home {
  const mine = (id: string) => {
    if (!h.facts.some((f) => f.id === id)) throw new HttpError(409, 'fact_gone', 'Cette information n’existe plus : rechargez la fiche');
  };
  switch (op.op) {
    case 'info': head.name = op.name; return { ...h, ...infoOf(op.info) };
    case 'status': return { ...h, status: op.status };
    case 'notes': return { ...h, notes: op.notes };
    case 'ad': return { ...h, ad: op.ad };
    case 'remark': {
      const { [op.key]: _old, ...rest } = h.remarks;
      if (op.text) criterion(s, op.key);
      return { ...h, remarks: op.text ? { ...rest, [op.key]: op.text } : rest };
    }
    case 'travel': {
      if (!s.destinations.some((d) => d.id === op.destinationId)) throw new HttpError(409, 'destination_gone', 'Cette destination n’existe plus : rechargez la fiche');
      const { [op.destinationId]: _old, ...rest } = h.travels;
      return { ...h, travels: op.travel ? { ...rest, [op.destinationId]: { ...op.travel, on: today } } : rest };
    }
    case 'work': {
      const { op: _op, ...w } = op, known = h.works.some((x) => x.id === op.id);
      if (op.key) criterion(s, op.key);
      if (!known && h.works.length >= MAX.works) throw new HttpError(409, 'too_many', `Au plus ${MAX.works} travaux`);
      return { ...h, works: known ? h.works.map((x) => (x.id === op.id ? w : x)) : [...h.works, w] };
    }
    case 'removeWork': return { ...h, works: h.works.filter((w) => w.id !== op.id) };
    case 'addFact': {
      const on = op.fact.on ?? today;
      if (on > today) throw new HttpError(422, 'future_fact', 'Cette date est dans le futur');
      if (h.facts.length >= MAX.facts) throw new HttpError(409, 'too_many', 'Retirez d’anciennes informations avant d’en ajouter');
      return { ...h, facts: [...h.facts, factOf(criterion(s, op.fact.key), { ...op.fact, on })] };
    }
    case 'aside': mine(op.factId); return { ...h, facts: h.facts.map((f) => (f.id === op.factId ? { ...f, aside: op.aside } : f)) };
    case 'removeFact': mine(op.factId); return { ...h, facts: h.facts.filter((f) => f.id !== op.factId) };
  }
}
export async function change(userId: string, id: string, b: z.infer<typeof homeChangeSchema>) {
  await assertNeedsConsent(userId);
  const p = await getFullProfile(userId), [row, { s }] = await Promise.all([own(userId, id), loadSearch(userId, p)]);
  const moved = () => new HttpError(409, 'home_changed', 'Cette fiche a changé entre-temps : rechargez-la');
  if (row.version !== b.version) throw moved();
  const head = { name: row.name }, content = apply(homeOf(row), b.change, head, s, localDateStr(new Date(), p.timeZone));
  if (!(await prisma.homeListing.updateMany({ where: { id, userId, version: b.version }, data: { ...head, content: json(content), version: { increment: 1 } } })).count) throw moved();
  return getHome(userId, id);
}

/** Réponses d'une visite, souvent notées sans réseau : ajoutées à la fiche même si elle a changé entre-temps, une seule fois. */
export async function visit(userId: string, id: string, b: z.infer<typeof visitSchema>) {
  await assertNeedsConsent(userId);
  const p = await getFullProfile(userId), today = localDateStr(new Date(), p.timeZone);
  if (b.on > today) throw new HttpError(422, 'future_fact', 'Cette date est dans le futur');
  for (let i = 0; i < 4; i++) {
    const [row, { s }] = await Promise.all([own(userId, id), loadSearch(userId, p)]), h = homeOf(row);
    if (h.visits.some((v) => v.id === b.visitId)) return view(row, s, p);
    const known = new Map(criteriaOf(s).map((k) => [k.key, k])), remarks = { ...h.remarks }, lost: string[] = [], added: Fact[] = [];
    for (const a of b.answers) {
      const k = known.get(a.key);
      if (k && a.value !== null) added.push(factOf(k, { value: a.value, source: typeof a.value === 'object' ? 'measured' : 'seen', by: null, note: null, on: b.on }));
      if (k && a.note) remarks[a.key] = a.note;
      // Critère retiré pendant la visite : la réponse reste lisible dans les notes.
      if (!k) lost.push(`${a.label} : ${[a.value === null ? null : typeof a.value === 'object' ? `${String(a.value.value).replace('.', ',')} ${a.value.unit}` : a.value === 'yes' ? 'oui' : 'non', a.note].filter(Boolean).join('. ')}`);
    }
    if (h.facts.length + added.length > MAX.facts) throw new HttpError(409, 'too_many', 'Retirez d’anciennes informations avant d’en ajouter');
    const now = new Set(added.map((f) => f.key));
    // Vu sur place : ce que disaient l'annonce ou une photo est mis de côté, jamais effacé.
    const facts = [...h.facts.map((f) => (now.has(f.key) && (f.source === 'ad' || f.source === 'photo') ? { ...f, aside: true } : f)), ...added];
    const notes = lost.length ? [h.notes, ...lost].filter(Boolean).join('\n').slice(0, 4000) : h.notes;
    const content: Home = { ...h, facts, remarks, notes, visits: [...h.visits, { id: b.visitId, on: b.on, answers: b.answers.length }] };
    const done = await prisma.homeListing.updateMany({ where: { id, userId, version: row.version }, data: { content: json(content), version: { increment: 1 } } });
    if (done.count) return getHome(userId, id);
  }
  throw new HttpError(409, 'home_changed', 'Cette fiche change en ce moment : réessayez');
}

export async function eraseHomes(tx: Tx, userId: string) {
  await tx.homeListing.deleteMany({ where: { userId } });
  await tx.homeSearch.deleteMany({ where: { userId } });
}
export const homesExport = async (userId: string) => ({ search: await prisma.homeSearch.findUnique({ where: { userId }, omit: { userId: true } }), homes: await prisma.homeListing.findMany({ where: { userId }, omit: { userId: true } }) });
