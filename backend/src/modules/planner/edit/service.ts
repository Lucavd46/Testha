import { createHash, randomUUID } from 'node:crypto';
import type { Plan, PlanEdit, Prisma } from '@prisma/client';
import { z } from 'zod';
import { prisma } from '../../../lib/prisma';
import { HttpError, notFound } from '../../../lib/errors';
import { fmtHm, localDateStr } from '../../../lib/tz';
import { getFullProfile, type FullProfile } from '../../profile/service';
import { buildPlan, dayLabel, deadlineFor, planTitle, TRANSPORT_LABEL, type PlanContent } from '../engine';
import { replacedPlanIds } from '../fallback';
import { planFingerprint, serialize } from '../routes';
import { alreadySent, groupText, linkedOutings, writableGroups, type LinkedOuting } from './group';
import { applyOps, buildState, durationText, friendsLabel, LOCK_LABEL, MIN_STAY, NeedsChoice, opLabel, opSchema, optionsOf, pretty, returnLater, stateOf, type ChoiceOption, type EditContext, type EditState, type Lock, type Op, type StoredOp } from './ops';

/**
 * « Modifier ce plan » : une suite d'étapes, un aperçu avant/après, puis une application explicite.
 *
 *  - un aperçu n'écrit que ses propres étapes : ni le plan, ni le planning, ni un rappel, ni un groupe ;
 *  - il est attaché à la version du plan sur laquelle il a été calculé ; si le plan change, il est à recalculer ;
 *  - chaque action peut être décochée : tout est recalculé, rien n'est retiré à la main ;
 *  - si le plan ou la sortie de groupe liée change ailleurs, la différence est montrée et tout est à reconfirmer ;
 *  - un message pour le groupe reste un texte à relire : l'envoi se fait dans la discussion, par la personne ;
 *  - l'application est rejouable : la même confirmation envoyée deux fois donne un seul résultat.
 */
interface Step { ops: StoredOp[]; label: string; /** Rangs des actions décochées. */ off?: number[] }
/** Ce que la personne voyait en commençant : sert à montrer ce qui a changé depuis. */
interface Base { values: Values; group: LinkedOuting[] }
interface EditContent { steps: Step[]; before?: EditState; base?: Base; message?: { clientId: string; text: string } }
const active = (steps: Step[]) => steps.flatMap((s) => s.ops.filter((_, i) => !s.off?.includes(i)));

const MAX_STEPS = 20;
export const editSchema = z.object({ ops: z.array(opSchema).min(1).max(8), revision: z.number().int().min(0) }).strict();
export const editRevisionSchema = z.object({ revision: z.number().int().min(0) }).strict();
export const editApplySchema = z.object({ editId: z.string().uuid(), previewId: z.string().regex(/^[0-9a-f]{16}$/) }).strict();

export const editActionsSchema = z.object({ revision: z.number().int().min(0), actions: z.array(z.object({ ref: z.string().regex(/^\d{1,2}\.\d{1,2}$/), on: z.boolean() }).strict()).min(1).max(20) }).strict();

const hash = (v: unknown, n: number) => createHash('sha256').update(JSON.stringify(v)).digest('hex').slice(0, n);
/** Ce qui compte dans un plan : cocher une case de la liste ne rend pas un aperçu obsolète. */
export function planVersion(p: Pick<Plan, 'content' | 'status' | 'locks'>) {
  const c = p.content as unknown as PlanContent;
  return hash([p.status, [...p.locks].sort(), planFingerprint(c), c.intent.date, c.intent.startTime, c.intent.companionsLabel, c.adjustments ?? null], 16);
}

interface Loaded { plan: Plan; ctx: EditContext; shown: PlanContent; edit: PlanEdit | null; group: LinkedOuting[] }
const open = (userId: string, planId: string) => prisma.planEdit.findFirst({ where: { userId, planId, status: 'OPEN' } });
const contentOf = (e: PlanEdit) => e.content as unknown as EditContent;
const json = (c: EditContent) => c as unknown as Prisma.InputJsonValue;

const linkedIds = (p: Plan) => [p.id, ...(p.replacesId ? [p.replacesId] : [])];
const sameGroup = (a: LinkedOuting[], b: LinkedOuting[]) => JSON.stringify(a.map((o) => [o.id, o.startAt, o.location, o.cancelled])) === JSON.stringify(b.map((o) => [o.id, o.startAt, o.location, o.cancelled]));
const isStale = (l: Loaded, e: PlanEdit) => e.baseVersion !== planVersion(l.plan) || !sameGroup(contentOf(e).base?.group ?? l.group, l.group);
const baseOf = (l: Loaded): Base => ({ values: values(l.shown, l.ctx.profile.timeZone), group: l.group });

