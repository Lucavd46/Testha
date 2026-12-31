import { prisma } from '../../lib/prisma';
import { HttpError } from '../../lib/errors';
import { plural } from '../../lib/plural';
import { addStep, applyEdit, discardEdit, readEdit, setActions, undoStep, type EditAnswer } from '../planner/edit/service';
import type { ChoiceOption, Op } from '../planner/edit/ops';
import { aboutPlan, parseEdit } from '../planner/edit/phrases';
import type { DialogContext, TurnResult } from './dialog';
import type { ToolContext, ToolResult } from './tools';

/**
 * Modifier un plan en parlant : les mêmes opérations que les boutons (planner/edit).
 * Le Copilot prépare un aperçu ; il n'applique que ce que la personne vient de lire, et jamais au planning.
 */
export interface EditMemory {
  /** Dernière question posée : ses réponses, dans l'ordre montré. */
  options?: ChoiceOption[];
  discard?: string;
  /** Aperçu montré en dernier : le seul que « applique » peut écrire. */
  shown?: { editId: string; previewId: string };
  /** Demande en attente du choix d'un plan. */
  waiting?: { text: string; plans: { id: string; title: string }[] };
}

const norm = (s: string) => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-z0-9]+/g, ' ').trim();
const ORDINAL = [/^(le |la )?(1|premiere?|1er|1ere)$/, /^(le |la )?(2|deuxieme|seconde?)$/, /^(le |la )?(3|troisieme)$/, /^(le |la )?(4|quatrieme)$/, /^(le |la )?(5|cinquieme)$/];
function pick(message: string, labels: string[]) {
  const t = norm(message);
  const exact = labels.findIndex((l) => norm(l) === t);
  if (exact >= 0) return exact;
  const n = ORDINAL.findIndex((re) => re.test(t));
  if (n >= 0 && n < labels.length) return n;
  return labels.length === 1 && /^(oui|ok|d accord|vas y)$/.test(t) ? 0 : -1;
}

/** Ce que le modèle externe apprend d'un aperçu : son état, jamais un besoin, un horaire privé ni un nom. */
const forModel = (a: EditAnswer, planId: string) => ({
  planId,
  status: a.choice ? 'needs_user_choice' : 'preview',
  verdict: a.edit && !a.edit.stale ? a.edit.verdict : null,
  changedFields: a.edit && !a.edit.stale ? a.edit.rows.filter((r) => r.changed).map((r) => r.field) : [],
  note: 'Aperçu affiché à la personne. Rien n’est enregistré : elle seule peut l’appliquer.',
});

export function editReply(a: EditAnswer, planId: string, lead?: string): ToolResult & { memory: EditMemory } {
  const e = a.edit;
  const v = e && !e.stale ? e : null;
  const lines: string[] = lead ? [lead] : [];
  if (a.choice) lines.push(a.choice.question, ...a.choice.options.map((o, i) => `${i + 1}. ${o.label}`));
  else if (v) {
    lines.push('Aperçu : rien n’est encore enregistré.');
    for (const r of v.rows.filter((x) => x.changed)) lines.push(`${r.label} : ${r.after} (avant : ${r.before})`);
    if (v.locks.length) lines.push(`Vous gardez : ${v.rows.filter((r) => r.locked).map((r) => r.label.toLowerCase()).join(', ')}.`);
    lines.push(...v.effects);
    lines.push(...v.blocking.map((x) => `Impossible en l’état : ${x}`));
    const clash = v.conflicts.filter((c) => c.isNew);
    if (clash.length && !v.blocking.length) lines.push(`${plural(clash.length, 'conflit')} avec votre planning : ${clash.map((c) => c.text).join(' ; ')}.`);
    if (v.uncertain.length) lines.push(`${plural(v.uncertain.length, 'point')} à confirmer dans l’aperçu.`);
    if (v.groupMessage) lines.push(`Message préparé, à relire et à envoyer vous-même dans le groupe : « ${v.groupMessage.text} »`);
    lines.push(...v.notes.slice(0, -1));
    if (v.repairs.length) lines.push('Vous pouvez :', ...v.repairs.map((x, i) => `${i + 1}. ${x.label}`));
    lines.push(v.verdict === 'refused' ? 'Dites « annule ce changement » pour revenir en arrière.' : 'Relisez l’aperçu, puis dites « applique » ou touchez le bouton.');
  } else if (e?.stale) lines.push(e.message);
  const quickReplies = a.choice ? a.choice.options.map((o) => o.label) : v ? [...(v.verdict === 'refused' ? v.repairs.map((x) => x.label) : ['Applique']), 'Annule ce changement'] : [];
  return {
    text: lines.join('\n'),
    payload: {
      type: 'plan_edit',
      planId,
      open: !!e,
      verdict: v?.verdict ?? null,
      rows: a.choice ? [] : (v?.rows.filter((r) => r.changed).map(({ label, before, after }) => ({ label, before, after })) ?? []),
      quickReplies,
    },
    forModel: forModel(a, planId),
    refs: { planId },
    memory: { ...(a.choice ? { options: a.choice.options } : v?.repairs.length ? { options: v.repairs } : {}), ...(v && !a.choice ? { shown: { editId: v.id, previewId: v.previewId } } : {}) },
  };
}

