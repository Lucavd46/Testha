import { z } from 'zod';

/**
 * Budget d'une sortie, en centimes entiers.
 *
 *  - `null` est inconnu et ne vaut jamais zéro ; 0 est une réponse (« gratuit ») ;
 *  - un total où il manque une ligne est « incomplet », sauf si les montants connus dépassent déjà le plafond ;
 *  - la réserve est facultative : absente, elle ne manque pas.
 */
export const cents = z.number().int().min(0).max(200_000);
export const COST_LINES = ['ticket', 'companion', 'outbound', 'inbound', 'fees'] as const;
export type CostLine = (typeof COST_LINES)[number];
export type Costs = Partial<Record<CostLine, number | null>>;
export const costsSchema = z.object({ ticket: cents.nullable(), companion: cents.nullable(), outbound: cents.nullable(), inbound: cents.nullable(), fees: cents.nullable() }).partial().strict();

const LABEL: Record<CostLine, string> = { ticket: 'Billet ou entrée', companion: 'Accompagnant·e', outbound: 'Trajet aller', inbound: 'Trajet retour', fees: 'Frais (réservation, vestiaire)' };
export type BudgetState = 'within' | 'over' | 'incomplete' | 'no_cap';
export interface BudgetView {
  state: BudgetState;
  lines: { line: CostLine | 'reserve'; label: string; cents: number | null; source: 'you' | 'usual' | 'published' | 'unknown' }[];
  knownCents: number;
  capCents: number | null;
  /** Reste après toutes les dépenses ; null tant que le total est incomplet ou sans plafond. */
  leftCents: number | null;
  overCents: number | null;
  missing: string[];
  text: string;
}

export const euros = (c: number) => `${(c / 100).toLocaleString('fr-FR', c % 100 ? { minimumFractionDigits: 2, maximumFractionDigits: 2 } : { maximumFractionDigits: 0 })} €`;

/** Tarif publié : seulement s'il ne dit qu'un seul montant, ou « gratuit ». Une fourchette reste inconnue. */
export function publishedCents(text: string | null | undefined): number | null {
  if (!text) return null;
  const t = text.toLowerCase().replace(/\u00a0/g, ' ').trim();
  if (/^(entrée |accès )?(libre et )?(gratuit|gratuite)\.?$/.test(t) || /^entrée libre\.?$/.test(t)) return 0;
  const m = t.match(/^(?:tarif(?: unique)? ?:? ?)?(\d{1,4})(?:[.,](\d{1,2}))? ?(?:€|euros?)\.?$/);
  if (!m) return null;
  const c = Number(m[1]) * 100 + Number((m[2] ?? '0').padEnd(2, '0'));
  return c <= 200_000 ? c : null;
}

export interface BudgetInput {
  capCents: number | null;
  reserveCents: number | null;
  withCompanion: boolean;
  /** Prix notés pour cette idée : une clé présente, même null, l'emporte. */
  own?: Costs;
  /** Prix habituels de la personne. */
  usual?: Costs;
  ticketPublished: number | null;
}
export function budgetOf(i: BudgetInput): BudgetView {
  const lines: BudgetView['lines'] = COST_LINES.filter((l) => l !== 'companion' || i.withCompanion).map((line) => {
    const [value, source] = i.own?.[line] !== undefined ? [i.own[line]!, 'you' as const]
      : line === 'ticket' ? [i.ticketPublished, 'published' as const]
        : [i.usual?.[line] ?? null, 'usual' as const];
    return { line, label: LABEL[line], cents: value ?? null, source: value == null ? 'unknown' : source };
  });
  if (i.reserveCents) lines.push({ line: 'reserve', label: 'Réserve', cents: i.reserveCents, source: 'you' });
  const knownCents = lines.reduce((n, l) => n + (l.cents ?? 0), 0);
  const missing = lines.filter((l) => l.cents == null).map((l) => l.label);
  const cap = i.capCents;
  const over = cap != null && knownCents > cap ? knownCents - cap : null;
  const state: BudgetState = over != null ? 'over' : missing.length ? 'incomplete' : cap == null ? 'no_cap' : 'within';
  const left = state === 'within' ? cap! - knownCents : null;
  const lacking = `Prix inconnu : ${missing.map((m) => m[0].toLowerCase() + m.slice(1)).join(', ')}.`;
  const text =
    state === 'over' ? `${euros(over!)} de dépassement${missing.length ? `, sans compter ce qui manque. ${lacking}` : '.'}`
      : state === 'incomplete' ? `Total incomplet : ${euros(knownCents)} connus. ${lacking}`
        : state === 'within' ? `Total ${euros(knownCents)}, reste ${euros(left!)}.` : `Total ${euros(knownCents)}.`;
  return { state, lines, knownCents, capCents: cap, leftCents: left, overCents: over, missing, text };
}