async function load(userId: string, planId: string, now: Date, known?: FullProfile): Promise<Loaded> {
  const plan = await prisma.plan.findFirst({ where: { id: planId, userId } });
  if (!plan) throw notFound('Plan');
  if (plan.status === 'CANCELLED') throw new HttpError(409, 'cancelled', 'Ce plan a été annulé');
  const shown = plan.content as unknown as PlanContent;
  if (!shown.place || !shown.window) throw new HttpError(422, 'plan_blocked', 'Ce plan n’a pas encore de lieu : reformulez votre envie');
  if (new Date(shown.window.start) <= now) throw new HttpError(409, 'plan_expired', 'Cette sortie a déjà commencé ou est passée : ce plan ne se modifie plus');
  const [profile, replaced, edit] = await Promise.all([known ?? getFullProfile(userId), replacedPlanIds(userId, plan), open(userId, planId)]);
  const group = await linkedOutings(prisma, userId, linkedIds(plan));
  return { plan, shown, edit, group, ctx: { userId, profile, now, text: plan.intent, ignorePlanIds: [plan.id, ...replaced] } };
}

// ── Aperçu ──────────────────────────────────────────────────────────────────────

export interface Row { field: string; label: string; before: string; after: string; changed: boolean; lock: Lock | null; locked: boolean }
export interface Point { text: string; isNew: boolean }

const modeText = (c: PlanContent) =>
  c.travel?.method === 'calculated' ? `Transports en commun, horaires publiés (${c.travel.source.network})` : c.adjustments?.transport ? `${TRANSPORT_LABEL[c.adjustments.transport]![0].toUpperCase()}${TRANSPORT_LABEL[c.adjustments.transport]!.slice(1)}, durée estimée` : 'À organiser, durée estimée';
const calculated = (c: PlanContent) => c.travel?.method === 'calculated';

function values(c: PlanContent, tz: string) {
  const w = c.window!;
  const t = (iso: string) => pretty(fmtHm(new Date(iso), tz));
  const fromStop = calculated(c) && c.adjustments?.door?.homeToStopMinutes == null;
  const toStop = calculated(c) && c.adjustments?.door?.stopToHomeMinutes == null;
  const about = calculated(c) ? '' : 'vers ';
  return {
    date: dayLabel(new Date(w.start), tz),
    time: t(w.start),
    place: c.place!.name,
    event: c.place!.event?.title ?? 'Aucun programme connu',
    friends: c.adjustments?.friends ? `Avec ${friendsLabel(c.adjustments.friends)}` : c.intent.companionsLabel ? c.intent.companionsLabel[0].toUpperCase() + c.intent.companionsLabel.slice(1) : 'Non précisé',
    departure: `${about}${t(w.departure)}${fromStop ? ', de votre arrêt' : ''}`,
    end: t(w.end),
    home: `${about}${t(w.homeArrival)}${toStop ? ', à votre arrêt' : ''}`,
    transport: modeText(c),
  };
}
type Values = ReturnType<typeof values>;
const ROWS: [keyof Values, string, Lock | null][] = [
  ['date', 'Jour', 'date'], ['time', 'Début', 'time'], ['place', 'Lieu', 'place'], ['event', 'Programme', null], ['friends', 'Avec qui', null],
  ['departure', 'Départ', null], ['end', 'Fin sur place', null], ['home', 'Retour', 'home'], ['transport', 'Transport', 'transport'],
];

/** Ce qui chevauche la sortie, lu dans le plan : le détail commence après la ligne d'horaire. */
function clashes(c: PlanContent) {
  const step = (id: string) => c.steps.find((s) => s.id === id);
  const lines = [...(step('timing')?.details.slice(1) ?? []), ...(step('routines')?.details.slice(1) ?? [])];
  return { lines, blocking: step('timing')?.status === 'warning' || step('routines')?.status === 'warning' };
}

/** Ce que les boutons et les sélecteurs affichent au départ : l'aperçu en cours, sinon le plan. */
function controls(shown: PlanContent, c: PlanContent, state: EditState, tz: string) {
  const fixed = !!(state.cultureEventId || state.eventId);
  const w = c.window!;
  return {
    day: localDateStr(new Date(w.start), tz),
    startTime: fmtHm(new Date(w.start), tz),
    leaveAt: fmtHm(new Date(w.end), tz),
    /** Horaire d'un événement : la personne ne le choisit pas. */
    fixedTime: fixed,
    transport: state.adjustments.transport ?? null,
    friends: state.adjustments.friends ?? 0,
    locks: state.locks,
    place: c.place!.name,
    alternatives: fixed ? [] : [...(shown.place!.placeId !== c.place!.placeId ? [shown.place!] : []), ...shown.alternatives].filter((p) => p.placeId !== c.place!.placeId).map((p) => ({ placeId: p.placeId, name: p.name })),
  };
}