const revisionOf = async (ctx: ToolContext, planId: string) => (await prisma.planEdit.findFirst({ where: { userId: ctx.userId, planId, status: 'OPEN' }, select: { revision: true } }))?.revision ?? 0;
/** Une étape de plus dans l'aperçu, depuis le Copilot local ou un modèle externe. */
export async function proposeChange(ctx: ToolContext, planId: string, ops: Op[], lead?: string) {
  return editReply(await addStep(ctx.userId, planId, ops, await revisionOf(ctx, planId), ctx.now, ctx.profile), planId, lead);
}
/** Réponse choisie : une étape de plus, ou des actions à décocher. */
const take = async (ctx: ToolContext, planId: string, o: ChoiceOption) =>
  o.off?.length ? editReply(await setActions(ctx.userId, planId, { revision: await revisionOf(ctx, planId), actions: o.off.map((ref) => ({ ref, on: false })) }, ctx.now, ctx.profile), planId) : proposeChange(ctx, planId, o.ops);

export async function planEditTurn(ctx: ToolContext, message: string, dctx: DialogContext): Promise<TurnResult | null> {
  const memory = dctx.edit ?? {};
  const active = dctx.last?.planId;
  const done = (r: ReturnType<typeof editReply>, planId: string): TurnResult => ({ text: r.text, payload: r.payload, tool: 'propose_plan_change', context: { ...dctx, pending: undefined, edit: r.memory, last: { ...dctx.last, planId, kind: 'plan' } } });
  const say = (text: string, quickReplies: string[] = [], edit: EditMemory = {}): TurnResult => ({ text, payload: quickReplies.length ? { type: 'question', question: text, quickReplies } : null, tool: 'propose_plan_change', context: { ...dctx, pending: undefined, edit } });

  try {
    // Réponse à « Quel plan ? » : la demande d'origine reprend sur le plan choisi.
    if (memory.waiting) {
      const i = pick(message, memory.waiting.plans.map((p) => p.title));
      if (i >= 0) return await planEditTurn(ctx, memory.waiting.text, { ...dctx, edit: undefined, last: { planId: memory.waiting.plans[i].id, kind: 'plan' } });
    }
    if (active && memory.discard && (norm(message) === norm(memory.discard) || /^(oui|ok|d accord)$/.test(norm(message)))) {
      await discardEdit(ctx.userId, active);
      return say('Changements abandonnés. Votre plan n’a pas bougé.');
    }
    if (active && memory.options?.length) {
      const i = pick(message, memory.options.map((o) => o.label));
      if (i >= 0) return done(await take(ctx, active, memory.options[i]), active);
    }

    const asked = parseEdit(message, ctx.now, ctx.profile.timeZone);
    if (!asked) return null;
    if (!active) {
      // Sans plan ouvert ici, on n'invente pas de quel plan il s'agit.
      if (!aboutPlan(message) || asked.kind === 'undo' || asked.kind === 'apply') return null;
      const plans = await prisma.plan.findMany({ where: { userId: ctx.userId, status: { not: 'CANCELLED' }, date: { gt: ctx.now } }, orderBy: { date: 'asc' }, take: 5, select: { id: true, title: true } });
      if (!plans.length) return null;
      if (plans.length === 1) return await planEditTurn(ctx, message, { ...dctx, last: { planId: plans[0].id, kind: 'plan' } });
      const text = 'De quel plan parlez-vous ?';
      return say([text, ...plans.map((p, i) => `${i + 1}. ${p.title}`)].join('\n'), plans.map((p) => p.title), { waiting: { text: message, plans } });
    }

    switch (asked.kind) {
      case 'ops':
        return done(await proposeChange(ctx, active, asked.ops, asked.assumed), active);
      case 'ask': {
        const text = [asked.question, ...asked.options.map((o, i) => `${i + 1}. ${o.label}`)].join('\n');
        return say(text, asked.discard ? [asked.discard] : asked.options.map((o) => o.label), { options: asked.options, discard: asked.discard });
      }
      case 'undo': {
        const a = await undoStep(ctx.userId, active, await revisionOf(ctx, active), ctx.now, ctx.profile);
        if (!a.edit) return { ...say('Changement annulé. Votre plan est comme avant.'), payload: null };
        return done(editReply(a, active, a.edit.stale || a.edit.steps.at(-1) === 'Revenir à la version précédente' ? undefined : 'Dernier changement annulé, les autres restent.'), active);
      }
      case 'apply': {
        if (!memory.shown) {
          const a = await readEdit(ctx.userId, active, ctx.now, ctx.profile);
          return a.edit ? done(editReply(a, active, 'Relisez d’abord l’aperçu.'), active) : null;
        }
        const r = await applyEdit(ctx.userId, active, memory.shown, ctx.now, ctx.profile);
        return {
          text: `C’est fait : ${r.plan.replacesId ? 'un nouveau brouillon est prêt, votre plan validé reste en place' : 'votre brouillon est à jour'}. Rien n’est ajouté à votre planning avant votre validation dans le plan.${r.friends ? ' L’invitation de vos ami·e·s reste à préparer : rien n’a été envoyé.' : ''}${r.message ? ' Le message pour le groupe vous attend dans « Modifier ce plan » : il n’est pas envoyé.' : ''}`,
          payload: { type: 'plan', planId: r.plan.id, feasibility: r.plan.content.feasibility, title: r.plan.title },
          tool: 'propose_plan_change',
          context: { ...dctx, pending: undefined, edit: undefined, last: { planId: r.plan.id, kind: 'plan', places: r.plan.content.alternatives.map((p) => ({ id: p.placeId, name: p.name })) } },
        };
      }
      case 'other_place': {
        const a = await readEdit(ctx.userId, active, ctx.now, ctx.profile);
        const list = a.current.alternatives;
        if (!list.length) return say('Je n’ai pas d’autre lieu compatible avec vos besoins connus pour ce plan.');
        const options: ChoiceOption[] = list.map((p) => ({ label: p.name, ops: [{ type: 'place', placeId: p.placeId }] }));
        return say(['Quel autre lieu ?', ...options.map((o, i) => `${i + 1}. ${o.label}`)].join('\n'), options.map((o) => o.label), { options });
      }
    }
  } catch (e) {
    // Une règle du plan refuse (obsolète, déjà passé, contrainte) : on dit pourquoi, sans rien appliquer.
    if (!(e instanceof HttpError) || e.status >= 500) throw e;
    const reasons = (e.details as { reasons?: string[] } | undefined)?.reasons ?? [];
    return { ...say([e.message, ...reasons].join('\n')), payload: active ? { type: 'plan_edit', planId: active, open: true, verdict: null, rows: [], quickReplies: [] } : null };
  }
}
