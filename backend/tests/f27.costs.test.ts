import { randomUUID } from 'node:crypto';
import { mkdirSync, writeFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { balances, EMPTY, equalShares, settle, sum, type Ledger } from '../src/modules/together/costCalc';
import { adultConsent, newUser, type TestUser } from './helpers';

/** F27 « Partager les frais d'une sortie équitablement ». Personnes et montants fictifs. */
const root = '/api/v1/together';
type M = TestUser & { pid: string };
const join = async (alias: string): Promise<M> => { const u = await newUser(); return { ...u, pid: (await u.put(`${root}/me`, { alias, interests: ['concerts'], ...adultConsent })).body.id }; };
async function setup(...names: string[]) {
  const people: M[] = [];
  for (const n of names) people.push(await join(n));
  const [owner, ...others] = people;
  const g = `${root}/groups/${(await owner.post(`${root}/groups`, { clientId: randomUUID(), name: 'Sorties fictives' })).body.id}`;
  for (const m of others) {
    await owner.post(`${root}/invitations`, { profileId: m.pid });
    const c = (await m.get(root)).body.connections.find((x: any) => x.profile.id === owner.pid);
    await m.post(`${root}/connections/${c.id}/accept`);
    await owner.post(`${g}/invitations`, { profileId: m.pid });
    await m.post(`${g}/accept`);
  }
  const o = (await owner.post(`${g}/outings`, { clientId: randomUUID(), title: 'Sortie fictive', location: 'Lieu fictif', startAt: new Date(Date.now() + 864e5).toISOString() })).body.id;
  return { people, g, path: `${g}/outings/${o}/costs`, outingId: o as string };
}
const change = (u: M, path: string, c: object) => u.post(`${path}/changes`, { change: c });
/** Ouvre les comptes avec tout le groupe, et rend l'identifiant de chaque nom. */
async function start(u: M, path: string) {
  const v = (await u.get(path)).body;
  const r = (await change(u, path, { op: 'start', memberIds: v.members.map((m: any) => m.id) })).body;
  return Object.fromEntries(r.people.map((p: any) => [p.name, p.id])) as Record<string, string>;
}
const actual = (cents: number, payerId: string, ids: string[], more: object = {}) => ({ kind: 'actual', label: 'Dépense fictive', cents, currency: 'EUR', payerId, mode: 'equal', shares: ids.map((personId) => ({ personId })), ...more });
const texts = (v: any) => v.expenses[0].current.shares.map((s: any) => s.text);
const zero = (v: any) => { const m: Record<string, number> = {}; for (const p of v.people) for (const b of p.balances) m[b.currency] = (m[b.currency] ?? 0) + b.cents; return Object.values(m).every((n) => n === 0); };
const fixtures: Record<string, unknown> = {};

describe('F27 — calcul', () => {
  it('centimes : la somme est exacte pour tout montant et tout nombre de personnes', () => {
    for (let n = 1; n <= 9; n++) for (const c of [1, 2, 10, 99, 1000, 1001, 12_345]) {
      const s = equalShares(c, Array.from({ length: n }, (_, i) => `p${i}`), new Set());
      expect([sum(s.map((x) => x.cents)), Math.max(...s.map((x) => x.cents)) - Math.min(...s.map((x) => x.cents)) <= 1]).toEqual([c, true]);
    }
  });
  it('règlements proposés : tout revient à zéro, sans mélanger les devises', () => {
    const person = (id: string) => ({ id, memberId: id, guest: null, out: false });
    const e = (id: string, payerId: string, cents: number, currency: 'EUR' | 'CHF') => ({ id, cancelled: null, revisions: [{ n: 1, kind: 'actual' as const, label: 'x', cents, currency, original: null, payerId, mode: 'equal' as const, shares: equalShares(cents, ['a', 'b', 'c'], new Set()), by: 'a', at: '', reason: null }] });
    const l: Ledger = { ...EMPTY, people: ['a', 'b', 'c'].map(person), expenses: [e('1', 'a', 1000, 'EUR'), e('2', 'b', 500, 'EUR'), e('3', 'c', 900, 'CHF')] };
    const t = settle(l), left = balances(l);
    for (const x of t) { left.get(x.fromId)!.set(x.currency, left.get(x.fromId)!.get(x.currency)! + x.cents); left.get(x.toId)!.set(x.currency, left.get(x.toId)!.get(x.currency)! - x.cents); }
    expect([...left.values()].flatMap((m) => [...m.values()]).every((n) => n === 0)).toBe(true);
    expect(t.filter((x) => x.currency === 'CHF')).toEqual([{ fromId: 'a', toId: 'c', cents: 300, currency: 'CHF' }, { fromId: 'b', toId: 'c', cents: 300, currency: 'CHF' }]);
  });
});

describe('F27 — comptes d’une sortie', () => {
  it('recette : 10 € à trois, accompagnateur exonéré, avance, requête rejouée, soldes à zéro, plafond invisible', async () => {
    const { people: [a, b, c], path } = await setup('Alba', 'Bilal', 'Cléo');
    const p = await start(a, path), id = randomUUID(), body = { op: 'expense', id, expense: actual(1000, p.Alba, [p.Alba, p.Bilal, p.Cléo], { label: 'Billets fictifs' }) };
    const v = (await change(a, path, body)).body;
    expect(texts(v)).toEqual(['3,34 €', '3,33 €', '3,33 €']);
    // Rejouée : ni doublon, ni nouvelle version. Même identifiant, autre contenu : refusé.
    const again = (await change(a, path, body)).body;
    expect([again.expenses.length, again.rev]).toEqual([1, v.rev]);
    expect((await change(a, path, { ...body, expense: { ...body.expense, cents: 1100 } })).status).toBe(409);
    // Accompagnateur exonéré : les parts payées ne changent pas.
    const guest = randomUUID();
    await change(b, path, { op: 'addGuest', id: guest, label: 'Accompagnateur fictif' });
    const g = (await change(a, path, { op: 'correct', id, n: 1, reason: 'Accompagnateur gratuit', expense: { ...body.expense, shares: [...body.expense.shares, { personId: guest, exempt: true }] } })).body;
    expect([texts(g), g.expenses[0].history.length, g.expenses[0].current.reason]).toEqual([['3,34 €', '3,33 €', '3,33 €', 'exonéré·e'], 1, 'Accompagnateur gratuit']);
    // Bilal rembourse 3,33 € : déclaré, puis compté quand Alba confirme.
    const pay = randomUUID(), today = new Date().toISOString().slice(0, 10);
    const said = (await change(b, path, { op: 'payment', id: pay, fromId: p.Bilal, toId: p.Alba, cents: 333, currency: 'EUR', on: today })).body;
    expect([said.payments[0].confirmed, said.people.find((x: any) => x.me).balanceText]).toEqual([false, 'vous devez 3,33 €']);
    expect((await change(b, path, { op: 'confirmPayment', id: pay })).status).toBe(403);
    const done = (await change(a, path, { op: 'confirmPayment', id: pay })).body;
    expect([zero(done), done.people.map((x: any) => x.balanceText)]).toEqual([true, ['on vous doit 3,33 €', 'à jour', 'doit 3,33 €', 'à la charge de Bilal']]);
    expect(done.settle).toMatchObject([{ from: 'Cléo', to: 'Alba', text: '3,33 €' }]);
    // Plafond et frais personnels : jamais dans la réponse d'une autre personne.
    const mine = (await c.put(`${path}/private`, { capCents: 300, items: [{ id: randomUUID(), label: 'Taxi privé fictif', cents: 1234, currency: 'EUR' }] })).body;
    expect(mine.cap).toEqual({ spentText: '15,67 €', over: true, gapText: '12,67 €' });
    for (const u of [a, b]) {
      const seen = (await u.get(path)).body;
      expect([seen.private, seen.cap]).toEqual([null, null]);
      expect(JSON.stringify(seen)).not.toMatch(/Taxi|1234|12,34|15,67|capCents":300/);
    }
    fixtures.costs = done; fixtures.mine = (await c.get(path)).body;
  });

  it('approuver, corriger, relire : l’accord d’avant reste écrit et ne vaut plus', async () => {
    const { people: [a, b], path } = await setup('Dina', 'Ezra');
    const p = await start(a, path), id = randomUUID();
    const v = (await change(a, path, { op: 'expense', id, expense: actual(1000, p.Dina, [p.Dina, p.Ezra]) })).body;
    await change(b, path, { op: 'approve', rev: v.rev });
    // Une prévision ne change aucun solde : l'accord tient.
    await change(a, path, { op: 'expense', id: randomUUID(), expense: { ...actual(5000, p.Dina, [p.Dina, p.Ezra]), kind: 'planned', payerId: null } });
    expect((await b.get(path)).body.approval.state).toBe('now');
    const preview = await a.post(`${path}/preview`, { id, expense: actual(1200, p.Dina, [p.Dina, p.Ezra]) });
    expect([preview.body.approved, preview.body.audience, preview.body.shares.map((s: any) => s.text)]).toEqual([['Ezra'], ['Dina', 'Ezra'], ['6,00 €', '6,00 €']]);
    await change(a, path, { op: 'correct', id, n: 1, reason: 'Ticket relu', expense: actual(1200, p.Dina, [p.Dina, p.Ezra]) });
    const seen = (await b.get(path)).body;
    expect(seen.approval).toMatchObject({ state: 'before', beforeText: 'vous devez 5,00 €', nowText: 'vous devez 6,00 €' });
    expect((await change(b, path, { op: 'approve', rev: v.rev })).body.error.code).toBe('costs_changed');
    // Deux corrections depuis la même version : la seconde est refusée.
    expect((await change(a, path, { op: 'correct', id, n: 1, expense: actual(900, p.Dina, [p.Dina, p.Ezra]) })).body.error.code).toBe('expense_changed');
    expect((await change(b, path, { op: 'correct', id, n: 2, expense: actual(900, p.Dina, [p.Dina, p.Ezra]) })).status).toBe(403);
    fixtures.before = seen;
    const off = (await change(a, path, { op: 'cancel', id, n: 2, reason: 'Remboursé par la salle' })).body;
    expect([off.expenses[0].cancelled.reason, off.expenses[0].history.length, off.people.map((x: any) => x.balanceText)]).toEqual(['Remboursé par la salle', 1, ['à jour', 'à jour']]);
  });

  it('une personne part : ses montants restent, son pseudo non ; les prochaines parts sont sans elle', async () => {
    const { people: [a, b, c], g, path } = await setup('Fadi', 'Gaby', 'Hugo');
    const p = await start(a, path), id = randomUUID();
    await change(a, path, { op: 'expense', id, expense: actual(900, p.Fadi, [p.Fadi, p.Gaby, p.Hugo]) });
    await change(b, path, { op: 'leave', personId: p.Gaby });
    expect((await change(a, path, { op: 'expense', id: randomUUID(), expense: actual(900, p.Fadi, [p.Fadi, p.Gaby]) })).body.error.code).toBe('person_out');
    // Corriger le libellé d'une ancienne dépense garde ses parts.
    expect((await change(a, path, { op: 'correct', id, n: 1, expense: actual(900, p.Fadi, [p.Fadi, p.Gaby, p.Hugo], { label: 'Autre' }) })).status).toBe(200);
    await b.del(`${g}/membership`);
    const v = (await c.get(path)).body;
    expect([v.people.map((x: any) => [x.name, x.gone]), zero(v), v.people[1].balances[0].cents]).toEqual([[['Fadi', false], ['Personne partie 1', true], ['Hugo', false]], true, -300]);
    expect(JSON.stringify(v)).not.toContain('Gaby');
    expect((await b.get(path)).status).toBe(404);
    // Supprimer son compte ne casse pas les comptes des autres.
    await prisma.user.delete({ where: { id: b.userId } });
    expect(zero((await a.get(path)).body)).toBe(true);
  });

  it('devises séparées, conversion faite par la personne, montants choisis exacts', async () => {
    const { people: [a], path } = await setup('Ines', 'Jade');
    const p = await start(a, path), both = [p.Ines, p.Jade];
    await change(a, path, { op: 'expense', id: randomUUID(), expense: actual(1000, p.Ines, both) });
    const v = (await change(a, path, { op: 'expense', id: randomUUID(), expense: actual(2000, p.Jade, both, { currency: 'CHF' }) })).body;
    expect([v.currencies, v.totals.actual.map((t: any) => t.text), v.people[1].balanceText]).toEqual([2, ['10,00 €', '20,00 CHF'], 'doit 5,00 €, doit recevoir 10,00 CHF']);
    const c = (await change(a, path, { op: 'expense', id: randomUUID(), expense: actual(950, p.Ines, both, { original: { cents: 1000, currency: 'CHF' } }) })).body;
    expect(c.expenses[2].current.originalText).toBe('10,00 CHF');
    const custom = (x: number, y: number) => ({ op: 'expense', id: randomUUID(), expense: { ...actual(1000, p.Ines, []), mode: 'custom', shares: [{ personId: p.Ines, cents: x }, { personId: p.Jade, cents: y }] } });
    expect((await change(a, path, custom(700, 299))).body.error.message).toBe('Il manque 0,01 € dans les parts');
    expect((await change(a, path, custom(700, 301))).body.error.message).toBe('Les parts dépassent le total de 0,01 €');
    expect((await change(a, path, custom(700, 300))).status).toBe(200);
    fixtures.currencies = (await a.get(path)).body;
  });

  it('hors des comptes : aucun montant, aucune écriture ; ajouté ensuite, avec une audience annoncée', async () => {
    const { people: [a, b, c], path, outingId } = await setup('Karl', 'Lina', 'Moïse');
    const v0 = (await b.get(path)).body, lina = v0.members.find((m: any) => m.name === 'Lina').id;
    expect([v0.started, v0.audience]).toEqual([false, ['Karl']]);
    fixtures.empty = v0;
    const v = (await change(b, path, { op: 'start', memberIds: [lina] })).body, me = v.meId;
    await change(b, path, { op: 'expense', id: randomUUID(), expense: actual(4242, me, [me], { label: 'Secret fictif' }) });
    const out = (await c.get(path)).body;
    expect([out.sees, out.count, JSON.stringify(out).match(/4242|42,42|Secret/)]).toEqual([false, 1, null]);
    fixtures.outside = out;
    expect((await change(c, path, { op: 'addGuest', id: randomUUID(), label: 'x' })).status).toBe(403);
    // L'organisateur lit sans participer.
    expect((await a.get(path)).body.expenses.length).toBe(1);
    const moise = (await b.get(path)).body.members.find((m: any) => m.name === 'Moïse').id;
    expect((await change(b, path, { op: 'addMember', memberId: moise })).body.audience).toEqual(['Karl', 'Lina', 'Moïse']);
    expect((await c.get(path)).body.sees).toBe(true);
    const raw = JSON.stringify(await prisma.$queryRaw`SELECT "content" FROM "TogetherLedger" WHERE "outingId" = ${outingId}`);
    expect(raw).not.toMatch(/Secret|4242/);
    const x = (await b.get('/api/v1/me/export')).body.togetherCosts;
    expect([x.shared[0].expenses[0].myCents, x.private]).toEqual([4242, []]);
    if (process.env.FIXTURES) { mkdirSync('../mobile/test/fixtures', { recursive: true }); writeFileSync('../mobile/test/fixtures/costs.json', `${JSON.stringify(fixtures, null, 1)}\n`); }
  });

  it('deux ajouts au même instant : les deux restent, une seule fois chacun', async () => {
    const { people: [a, b], path } = await setup('Nour', 'Omar');
    const p = await start(a, path), both = [p.Nour, p.Omar];
    const [x, y] = [{ op: 'expense', id: randomUUID(), expense: actual(100, p.Nour, both) }, { op: 'expense', id: randomUUID(), expense: actual(301, p.Omar, both) }];
    const r = await Promise.all([change(a, path, x), change(b, path, y), change(a, path, x), change(b, path, y)]);
    expect(r.map((z) => z.status)).toEqual([200, 200, 200, 200]);
    const v = (await a.get(path)).body;
    expect([v.expenses.length, zero(v)]).toEqual([2, true]);
  });
});