/** Plus aucun retour, ou un retour après l'heure limite. `sure` : horaires publiés ou durées données par la personne, pas une estimation. */
function missedReturn(ctx: EditContext, c: PlanContent): { sure: boolean; text: string } | null {
  const t = c.travel;
  if (t?.method === 'calculated' && !t.inbound && !t.returnByRoad) return { sure: true, text: 'Ce changement vous ferait manquer le dernier trajet publié pour rentrer à temps.' };
  if (c.door?.state === 'late') return { sure: true, text: 'Le retour dépasse votre heure limite.' };
  const by = c.adjustments?.door?.returnBy === undefined ? ctx.profile.sensitive.returnBy : c.adjustments.door.returnBy;
  return by && !c.intent.nights && new Date(c.window!.homeArrival) > deadlineFor(by, new Date(c.window!.start), ctx.profile.timeZone) ? { sure: calculated(c), text: 'Le retour dépasse votre heure limite.' } : null;
}
export interface Repair { label: string; ops: Op[]; off: string[] }
const movesTime = (o: StoredOp) => (o.type === 'move' && !!(o.startTime || o.shiftMinutes)) || (o.type === 'leave');

/** Un retour manqué n'est pas une impasse : rester moins longtemps, ou renoncer au changement d'heure. */
async function repairsFor(l: Loaded, steps: Step[], state: EditState, after: PlanContent): Promise<Repair[]> {
  const { ctx } = l;
  const tz = ctx.profile.timeZone;
  const from = new Date(after.window!.start).getTime() + MIN_STAY * 60_000;
  const last = new Date(after.window!.end).getTime() - 5 * 60_000;
  const leaving = (n: number) => fmtHm(new Date(from + n * 300_000), tz);
  const fits = async (n: number) => {
    const s: EditState = { ...state, adjustments: { ...state.adjustments, door: { ...state.adjustments.door, leaveAt: leaving(n) } } };
    const c = await buildState(ctx, s);
    return !!c.window && !missedReturn(ctx, c) && !returnLater(s, c, tz);
  };
  const out: Repair[] = [];
  let [lo, hi] = [0, Math.floor((last - from) / 300_000)];
  if (hi >= 0 && (await fits(0))) {
    // Le plus tard possible, par pas de cinq minutes.
    while (lo < hi) {
      const mid = Math.ceil((lo + hi) / 2);
      if (await fits(mid)) lo = mid;
      else hi = mid - 1;
    }
    out.push({ label: `Rester moins longtemps : quitter le lieu à ${pretty(leaving(lo))} (${durationText(MIN_STAY + lo * 5)} sur place)`, ops: [{ type: 'leave', at: leaving(lo) }], off: [] });
  }
  const off = steps.flatMap((s, i) => s.ops.flatMap((o, j) => (movesTime(o) && !s.off?.includes(j) ? [`${i}.${j}`] : [])));
  if (off.length) out.push({ label: 'Renoncer au changement d’heure', ops: [], off });
  return out;
}

/** Ce qui a changé pendant que l'aperçu attendait. Rien n'est réécrit par-dessus. */
function differences(l: Loaded, base: Base | undefined) {
  if (!base) return [];
  const tz = l.ctx.profile.timeZone;
  const now = values(l.shown, tz);
  const when = (o: LinkedOuting) => `${dayLabel(new Date(o.startAt), tz)} à ${pretty(fmtHm(new Date(o.startAt), tz))}, ${o.location}${o.cancelled ? ', annulée' : ''}`;
  const ids = [...new Set([...base.group, ...l.group].map((o) => o.id))];
  return [
    ...ROWS.filter(([f]) => base.values[f] !== now[f]).map(([f, label]) => ({ label, before: base.values[f], after: now[f], group: false })),
    ...ids.flatMap((id) => {
      const [a, b] = [base.group.find((o) => o.id === id), l.group.find((o) => o.id === id)];
      return a && b && sameGroup([a], [b]) ? [] : [{ label: `Sortie du groupe « ${(b ?? a)!.group} »`, before: a ? when(a) : 'Aucune', after: b ? when(b) : 'Plus visible pour vous', group: true }];
    }),
  ];
}

