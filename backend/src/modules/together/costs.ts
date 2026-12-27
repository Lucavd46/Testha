// F27 : frais d'une sortie de groupe. Seules les personnes des comptes et l'organisateur voient les montants.
// Le plafond et les frais personnels sont à part, visibles par leur auteur seul.
import { randomUUID } from 'node:crypto';
import { Router, type Request } from 'express';
import { z } from 'zod';
import type { Prisma } from '@prisma/client';
import { type Tx, prisma } from '../../lib/prisma';
import { uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import { LOCAL_DATE_RE, localDateStr } from '../../lib/tz';
import { getFullProfile } from '../profile/service';
import { assertParticipant, duplicateConflict, groupAccess, groupUnavailable, serial, snapshot, type GroupAccess } from './core';
import { balances, balancesOf, CURRENCIES, EMPTY, equalShares, last, money, settle, sum, totals, type Balance, type Expense, type Ledger, type Person, type Revision, type Share } from './costCalc';

export const costsRouter = Router();
const id = (req: Request, name = 'id') => z.string().uuid().parse(req.params[name]);
const uuid = z.string().uuid();
const cents = z.number().int().min(1).max(100_000_000);
const currency = z.enum(CURRENCIES);
const reason = z.string().trim().max(200).nullable().default(null).transform((t) => t || null);

export const expenseSchema = z.object({
  kind: z.enum(['planned', 'actual']),
  label: z.string().trim().min(1).max(100),
  cents, currency,
  original: z.object({ cents, currency }).strict().nullable().default(null),
  payerId: uuid.nullable().default(null),
  mode: z.enum(['equal', 'custom']),
  /** Personnes concernées. `cents` seulement pour des montants choisis ; une personne exonérée ne paie rien. */
  shares: z.array(z.object({ personId: uuid, cents: z.number().int().min(0).max(100_000_000).nullable().default(null), exempt: z.boolean().default(false) }).strict()).min(1).max(40),
}).strict();
export const costOpSchema = z.discriminatedUnion('op', [
  /** Ouvrir les comptes : avec les personnes choisies, moi compris. */
  z.object({ op: z.literal('start'), memberIds: z.array(uuid).max(30) }).strict(),
  z.object({ op: z.literal('addMember'), memberId: uuid }).strict(),
  z.object({ op: z.literal('addGuest'), id: uuid, label: z.string().trim().min(1).max(40) }).strict(),
  z.object({ op: z.literal('leave'), personId: uuid }).strict(),
  z.object({ op: z.literal('return'), personId: uuid }).strict(),
  z.object({ op: z.literal('expense'), id: uuid, expense: expenseSchema }).strict(),
  /** `n` : la version lue. Une correction ajoute une version, l'ancienne reste lisible. */
  z.object({ op: z.literal('correct'), id: uuid, n: z.number().int().positive(), expense: expenseSchema, reason }).strict(),
  z.object({ op: z.literal('cancel'), id: uuid, n: z.number().int().positive(), reason }).strict(),
  z.object({ op: z.literal('payment'), id: uuid, fromId: uuid, toId: uuid, cents, currency, on: z.string().regex(LOCAL_DATE_RE) }).strict(),
  z.object({ op: z.literal('confirmPayment'), id: uuid }).strict(),
  z.object({ op: z.literal('cancelPayment'), id: uuid }).strict(),
  /** `rev` : les comptes lus. S'ils ont changé, il faut les relire avant d'approuver. */
  z.object({ op: z.literal('approve'), rev: z.number().int().min(0) }).strict(),
]);
export const costChangeSchema = z.object({ change: costOpSchema }).strict();
export const costPreviewSchema = z.object({ expense: expenseSchema, id: uuid.nullable().default(null) }).strict();
export const costPrivateSchema = z.object({
  capCents: z.number().int().min(0).max(100_000_000).nullable(),
  items: z.array(z.object({ id: uuid, label: z.string().trim().min(1).max(80), cents, currency }).strict()).max(30),
}).strict();
type Private = z.infer<typeof costPrivateSchema>;
type Op = z.infer<typeof costOpSchema>;
const MAX = { people: 40, expenses: 100, payments: 100, revisions: 30 };
const json = (v: unknown) => v as Prisma.InputJsonValue;
const refuse = (code: string, message: string, status = 422) => new HttpError(status, code, message);

// ── Accès ──
async function open(tx: Tx, req: Request) {
  const a = await groupAccess(tx, uid(req), id(req));
  const outing = await tx.togetherGroupOuting.findFirst({ where: { id: id(req, 'outingId'), groupId: a.group.id }, select: { id: true, title: true, startAt: true, cancelledAt: true, rsvps: { where: { decision: 'GOING' }, select: { memberId: true } }, ledger: true } });
  if (!outing) throw groupUnavailable();
  const l = outing.ledger ? { ...EMPTY, ...(outing.ledger.content as unknown as Ledger) } : EMPTY;
  const me = l.people.find((p) => p.memberId === a.own.id) ?? null;
  return { a, outing, l, me, sees: !!me || a.isOwner };
}
type Opened = Awaited<ReturnType<typeof open>>;
const actives = (a: GroupAccess) => a.group.members.filter((m) => m.joinedAt);
const memberName = (a: GroupAccess, memberId: string | null) => actives(a).find((m) => m.id === memberId)?.profile.alias ?? null;
/** Nom relu dans le groupe. Après un départ, il ne reste qu'un numéro : les montants, eux, ne bougent pas. */
function namer({ a, l }: Pick<Opened, 'a' | 'l'>) {
  const gone = l.people.filter((p) => !p.guest && !memberName(a, p.memberId));
  const name = (personId: string): string => {
    const p = l.people.find((x) => x.id === personId);
    if (!p) return 'Personne inconnue';
    if (p.guest) return p.guest.label;
    return memberName(a, p.memberId) ?? `Personne partie ${gone.indexOf(p) + 1}`;
  };
  return name;
}

/** Parts d'une dépense, ou la raison du refus. Aucun centime n'est ajouté ni perdu. */
function sharesOf(l: Ledger, e: z.infer<typeof expenseSchema>, keep: ReadonlySet<string>): Share[] {
  const asked = new Map(e.shares.map((s) => [s.personId, s]));
  if (asked.size !== e.shares.length) throw refuse('share_twice', 'Une personne est citée deux fois');
  // Ordre des comptes, jamais celui de l'envoi : le même calcul pour tout le monde.
  const people = l.people.filter((p) => asked.has(p.id));
  if (people.length !== asked.size) throw refuse('person_gone', 'Une personne n’est plus dans ces comptes : rechargez-les', 409);
  const left = people.find((p) => p.out && !keep.has(p.id));
  if (left) throw refuse('person_out', 'Une personne s’est retirée des prochaines dépenses : elle ne peut pas être ajoutée');
  const exempt = new Set(e.shares.filter((s) => s.exempt).map((s) => s.personId));
  if (exempt.size === people.length) throw refuse('nobody_pays', 'Au moins une personne doit participer');
  if (e.mode === 'equal') return equalShares(e.cents, people.map((p) => p.id), exempt);
  const shares = people.map((p) => ({ personId: p.id, cents: exempt.has(p.id) ? 0 : (asked.get(p.id)!.cents ?? 0), exempt: exempt.has(p.id) }));
  const gap = e.cents - sum(shares.map((s) => s.cents));
  if (gap) throw refuse('shares_gap', gap > 0 ? `Il manque ${money(gap, e.currency)} dans les parts` : `Les parts dépassent le total de ${money(-gap, e.currency)}`);
  return shares;
}
function revisionOf(l: Ledger, e: z.infer<typeof expenseSchema>, n: number, by: string, why: string | null, keep: ReadonlySet<string>, at: string): Revision {
  if (e.kind === 'actual' && !e.payerId) throw refuse('payer_needed', 'Indiquez qui a payé');
  if (e.payerId && !l.people.some((p) => p.id === e.payerId && !p.guest)) throw refuse('payer_unknown', 'La personne qui a payé doit faire partie des comptes');
  if (e.original && e.original.currency === e.currency) throw refuse('same_currency', 'Le montant d’origine est dans la même devise');
  return { n, kind: e.kind, label: e.label, cents: e.cents, currency: e.currency, original: e.original, payerId: e.kind === 'actual' ? e.payerId : null, mode: e.mode, shares: sharesOf(l, e, keep), by, at, reason: why };
}
const same = (a: Revision, b: Revision) => {
  const pick = ({ kind, label, cents: c, currency: x, original, payerId, mode, shares }: Revision) => JSON.stringify([kind, label, c, x, original && [original.cents, original.currency], payerId, mode, shares.map((s) => [s.personId, s.cents, s.exempt])]);
  return pick(a) === pick(b);
};

function apply({ a, l, me }: Opened, op: Op, now: Date, today: string): Ledger {
  const at = now.toISOString(), by = a.own.id;
  if (op.op === 'start') {
    // Rejouée : les comptes existent déjà, rien ne change.
    if (l.people.length) return l;
    const wanted = new Set([a.own.id, ...op.memberIds]), list = actives(a).filter((m) => wanted.has(m.id));
    if (list.length !== wanted.size) throw refuse('member_gone', 'Une personne n’est plus dans le groupe : rechargez la page', 409);
    return { ...l, rev: 1, people: list.map((m): Person => ({ id: randomUUID(), memberId: m.id, guest: null, out: false })) };
  }
  if (!l.people.length) throw refuse('not_started', 'Les comptes ne sont pas encore ouverts', 409);
  const person = (personId: string) => {
    const p = l.people.find((x) => x.id === personId);
    if (!p) throw refuse('person_gone', 'Cette personne n’est plus dans ces comptes : rechargez-les', 409);
    return p;
  };
  const expense = (expenseId: string) => {
    const e = l.expenses.find((x) => x.id === expenseId);
    if (!e) throw notFound('Dépense');
    return e;
  };
  const mayEdit = (e: Expense) => {
    if (!a.isOwner && e.revisions[0].by !== by) throw refuse('not_yours', 'Seules la personne qui a noté cette dépense et l’organisateur peuvent la corriger', 403);
  };
  /** Un solde peut changer : les accords donnés restent écrits, mais valent pour les comptes d'avant. Une prévision n'y touche pas. */
  const changed = (next: Partial<Ledger>, real = true): Ledger => ({ ...l, ...next, rev: l.rev + (real ? 1 : 0) });
  const swap = (e: Expense) => l.expenses.map((x) => (x.id === e.id ? e : x));
  const full = () => { if (l.people.length >= MAX.people) throw refuse('too_many', `Au plus ${MAX.people} personnes`, 409); };
  // L'organisateur peut lire et corriger sans participer ; pour le reste, il faut être dans les comptes.
  const mine = () => { if (!me) throw refuse('not_in', 'Ajoutez-vous d’abord à ces comptes', 409); return me; };
  switch (op.op) {
    case 'addMember': {
      if (l.people.some((p) => p.memberId === op.memberId)) return l;
      if (!actives(a).some((m) => m.id === op.memberId)) throw refuse('member_gone', 'Cette personne n’est plus dans le groupe', 409);
      full();
      return { ...l, people: [...l.people, { id: randomUUID(), memberId: op.memberId, guest: null, out: false }] };
    }
    case 'addGuest': {
      const known = l.people.find((p) => p.id === op.id);
      if (known) {
        if (known.guest?.label !== op.label || known.guest.sponsorId !== me?.id) throw duplicateConflict();
        return l;
      }
      full();
      return { ...l, people: [...l.people, { id: op.id, memberId: null, guest: { label: op.label, sponsorId: mine().id }, out: false }] };
    }
    case 'leave':
    case 'return': {
      const p = person(op.personId);
      if (!a.isOwner && p.id !== me?.id && p.guest?.sponsorId !== me?.id) throw refuse('not_yours', 'Chacun se retire soi-même. L’organisateur peut aussi le faire.', 403);
      return { ...l, people: l.people.map((x) => (x.id === p.id ? { ...x, out: op.op === 'leave' } : x)) };
    }
    case 'expense': {
      const known = l.expenses.find((e) => e.id === op.id);
      const r = revisionOf(l, op.expense, 1, by, null, known ? new Set(known.revisions[0].shares.map((s) => s.personId)) : new Set(), at);
      if (known) {
        // Même demande rejouée : rien de plus. Un autre contenu : refus, jamais d'écrasement.
        if (known.revisions[0].by !== by || !same(known.revisions[0], r)) throw duplicateConflict();
        return l;
      }
      if (l.expenses.length >= MAX.expenses) throw refuse('too_many', `Au plus ${MAX.expenses} dépenses`, 409);
      return changed({ expenses: [...l.expenses, { id: op.id, revisions: [r], cancelled: null }] }, r.kind === 'actual');
    }
    case 'correct': {
      const e = expense(op.id), prev = last(e);
      mayEdit(e);
      const r = revisionOf(l, op.expense, prev.n + 1, by, op.reason, new Set(prev.shares.map((s) => s.personId)), at);
      if (same(prev, r)) return l;
      if (e.cancelled) throw refuse('expense_cancelled', 'Cette dépense a été annulée', 409);
      if (prev.n !== op.n) throw refuse('expense_changed', 'Cette dépense a été corrigée entre-temps : relisez-la', 409);
      if (e.revisions.length >= MAX.revisions) throw refuse('too_many', 'Trop de corrections : annulez cette dépense et notez-en une nouvelle', 409);
      return changed({ expenses: swap({ ...e, revisions: [...e.revisions, r] }) }, r.kind === 'actual' || prev.kind === 'actual');
    }
    case 'cancel': {
      const e = expense(op.id);
      mayEdit(e);
      if (e.cancelled) return l;
      if (last(e).n !== op.n) throw refuse('expense_changed', 'Cette dépense a été corrigée entre-temps : relisez-la', 409);
      return changed({ expenses: swap({ ...e, cancelled: { by, at, reason: op.reason } }) }, last(e).kind === 'actual');
    }
    case 'payment': {
      const { op: _op, ...p } = op, known = l.payments.find((x) => x.id === op.id);
      if (known) {
        if (known.by !== by || known.fromId !== p.fromId || known.toId !== p.toId || known.cents !== p.cents || known.currency !== p.currency || known.on !== p.on) throw duplicateConflict();
        return l;
      }
      if (person(p.fromId).guest || person(p.toId).guest || p.fromId === p.toId) throw refuse('bad_payment', 'Choisissez deux personnes différentes des comptes');
      if (me?.id !== p.fromId && me?.id !== p.toId) throw refuse('not_yours', 'Notez seulement un remboursement que vous avez fait ou reçu', 403);
      if (p.on > today) throw refuse('future_payment', 'Cette date est dans le futur');
      if (l.payments.length >= MAX.payments) throw refuse('too_many', `Au plus ${MAX.payments} remboursements`, 409);
      // Noté par la personne qui le reçoit : il est confirmé d'office.
      const confirmed = me.id === p.toId, payments = [...l.payments, { ...p, by, at, confirmed, cancelled: null }];
      return confirmed ? changed({ payments }) : { ...l, payments };
    }
    case 'confirmPayment': {
      const p = l.payments.find((x) => x.id === op.id);
      if (!p) throw notFound('Remboursement');
      // La personne est partie : l'organisateur peut confirmer pour que les comptes se ferment.
      const absent = !memberName(a, person(p.toId).memberId);
      if (p.toId !== me?.id && !(absent && a.isOwner)) throw refuse('not_yours', 'Seule la personne qui reçoit peut confirmer', 403);
      if (p.confirmed || p.cancelled) return l;
      return changed({ payments: l.payments.map((x) => (x.id === p.id ? { ...x, confirmed: true } : x)) });
    }
    case 'cancelPayment': {
      const p = l.payments.find((x) => x.id === op.id);
      if (!p) throw notFound('Remboursement');
      if (me?.id !== p.fromId && me?.id !== p.toId) throw refuse('not_yours', 'Seules les deux personnes concernées peuvent annuler ce remboursement', 403);
      if (p.cancelled) return l;
      const payments = l.payments.map((x) => (x.id === p.id ? { ...x, cancelled: { by, at } } : x));
      return p.confirmed ? changed({ payments }) : { ...l, payments };
    }
    case 'approve': {
      const p = mine();
      if (op.rev !== l.rev) throw refuse('costs_changed', 'Les comptes ont changé depuis votre lecture : relisez-les avant d’approuver', 409);
      if (l.approvals.some((x) => x.personId === p.id && x.rev === l.rev)) return l;
      return { ...l, approvals: [...l.approvals.filter((x) => x.personId !== p.id), { personId: p.id, rev: l.rev, at, balances: balancesOf(balances(l), p.id) }] };
    }
  }
}

// ── Réponses ──
const amounts = (list: Balance[]) => list.map((b) => ({ ...b, text: money(b.cents, b.currency) }));
/** Pseudos des personnes qui lisent ces montants : montrés avant toute validation. */
const audience = ({ a, l }: Pick<Opened, 'a' | 'l'>, extra: string[] = []) =>
  actives(a).filter((m) => m.profileId === a.group.ownerId || extra.includes(m.id) || l.people.some((p) => p.memberId === m.id)).map((m) => m.profile.alias);
const balanceText = (list: Balance[], own: boolean) => list.length ? list.map((b) => `${b.cents < 0 ? (own ? 'vous devez' : 'doit') : own ? 'on vous doit' : 'doit recevoir'} ${money(Math.abs(b.cents), b.currency)}`).join(', ') : 'à jour';

function view(o: Opened, mine: Private | null) {
  const { a, l, me, outing, sees } = o, name = namer(o);
  const head = { outingId: outing.id, title: outing.title, startAt: outing.startAt, canWrite: a.own.role !== 'READER', started: l.people.length > 0, sees, private: mine && { ...mine, items: mine.items.map((i) => ({ ...i, text: money(i.cents, i.currency) })), capText: mine.capCents == null ? null : money(mine.capCents, 'EUR') } };
  // Hors des comptes : leur existence et le nombre de personnes, aucun montant.
  if (!sees) return { ...head, people: [], count: l.people.length, members: [], audience: audience(o) };
  const all = balances(l), who = (memberId: string) => memberName(a, memberId) ?? 'Une personne partie';
  const revision = (r: Revision) => ({
    n: r.n, kind: r.kind, label: r.label, cents: r.cents, currency: r.currency, text: money(r.cents, r.currency), originalText: r.original && money(r.original.cents, r.original.currency), original: r.original,
    payerId: r.payerId, payer: r.payerId && name(r.payerId), mode: r.mode, by: who(r.by), at: r.at, reason: r.reason,
    shares: r.shares.map((s) => ({ ...s, name: name(s.personId), text: s.exempt ? 'exonéré·e' : money(s.cents, r.currency) })),
  });
  const approval = me && l.approvals.find((x) => x.personId === me.id);
  const now = me ? balancesOf(all, me.id) : [];
  // Mon plafond, comparé à mes propres frais : calculé pour moi seul, jamais transmis.
  const own = me ? sum(l.expenses.filter((e) => !e.cancelled).flatMap((e) => (last(e).currency === 'EUR' ? last(e).shares.filter((s) => s.personId === me.id || l.people.find((p) => p.id === s.personId)?.guest?.sponsorId === me.id).map((s) => s.cents) : []))) : 0;
  const spent = own + sum((mine?.items ?? []).filter((i) => i.currency === 'EUR').map((i) => i.cents));
  return {
    ...head, rev: l.rev, count: l.people.length, meId: me?.id ?? null, isOwner: a.isOwner, audience: audience(o),
    cap: mine?.capCents == null ? null : { spentText: money(spent, 'EUR'), over: spent > mine.capCents, gapText: money(Math.abs(mine.capCents - spent), 'EUR') },
    people: l.people.map((p) => ({
      id: p.id, name: name(p.id), me: p.id === me?.id, guest: !!p.guest, sponsor: p.guest && name(p.guest.sponsorId), out: p.out, gone: !p.guest && !memberName(a, p.memberId),
      canLeave: a.isOwner || p.id === me?.id || (!!me && p.guest?.sponsorId === me.id),
      balances: p.guest ? [] : amounts(balancesOf(all, p.id)), balanceText: p.guest ? `à la charge de ${name(p.guest.sponsorId)}` : balanceText(balancesOf(all, p.id), p.id === me?.id),
      approved: l.approvals.find((x) => x.personId === p.id) ? (l.approvals.find((x) => x.personId === p.id)!.rev === l.rev ? 'now' : 'before') : null,
    })),
    /** Membres que l'on peut ajouter : ils verront alors tous ces montants. */
    members: actives(a).filter((m) => !l.people.some((p) => p.memberId === m.id)).map((m) => ({ id: m.id, name: m.profile.alias })),
    expenses: l.expenses.map((e) => ({ id: e.id, canEdit: a.isOwner || e.revisions[0].by === a.own.id, cancelled: e.cancelled && { by: who(e.cancelled.by), at: e.cancelled.at, reason: e.cancelled.reason }, current: revision(last(e)), history: e.revisions.slice(0, -1).map(revision) })),
    payments: l.payments.map((p) => ({ id: p.id, fromId: p.fromId, toId: p.toId, from: name(p.fromId), to: name(p.toId), text: money(p.cents, p.currency), on: p.on, confirmed: p.confirmed, cancelled: !!p.cancelled, canConfirm: !p.confirmed && !p.cancelled && (p.toId === me?.id || (a.isOwner && !memberName(a, l.people.find((x) => x.id === p.toId)!.memberId))), canCancel: !p.cancelled && (me?.id === p.fromId || me?.id === p.toId) })),
    settle: settle(l).map((t) => ({ ...t, from: name(t.fromId), to: name(t.toId), text: money(t.cents, t.currency), mine: t.fromId === me?.id || t.toId === me?.id })),
    totals: { planned: amounts(totals(l, 'planned')), actual: amounts(totals(l, 'actual')) },
    /** Plusieurs devises : soldes séparés, jamais additionnés. */
    currencies: new Set([...totals(l, 'actual'), ...totals(l, 'planned')].map((b) => b.currency)).size,
    approval: me && { state: !approval ? null : approval.rev === l.rev ? 'now' : 'before', at: approval?.at ?? null, beforeText: approval && approval.rev !== l.rev ? balanceText(approval.balances, true) : null, nowText: balanceText(now, true) },
  };
}

const privateOf = async (tx: Tx, a: GroupAccess, outingId: string) => (await tx.togetherCostPrivate.findUnique({ where: { outingId_memberId: { outingId, memberId: a.own.id } } }))?.content as Private | undefined ?? null;
const read = (req: Request) => snapshot(async (tx) => {
  const o = await open(tx, req);
  const v = view(o, await privateOf(tx, o.a, o.outing.id));
  // Avant l'ouverture : qui vient, pour proposer une liste.
  return o.l.people.length ? v : { ...v, members: actives(o.a).map((m) => ({ id: m.id, name: m.profile.alias, me: m.id === o.a.own.id, going: o.outing.rsvps.some((r) => r.memberId === m.id) })) };
});

const path = '/groups/:id/outings/:outingId/costs';
costsRouter.get(path, ah(async (req, res) => void res.json(await read(req))));
costsRouter.post(`${path}/changes`, ah(async (req, res) => {
  const { change } = costChangeSchema.parse(req.body);
  const today = localDateStr(new Date(), (await getFullProfile(uid(req))).timeZone);
  await serial(async (tx) => {
    const o = await open(tx, req);
    assertParticipant(o.a);
    if (o.l.people.length && !o.sees && !(change.op === 'start')) throw refuse('not_in', 'Vous ne faites pas partie de ces comptes. Une personne des comptes peut vous ajouter.', 403);
    const next = apply(o, change, new Date(), today);
    if (next === o.l) return;
    const content = json(next);
    await tx.togetherLedger.upsert({ where: { outingId: o.outing.id }, create: { outingId: o.outing.id, groupId: o.a.group.id, content }, update: { content } });
  });
  res.json(await read(req));
}));
/** Parts calculées et personnes qui verront le montant, avant de valider. N'enregistre rien. */
costsRouter.post(`${path}/preview`, ah(async (req, res) => {
  const b = costPreviewSchema.parse(req.body);
  res.json(await snapshot(async (tx) => {
    const o = await open(tx, req), known = b.id ? o.l.expenses.find((e) => e.id === b.id) : null;
    assertParticipant(o.a);
    if (!o.sees || !o.l.people.length) throw refuse('not_in', 'Vous ne faites pas partie de ces comptes', 403);
    const r = revisionOf(o.l, b.expense, 1, o.a.own.id, null, new Set(known ? last(known).shares.map((s) => s.personId) : []), ''), name = namer(o);
    return {
      shares: r.shares.map((s) => ({ ...s, name: name(s.personId), text: s.exempt ? 'exonéré·e' : money(s.cents, r.currency) })), totalText: money(r.cents, r.currency), audience: audience(o),
      /** Accords déjà donnés sur les comptes d'avant : ils devront être redemandés. */
      approved: r.kind === 'actual' || (known && last(known).kind === 'actual') ? o.l.approvals.filter((x) => x.rev === o.l.rev).map((x) => name(x.personId)) : [],
    };
  }));
}));
/** Plafond et frais personnels : leur auteur seul les lit. */
costsRouter.put(`${path}/private`, ah(async (req, res) => {
  const b = costPrivateSchema.parse(req.body);
  await serial(async (tx) => {
    const { a, outing } = await open(tx, req), key = { outingId: outing.id, memberId: a.own.id };
    if (b.capCents == null && !b.items.length) await tx.togetherCostPrivate.deleteMany({ where: key });
    else await tx.togetherCostPrivate.upsert({ where: { outingId_memberId: key }, create: { ...key, groupId: a.group.id, content: json(b) }, update: { content: json(b) } });
  });
  res.json(await read(req));
}));

/** Export : mes frais personnels, et mes seules lignes des comptes partagés. */
export async function costsExport(userId: string) {
  const members = await prisma.togetherGroupMember.findMany({ where: { profile: { userId } }, select: { id: true, groupId: true } });
  if (!members.length) return { private: [], shared: [] };
  const ids = members.map((m) => m.id);
  const [own, ledgers] = await Promise.all([
    prisma.togetherCostPrivate.findMany({ where: { memberId: { in: ids } }, select: { outingId: true, content: true } }),
    prisma.togetherLedger.findMany({ where: { groupId: { in: members.map((m) => m.groupId) } }, select: { outingId: true, content: true } }),
  ]);
  return {
    private: own,
    shared: ledgers.flatMap(({ outingId, content }) => {
      const l = content as unknown as Ledger, me = l.people.find((p) => p.memberId && ids.includes(p.memberId));
      if (!me) return [];
      return [{
        outingId, balances: balancesOf(balances(l), me.id),
        expenses: l.expenses.map((e) => ({ label: last(e).label, kind: last(e).kind, currency: last(e).currency, cancelled: !!e.cancelled, paidByMe: last(e).payerId === me.id, myCents: last(e).shares.find((s) => s.personId === me.id)?.cents ?? 0 })),
        payments: l.payments.filter((p) => p.fromId === me.id || p.toId === me.id).map((p) => ({ cents: p.cents, currency: p.currency, on: p.on, sent: p.fromId === me.id, confirmed: p.confirmed, cancelled: !!p.cancelled })),
      }];
    }),
  };
}
