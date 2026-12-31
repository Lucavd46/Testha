/**
 * Frais d'une sortie : des centimes entiers, une somme toujours exacte.
 *
 *  - parts égales : les centimes qui restent vont, un par un, aux premières personnes de la liste ;
 *  - une devise ne s'ajoute jamais à une autre : chaque devise a ses propres soldes ;
 *  - seules les dépenses réelles comptent ; une dépense prévue est un repère ;
 *  - un remboursement est déclaré, puis confirmé par la personne qui le reçoit. Aucune transaction n'a lieu ici.
 */
export const CURRENCIES = ['EUR', 'CHF', 'GBP', 'USD', 'DKK', 'SEK', 'NOK', 'CZK', 'PLN', 'HUF', 'RON', 'MAD', 'TND', 'CAD'] as const;
export type Currency = (typeof CURRENCIES)[number];
export type Mode = 'equal' | 'custom';
/** Une personne des comptes. Son nom n'est pas gardé : il est relu dans le groupe, et disparaît avec son départ. */
export interface Person {
  id: string;
  memberId: string | null;
  /** Accompagnateur hors du groupe : ses frais reviennent à la personne qui l'a ajouté. */
  guest: { label: string; sponsorId: string } | null;
  /** Ne participe plus aux prochaines dépenses. Les anciennes ne changent pas. */
  out: boolean;
}
export interface Share { personId: string; cents: number; exempt: boolean }
export interface Revision {
  n: number;
  kind: 'planned' | 'actual';
  label: string;
  cents: number;
  currency: Currency;
  /** Montant d'origine, quand la personne a converti elle-même. */
  original: { cents: number; currency: Currency } | null;
  payerId: string | null;
  mode: Mode;
  shares: Share[];
  by: string;
  at: string;
  reason: string | null;
}
export interface Expense { id: string; revisions: Revision[]; cancelled: { by: string; at: string; reason: string | null } | null }
export interface Payment { id: string; fromId: string; toId: string; cents: number; currency: Currency; on: string; by: string; at: string; confirmed: boolean; cancelled: { by: string; at: string } | null }
/** Comptes approuvés tels que lus : ils restent, même si une correction suit. */
export interface Approval { personId: string; rev: number; at: string; balances: Balance[] }
export interface Ledger { rev: number; people: Person[]; expenses: Expense[]; payments: Payment[]; approvals: Approval[] }
export interface Balance { currency: Currency; cents: number }
export const EMPTY: Ledger = { rev: 0, people: [], expenses: [], payments: [], approvals: [] };

/** 10 € à trois : 3,34 €, 3,33 €, 3,33 €. L'ordre est celui des comptes, le même pour tout le monde. */
export function equalShares(cents: number, ids: string[], exempt: ReadonlySet<string>): Share[] {
  const paying = ids.filter((i) => !exempt.has(i)), base = paying.length ? Math.floor(cents / paying.length) : 0;
  let left = cents - base * paying.length;
  return ids.map((personId) => (exempt.has(personId) ? { personId, cents: 0, exempt: true } : { personId, cents: base + (left-- > 0 ? 1 : 0), exempt: false }));
}
export const sum = (n: number[]) => n.reduce((a, b) => a + b, 0);
export const last = (e: Expense) => e.revisions[e.revisions.length - 1];
export const money = (cents: number, currency: Currency) => {
  const n = Math.abs(cents), text = `${Math.floor(n / 100).toString().replace(/\B(?=(\d{3})+$)/g, ' ')},${String(n % 100).padStart(2, '0')}`;
  return `${cents < 0 ? '−' : ''}${text} ${currency === 'EUR' ? '€' : currency}`;
};

/** Qui règle vraiment : un accompagnateur est à la charge de la personne qui l'a ajouté. */
const settler = (l: Ledger, id: string) => l.people.find((p) => p.id === id)?.guest?.sponsorId ?? id;

/** Solde par personne et par devise. Positif : on lui doit. La somme de chaque devise vaut toujours zéro. */
export function balances(l: Ledger): Map<string, Map<Currency, number>> {
  const out = new Map(l.people.filter((p) => !p.guest).map((p) => [p.id, new Map<Currency, number>()]));
  const add = (id: string, currency: Currency, cents: number) => {
    const m = out.get(settler(l, id))!;
    m.set(currency, (m.get(currency) ?? 0) + cents);
  };
  for (const e of l.expenses) {
    const r = last(e);
    if (e.cancelled || r.kind !== 'actual' || !r.payerId) continue;
    add(r.payerId, r.currency, r.cents);
    for (const s of r.shares) add(s.personId, r.currency, -s.cents);
  }
  for (const p of l.payments) {
    if (p.cancelled || !p.confirmed) continue;
    add(p.fromId, p.currency, p.cents);
    add(p.toId, p.currency, -p.cents);
  }
  return out;
}
export const balancesOf = (all: ReturnType<typeof balances>, id: string): Balance[] => [...(all.get(id) ?? [])].filter(([, c]) => c !== 0).map(([currency, cents]) => ({ currency, cents }));

export interface Transfer { fromId: string; toId: string; cents: number; currency: Currency }
/** Proposition pour tout régler : du plus gros montant dû au plus gros montant à recevoir. À égalité, l'ordre des comptes. */
export function settle(l: Ledger): Transfer[] {
  const all = balances(l), out: Transfer[] = [];
  for (const currency of CURRENCIES) {
    const rows = [...all].map(([id, m]) => ({ id, cents: m.get(currency) ?? 0 })).filter((r) => r.cents !== 0);
    for (;;) {
      const from = rows.filter((r) => r.cents < 0).sort((a, b) => a.cents - b.cents)[0], to = rows.filter((r) => r.cents > 0).sort((a, b) => b.cents - a.cents)[0];
      if (!from || !to) break;
      const cents = Math.min(-from.cents, to.cents);
      out.push({ fromId: from.id, toId: to.id, cents, currency });
      from.cents += cents;
      to.cents -= cents;
    }
  }
  return out;
}

/** Totaux par devise, sans jamais les additionner entre elles. */
export function totals(l: Ledger, kind: Revision['kind']): Balance[] {
  const m = new Map<Currency, number>();
  for (const e of l.expenses) {
    const r = last(e);
    if (!e.cancelled && r.kind === kind) m.set(r.currency, (m.get(r.currency) ?? 0) + r.cents);
  }
  return [...m].map(([currency, cents]) => ({ currency, cents }));
}