async function view(l: Loaded, edit: PlanEdit) {
  const { plan, ctx, shown } = l;
  const tz = ctx.profile.timeZone;
  const steps = contentOf(edit).steps;
  const base = { id: edit.id, planId: plan.id, planTitle: plan.title, planStatus: plan.status, revision: edit.revision, startedAt: edit.createdAt, steps: steps.map((s) => s.label) };
  if (isStale(l, edit)) {
    const what = edit.baseVersion !== planVersion(plan) ? 'Votre plan a changé' : 'La sortie du groupe a changé';
    return { ...base, stale: true as const, previewId: null, differences: differences(l, contentOf(edit).base), message: `${what} depuis cet aperçu. Recalculez-le avant de continuer : rien n’a été appliqué.` };
  }

  const first = stateOf(shown, plan.locks, tz);
  const state = await applyOps(ctx, first, active(steps));
  const after = await buildState(ctx, state);
  if (!after.place || !after.window) throw new HttpError(409, 'edit_impossible', after.feasibilityReasons[0] ?? 'Cette modification n’est plus possible');
  const [a, b] = [values(shown, tz), values(after, tz)];
  const withEvent = !!(shown.place!.event || after.place.event);
  const rows: Row[] = ROWS.filter(([f]) => f !== 'event' || withEvent).map(([field, label, lock]) => ({ field, label, before: a[field], after: b[field], changed: a[field] !== b[field], lock, locked: !!lock && state.locks.includes(lock) }));
  const changed = new Set(rows.filter((r) => r.changed).map((r) => r.field));

  const was = clashes(shown);
  const is = clashes(after);
  const conflicts: Point[] = is.lines.map((text) => ({ text, isNew: changed.has('date') || !was.lines.includes(text) }));
  const blocking: string[] = [];
  if (is.blocking && conflicts.some((c) => c.isNew)) blocking.push('Cette version chevauche un soin, une aide ou un engagement fixe, qui n’est jamais déplacé. Choisissez une autre heure.');
  if (after.feasibility === 'blocked' && (shown.feasibility !== 'blocked' || changed.has('place'))) blocking.push(...after.feasibilityReasons.slice(0, 2));
  const missed = missedReturn(ctx, after);
  const missedNow = !!missed && !missedReturn(ctx, shown);
  if (missedNow && missed!.sure) blocking.push(missed!.text);
  const later = returnLater(state, after, tz);
  if (later) blocking.push(`Vous gardez votre retour à ${pretty(state.homeAt!)} : cette version le repousserait à ${pretty(fmtHm(new Date(after.window.homeArrival), tz))}.`);
  if (new Date(after.window.start) <= ctx.now) blocking.push('Cette heure est déjà passée.');
  if (!active(steps).length) blocking.push('Aucune action n’est cochée. Cochez-en une, ou abandonnez ces changements.');
  const repairs = (missedNow || later) && new Date(after.window.start) > ctx.now ? await repairsFor(l, steps, state, after) : [];
  const about = /^(Un engagement non déplaçable|Une routine fixe)/;
  const uncertain: Point[] = [...new Set(after.feasibilityReasons)].filter((r) => !about.test(r) && !blocking.includes(r)).map((text) => ({ text, isNew: !shown.feasibilityReasons.includes(text) }));

  const friends = state.adjustments.friends ?? 0;
  const newFriends = friends > 0 && friends !== (first.adjustments.friends ?? 0);
  const meets = changed.has('date') || changed.has('time') || changed.has('place') ? await prisma.togetherMeet.count({ where: { planId: plan.id, status: 'OPEN' } }) : 0;
  const shift = Math.round((new Date(shown.window!.departure).getTime() - new Date(after.window.departure).getTime()) / 60_000);
  const stayOf = (c: PlanContent) => Math.round((new Date(c.window!.end).getTime() - new Date(c.window!.start).getTime()) / 60_000);
  const text = state.message ? groupText(shown, after, tz) : null;
  /** Conséquences que la personne n'a pas demandées mot pour mot. */
  const effects = [
    ...(stayOf(after) !== stayOf(shown) ? [`Vous restez ${durationText(stayOf(after))} sur place, au lieu de ${durationText(stayOf(shown))}.`] : []),
    ...(state.homeAt && !changed.has('home') && changed.size ? [`Votre retour ne bouge pas : ${b.home}.`] : []),
    ...l.group.filter((o) => !o.cancelled && (changed.has('date') || changed.has('time') || changed.has('place'))).map((o) => `La sortie du groupe « ${o.group} » reste prévue ${dayLabel(new Date(o.startAt), tz)} à ${pretty(fmtHm(new Date(o.startAt), tz))} : elle ne change pas avec votre plan.`),
    ...(state.message && !text ? ['Rien à annoncer au groupe : ni le jour, ni l’heure, ni le lieu ne changent.'] : []),
  ];
  const notes = [
    ...(changed.has('departure') && !changed.has('date') && !changed.has('time') && Math.abs(shift) < 720 && shift !== 0 ? [`Départ ${Math.abs(shift)} min plus ${shift > 0 ? 'tôt' : 'tard'}${calculated(after) ? ' : c’est l’horaire publié qui convient' : ''}.`] : []),
    ...(newFriends ? [`Invitation pour ${friendsLabel(friends)} : à préparer après, dans un groupe. Rien n’est envoyé à personne.`] : []),
    ...(meets ? ['Une proposition de groupe existe pour ce plan : elle garde l’ancien créneau, vous seul·e pouvez la changer.'] : []),
    plan.status === 'CONFIRMED'
      ? 'Votre plan validé et votre planning restent tels quels. Ces changements iront dans un nouveau brouillon, à relire et à valider.'
      : 'Seul votre brouillon changera. Rien n’entre dans votre planning tant que vous ne validez pas le plan.',
  ];
  const previewId = hash([edit.id, edit.revision, edit.baseVersion, planFingerprint(after), state.locks, state.adjustments, ...(text ? [text] : [])], 16);
  return {
    ...base,
    stale: false as const,
    previewId,
    verdict: blocking.length ? ('refused' as const) : uncertain.length || conflicts.length ? ('to_confirm' as const) : ('ok' as const),
    actions: steps.flatMap((s, i) => s.ops.map((o, j) => ({ ref: `${i}.${j}`, type: o.type, label: opLabel(o, tz), on: !s.off?.includes(j) }))),
    effects,
    repairs,
    groupMessage: text ? { text, groups: await writableGroups(ctx.userId, l.group.map((o) => o.groupId)) } : null,
    rows,
    locks: state.locks,
    blocking,
    conflicts,
    uncertain,
    friends,
    notes,
    current: controls(shown, after, state, tz),
    message: null,
    state,
  };
}
export type EditView = Awaited<ReturnType<typeof view>>;
/** L'état interne ne sort pas du serveur. */
export const publicView = (v: EditView) => {
  const { state: _s, ...rest } = v as EditView & { state?: unknown };
  return rest;
};
export interface Choice { question: string; options: ChoiceOption[] }
/** Message préparé avec une modification appliquée, pas encore envoyé ni écarté. */
export interface PendingMessage { editId: string; clientId: string; text: string; groups: { id: string; name: string; linked: boolean }[] }
export interface EditAnswer { edit: EditView | null; choice: Choice | null; canUndoApplied: boolean; pendingMessage: PendingMessage | null; current: ReturnType<typeof controls> }

/** Dernière modification appliquée à ce brouillon, si le plan est resté tel qu'elle l'a laissé. */
async function lastApplied(l: Loaded) {
  if (l.plan.status !== 'DRAFT') return null;
  const e = await prisma.planEdit.findFirst({ where: { userId: l.ctx.userId, planId: l.plan.id, resultPlanId: l.plan.id, status: 'APPLIED' }, orderBy: { updatedAt: 'desc' } });
  return e && e.resultVersion === planVersion(l.plan) && contentOf(e).before ? e : null;
}
const lastEdit = (userId: string, planId: string) => prisma.planEdit.findFirst({ where: { userId, status: 'APPLIED', OR: [{ planId }, { resultPlanId: planId }] }, orderBy: { updatedAt: 'desc' } });
async function pendingOf(userId: string, edit: PlanEdit | null, linked: string[]): Promise<PendingMessage | null> {
  const m = edit && contentOf(edit).message;
  // Envoyé : le même identifiant est déjà dans une discussion. Un second envoi serait de toute façon le même message.
  if (!m || (await alreadySent(userId, m.clientId))) return null;
  return { editId: edit.id, ...m, groups: await writableGroups(userId, linked) };
}
/** « Ne pas envoyer » : le texte préparé est effacé. */
export async function dropMessage(userId: string, planId: string) {
  const e = await lastEdit(userId, planId);
  if (!e || !contentOf(e).message) return;
  const { message: _m, ...rest } = contentOf(e);
  await prisma.planEdit.update({ where: { id: e.id }, data: { content: json(rest), updatedAt: e.updatedAt } });
}

async function answer(l: Loaded, edit: PlanEdit | null, choice: Choice | null = null): Promise<EditAnswer> {
  const v = edit && (await view(l, edit));
  return { edit: v, choice, canUndoApplied: !edit && !!(await lastApplied(l)), pendingMessage: await pendingOf(l.ctx.userId, await lastEdit(l.ctx.userId, l.plan.id), l.group.map((o) => o.groupId)), current: v && !v.stale ? v.current : controls(l.shown, l.shown, stateOf(l.shown, l.plan.locks, l.ctx.profile.timeZone), l.ctx.profile.timeZone) };
}

export async function readEdit(userId: string, planId: string, now = new Date(), known?: FullProfile) {
  const l = await load(userId, planId, now, known);
  return answer(l, l.edit);
}

// ── Étapes ──────────────────────────────────────────────────────────────────────

const conflict = async (l: Loaded, code: string, message: string) => {
  const edit = await open(l.ctx.userId, l.plan.id);
  return new HttpError(409, code, message, { edit: edit ? publicView(await view(l, edit)) : null });
};
const CHANGED = 'Cet aperçu a changé entre-temps : relisez-le avant de continuer';

function describe(ops: StoredOp[], before: EditView | null, after: EditView): string {
  if (ops.some((o) => o.type === 'restore')) return 'Revenir à la version précédente';
  if (after.stale) return 'Modification';
  const old = before && !before.stale ? new Map(before.rows.map((r) => [r.field, r.after])) : new Map(after.rows.map((r) => [r.field, r.before]));
  const said = after.rows.filter((r) => r.after !== old.get(r.field));
  // Le jour et l'heure disent assez : les horaires de trajet en découlent.
  const main = said.filter((r) => ['date', 'time', 'place', 'event', 'friends', 'transport'].includes(r.field) && !(r.field === 'transport' && !ops.some((o) => o.type === 'transport')));
  const locks = ops.filter((o) => o.type === 'lock').map((o) => `${o.on ? 'Garder' : 'Libérer'} ${LOCK_LABEL[o.field]}`);
  const message = ops.some((o) => o.type === 'message' && o.on) ? ['Préparer un message pour le groupe'] : [];
  const rows = (main.length ? main : locks.length || message.length ? [] : said).map((r) => `${r.label} : ${r.after}`);
  return [...rows, ...locks, ...message].join(' ; ') || 'Modification';
}

export async function addStep(userId: string, planId: string, ops: StoredOp[], revision: number, now = new Date(), known?: FullProfile): Promise<EditAnswer> {
  const l = await load(userId, planId, now, known);
  const { edit } = l;
  if ((edit?.revision ?? 0) !== revision) throw await conflict(l, 'edit_changed', CHANGED);
  const version = planVersion(l.plan);
  if (edit && isStale(l, edit)) throw await conflict(l, 'edit_stale', 'Votre plan a changé : recalculez l’aperçu avant de continuer');
  const steps = edit ? contentOf(edit).steps : [];
  if (steps.length >= MAX_STEPS) throw new HttpError(409, 'too_many', 'Appliquez ou annulez ces modifications avant d’en ajouter');
  const draft: PlanEdit = { ...(edit ?? { id: '', userId, planId, status: 'OPEN', createdAt: now, updatedAt: now, resultPlanId: null, resultVersion: null }), revision: revision + 1, baseVersion: version, content: json({ steps: [...steps, { ops, label: '' }], base: baseOf(l) }) } as PlanEdit;
  let before: EditView | null;
  let after: EditView;
  try {
    [before, after] = await Promise.all([edit ? view(l, edit) : null, view(l, draft)]);
  } catch (e) {
    if (e instanceof NeedsChoice) {
      // « Vendredi, avec deux amis » : la réponse à la question garde le reste de la demande.
      const i = e.at - active(steps).length;
      const rest = (part: StoredOp[]) => part.filter((o): o is Op => o.type !== 'restore');
      return answer(l, edit, { question: e.question, options: e.options.map((o) => ({ label: o.label, ops: [...rest(ops.slice(0, i)), ...o.ops, ...rest(ops.slice(i + 1))] })) });
    }
    throw e;
  }
  const from = before && !before.stale ? before.state : stateOf(l.shown, l.plan.locks, l.ctx.profile.timeZone);
  if (!after.stale && JSON.stringify(from) === JSON.stringify(after.state)) return answer(l, edit, { question: 'C’est déjà le cas : rien ne change.', options: [] });
  const content = json({ steps: [...steps, { ops, label: describe(ops, before, after) }], base: edit ? contentOf(edit).base ?? baseOf(l) : baseOf(l) });
  let saved: PlanEdit;
  if (edit) {
    const r = await prisma.planEdit.updateMany({ where: { id: edit.id, status: 'OPEN', revision }, data: { content, revision: revision + 1 } });
    if (!r.count) throw await conflict(l, 'edit_changed', CHANGED);
    saved = await prisma.planEdit.findUniqueOrThrow({ where: { id: edit.id } });
  } else {
    try {
      saved = await prisma.planEdit.create({ data: { userId, planId, baseVersion: version, content } });
    } catch (e) {
      if ((e as { code?: string }).code === 'P2002') throw await conflict(l, 'edit_changed', CHANGED);
      throw e;
    }
  }
  return answer(l, saved);
}

/** « Annule juste ce changement » : la dernière étape de l'aperçu, ou un retour proposé si elle est déjà appliquée. */
export async function undoStep(userId: string, planId: string, revision: number, now = new Date(), known?: FullProfile): Promise<EditAnswer> {
  const l = await load(userId, planId, now, known);
  const { edit } = l;
  if ((edit?.revision ?? 0) !== revision) throw await conflict(l, 'edit_changed', CHANGED);
  if (!edit) {
    const last = await lastApplied(l);
    if (!last) throw new HttpError(409, 'nothing_to_undo', l.plan.replacesId ? 'Ce brouillon remplace votre plan validé. Pour garder l’original, annulez simplement ce brouillon.' : 'Aucune modification à annuler sur ce plan');
    return addStep(userId, planId, [{ type: 'restore', state: contentOf(last).before! }], 0, now, known);
  }
  const steps = contentOf(edit).steps.slice(0, -1);
  if (!steps.length) {
    const r = await prisma.planEdit.deleteMany({ where: { id: edit.id, status: 'OPEN', revision } });
    if (!r.count) throw await conflict(l, 'edit_changed', CHANGED);
    return answer(l, null);
  }
  const r = await prisma.planEdit.updateMany({ where: { id: edit.id, status: 'OPEN', revision }, data: { content: json({ ...contentOf(edit), steps }), revision: revision + 1 } });
  if (!r.count) throw await conflict(l, 'edit_changed', CHANGED);
  return answer(l, await open(userId, planId));
}

/** Cocher ou décocher des actions : tout l'aperçu est recalculé avec ce qui reste. */
export async function setActions(userId: string, planId: string, b: z.infer<typeof editActionsSchema>, now = new Date(), known?: FullProfile): Promise<EditAnswer> {
  const l = await load(userId, planId, now, known);
  const { edit } = l;
  if (!edit || edit.revision !== b.revision) throw await conflict(l, 'edit_changed', CHANGED);
  if (isStale(l, edit)) throw await conflict(l, 'edit_stale', 'Votre plan a changé : recalculez l’aperçu avant de continuer');
  const steps = contentOf(edit).steps.map((s) => ({ ...s, off: [...(s.off ?? [])] }));
  for (const { ref, on } of b.actions) {
    const [i, j] = ref.split('.').map(Number);
    if (!steps[i]?.ops[j]) throw notFound('Action');
    steps[i].off = on ? steps[i].off.filter((x) => x !== j) : [...new Set([...steps[i].off, j])].sort((x, y) => x - y);
  }
  const next = { ...edit, revision: edit.revision + 1, content: json({ ...contentOf(edit), steps }) as Prisma.JsonValue };
  try {
    await view(l, next);
  } catch (e) {
    // Une autre action cochée dépend de celle-ci : on le dit, sans choisir à la place de la personne.
    if (e instanceof NeedsChoice) throw new HttpError(409, 'action_linked', `Une autre action cochée en dépend. ${e.question}`);
    throw e;
  }
  const r = await prisma.planEdit.updateMany({ where: { id: edit.id, status: 'OPEN', revision: edit.revision }, data: { content: json({ ...contentOf(edit), steps }), revision: next.revision } });
  if (!r.count) throw await conflict(l, 'edit_changed', CHANGED);
  return answer(l, next);
}

/** Recalcule les mêmes étapes sur le plan d'aujourd'hui. L'aperçu est à relire. */
export async function rebaseEdit(userId: string, planId: string, now = new Date(), known?: FullProfile): Promise<EditAnswer> {
  const l = await load(userId, planId, now, known);
  if (!l.edit) throw notFound('Modification');
  const content = json({ ...contentOf(l.edit), base: baseOf(l) });
  const next = { ...l.edit, baseVersion: planVersion(l.plan), revision: l.edit.revision + 1, content: content as Prisma.JsonValue };
  try {
    await view(l, next);
  } catch (e) {
    if (e instanceof NeedsChoice) throw new HttpError(409, 'edit_impossible', `Une étape ne s’applique plus. ${e.question} Abandonnez ces modifications pour recommencer.`);
    throw e;
  }
  const r = await prisma.planEdit.updateMany({ where: { id: l.edit.id, status: 'OPEN', revision: l.edit.revision }, data: { baseVersion: next.baseVersion, revision: next.revision, content } });
  if (!r.count) throw await conflict(l, 'edit_changed', CHANGED);
  return answer(l, next);
}

export const discardEdit = (userId: string, planId: string) => prisma.planEdit.deleteMany({ where: { userId, planId, status: 'OPEN' } });

// ── Application ─────────────────────────────────────────────────────────────────

/** Écrit l'aperçu que la personne vient de lire, et lui seul. Rejouée, la demande rend le même plan. */
export async function applyEdit(userId: string, planId: string, b: z.infer<typeof editApplySchema>, now = new Date(), known?: FullProfile) {
  const mine = await prisma.planEdit.findFirst({ where: { id: b.editId, userId, planId } });
  if (!mine) throw notFound('Modification');
  const replay = async () => {
    const e = await prisma.planEdit.findFirst({ where: { id: b.editId, userId, status: 'APPLIED' } });
    const p = e?.resultPlanId ? await prisma.plan.findFirst({ where: { id: e.resultPlanId, userId } }) : null;
    return p && { plan: serialize(p), friends: (p.content as unknown as PlanContent).adjustments?.friends ?? 0, message: await pendingOf(userId, e, []), replayed: true };
  };
  if (mine.status === 'APPLIED') {
    const done = await replay();
    if (!done) throw notFound('Plan');
    return done;
  }
  const l = await load(userId, planId, now, known);
  // Une autre demande a pu l'appliquer pendant la lecture.
  if (!l.edit) return (await replay()) ?? Promise.reject(notFound('Modification'));
  const v = await view(l, l.edit);
  if (v.stale) throw await conflict(l, 'edit_stale', 'Votre plan a changé depuis cet aperçu : recalculez-le. Rien n’a été appliqué.');
  if (v.previewId !== b.previewId) throw await conflict(l, 'preview_changed', 'L’aperçu a changé depuis son affichage : relisez-le avant d’appliquer');
  if (v.verdict === 'refused') throw new HttpError(422, 'edit_refused', 'Cette modification ne respecte pas une de vos contraintes', { reasons: v.blocking });

  const { plan, ctx, shown, edit } = l;
  // Recalcul complet : le brouillon montre aussi ses alternatives.
  const content = await buildPlan(userId, ctx.text, ctx.profile, { ...optionsOf(ctx, v.state), onlyForced: false });
  const data = { title: planTitle(content), date: new Date(content.window?.start ?? content.intent.date), content: content as unknown as Prisma.InputJsonValue, locks: v.state.locks };
  const message = v.groupMessage ? { clientId: randomUUID(), text: v.groupMessage.text } : undefined;
  const result = await prisma.$transaction(async (tx) => {
    // La sortie du groupe a pu bouger pendant la lecture : la personne doit le voir avant de confirmer.
    if (!sameGroup(await linkedOutings(tx, userId, linkedIds(plan)), l.group)) throw new HttpError(409, 'edit_stale', 'La sortie du groupe vient de changer : recalculez l’aperçu. Rien n’a été appliqué.');
    const taken = await tx.planEdit.updateMany({ where: { id: edit.id, status: 'OPEN', revision: edit.revision }, data: { status: 'APPLIED' } });
    if (!taken.count) return null;
    let target: Plan;
    if (plan.status === 'DRAFT') {
      const r = await tx.plan.updateMany({ where: { id: plan.id, userId, status: 'DRAFT', updatedAt: plan.updatedAt }, data });
      if (!r.count) throw new HttpError(409, 'edit_stale', 'Votre plan a changé depuis cet aperçu : recalculez-le. Rien n’a été appliqué.');
      target = await tx.plan.findUniqueOrThrow({ where: { id: plan.id } });
    } else {
      // Plan validé : il ne change pas tant que ce brouillon n'est pas validé à son tour.
      const still = await tx.plan.count({ where: { id: plan.id, userId, updatedAt: plan.updatedAt } });
      if (!still) throw new HttpError(409, 'edit_stale', 'Votre plan a changé depuis cet aperçu : recalculez-le. Rien n’a été appliqué.');
      await tx.plan.deleteMany({ where: { userId, replacesId: plan.id, status: 'DRAFT' } });
      target = await tx.plan.create({ data: { userId, intent: plan.intent, ...data, replacesId: plan.id } });
    }
    await tx.planEdit.update({ where: { id: edit.id }, data: { resultPlanId: target.id, resultVersion: planVersion(target), content: json({ ...contentOf(edit), before: stateOf(shown, plan.locks, ctx.profile.timeZone), ...(message ? { message } : {}) }) } });
    return target;
  });
  if (!result) {
    const done = await replay();
    if (done) return done;
    throw await conflict(l, 'edit_changed', CHANGED);
  }
  return { plan: serialize(result), friends: v.friends, message: message ? { editId: edit.id, ...message, groups: v.groupMessage!.groups } : null, replayed: false };
}
