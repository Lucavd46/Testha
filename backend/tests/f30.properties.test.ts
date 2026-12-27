import { describe, expect, it } from 'vitest';
import { detectConflicts, findFreeSlot, isImmovable, overlaps, type Slot } from '../src/modules/calendar/conflicts';
import { windowOf } from '../src/modules/help/coverage';
import { afterStart, beforeStart } from '../src/modules/planner/doorToDoor';
import { balances, CURRENCIES, equalShares, settle, sum, totals, type Currency, type Expense, type Ledger, type Person } from '../src/modules/together/costCalc';
import { compare, freeSpans, type FreeAnswer, type Guest, type Period } from '../src/modules/together/consultCalc';
import { addLocalDays, atLocalTime, fmtHm, fromLocalDateStr, localDateStr, startOfLocalDay } from '../src/lib/tz';

/**
 * F30 : règles vraies pour TOUTES les données, essayées sur des milliers de cas tirés au hasard.
 * Le tirage part d'une graine fixe : un échec donne le numéro du cas, et se rejoue à l'identique.
 */
class Draw {
  constructor(private s: number) {}
  next() {
    // mulberry32
    this.s = (this.s + 0x6d2b79f5) | 0;
    let t = Math.imul(this.s ^ (this.s >>> 15), 1 | this.s);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  }
  int(min: number, max: number) { return min + Math.floor(this.next() * (max - min + 1)); }
  pick<T>(a: readonly T[]) { return a[this.int(0, a.length - 1)]; }
  chance(p: number) { return this.next() < p; }
}
function forAll(n: number, f: (d: Draw) => void) {
  for (let i = 1; i <= n; i++) {
    try {
      f(new Draw(i));
    } catch (e) {
      throw new Error(`Cas ${i} : ${(e as Error).message}`, { cause: e });
    }
  }
}
const ZONES = ['Europe/Paris', 'America/New_York', 'Asia/Tokyo', 'Pacific/Auckland', 'Indian/Reunion', 'America/St_Johns'];
/** Les deux nuits de changement d'heure de 2027 reviennent souvent dans le tirage. */
const DAYS = ['2027-01-16', '2027-02-28', '2027-03-14', '2027-03-28', '2027-06-30', '2027-10-31', '2027-11-07', '2027-12-31'];
const hhmm = (d: Draw, step = 1) => `${String(d.int(0, 23)).padStart(2, '0')}:${String(d.int(0, 59 / step | 0) * step).padStart(2, '0')}`;
const MIN = 60_000;

describe('F30 — centimes', () => {
  it('parts égales : la somme est exacte, personne ne paie plus d’un centime de plus qu’un autre', () => {
    forAll(3000, (d) => {
      const ids = Array.from({ length: d.int(1, 12) }, (_, i) => `p${i}`);
      const exempt = new Set(ids.filter(() => d.chance(0.25)));
      const cents = d.int(0, 5_000_000);
      const s = equalShares(cents, ids, exempt);
      const paying = s.filter((x) => !x.exempt);
      expect(s.map((x) => x.personId)).toEqual(ids);
      expect(s.every((x) => Number.isInteger(x.cents) && x.cents >= 0)).toBe(true);
      expect(s.filter((x) => x.exempt).every((x) => x.cents === 0)).toBe(true);
      expect(sum(s.map((x) => x.cents))).toBe(paying.length ? cents : 0);
      if (paying.length) expect(Math.max(...paying.map((x) => x.cents)) - Math.min(...paying.map((x) => x.cents))).toBeLessThanOrEqual(1);
    });
  });

  /** Des comptes quelconques : accompagnateurs, exonérations, corrections, annulations, plusieurs devises, remboursements. */
  function ledger(d: Draw): Ledger {
    const n = d.int(2, 7);
    const people: Person[] = Array.from({ length: n }, (_, i) => ({ id: `p${i}`, memberId: `m${i}`, guest: null, out: d.chance(0.1) }));
    for (let i = 0; i < d.int(0, 2); i++) people.push({ id: `g${i}`, memberId: null, guest: { label: 'Accompagnateur fictif', sponsorId: `p${d.int(0, n - 1)}` }, out: false });
    const at = '2027-01-16T20:00:00.000Z';
    const members = people.filter((p) => !p.guest).map((p) => p.id);
    const used = [d.pick(CURRENCIES), d.pick(CURRENCIES)];
    const revision = (k: number) => {
      const ids = people.map((p) => p.id).filter(() => d.chance(0.8));
      const who = ids.length ? ids : [members[0]];
      const cents = d.int(1, 300_000);
      const shares = equalShares(cents, who, new Set(who.slice(1).filter(() => d.chance(0.2))));
      return { n: k, kind: d.chance(0.8) ? 'actual' as const : 'planned' as const, label: 'Dépense fictive', cents, currency: d.pick(used), original: null, payerId: d.pick(members), mode: 'equal' as const, shares, by: members[0], at, reason: null };
    };
    const expenses: Expense[] = Array.from({ length: d.int(0, 8) }, (_, i) => ({ id: `e${i}`, revisions: Array.from({ length: d.int(1, 3) }, (_, k) => revision(k + 1)), cancelled: d.chance(0.15) ? { by: members[0], at, reason: null } : null }));
    const payments = Array.from({ length: d.int(0, 4) }, (_, i) => {
      const from = d.pick(members);
      const to = d.pick(members.filter((m) => m !== from));
      return { id: `r${i}`, fromId: from, toId: to, cents: d.int(1, 50_000), currency: d.pick(used), on: '2027-01-17', by: from, at, confirmed: d.chance(0.6), cancelled: d.chance(0.1) ? { by: from, at } : null };
    });
    return { rev: 1, people, expenses, payments, approvals: [] };
  }
  const nets = (l: Ledger, c: Currency) => [...balances(l)].map(([id, m]) => [id, m.get(c) ?? 0] as const);

  it('soldes : chaque devise s’annule au centime, sans jamais se mélanger à une autre', () => {
    forAll(2000, (d) => {
      const l = ledger(d);
      for (const c of CURRENCIES) expect(sum(nets(l, c).map(([, v]) => v))).toBe(0);
      expect(totals(l, 'actual').every((t) => Number.isInteger(t.cents) && t.cents > 0)).toBe(true);
      // Un accompagnateur n'a jamais de solde : il est à la charge de la personne qui l'a ajouté.
      expect([...balances(l).keys()].some((id) => id.startsWith('g'))).toBe(false);
    });
  });
  it('règlement proposé : une fois confirmé, tous les soldes sont à zéro, en moins de virements que de personnes', () => {
    forAll(2000, (d) => {
      const l = ledger(d);
      const t = settle(l);
      expect(t.every((x) => x.cents > 0 && x.fromId !== x.toId)).toBe(true);
      const done: Ledger = { ...l, payments: [...l.payments, ...t.map((x, i) => ({ id: `s${i}`, ...x, on: '2027-01-18', by: x.fromId, at: '2027-01-18T10:00:00.000Z', confirmed: true, cancelled: null }))] };
      for (const c of CURRENCIES) {
        expect(nets(done, c).every(([, v]) => v === 0)).toBe(true);
        const owing = nets(l, c).filter(([, v]) => v !== 0).length;
        expect(t.filter((x) => x.currency === c).length).toBeLessThanOrEqual(Math.max(0, owing - 1));
      }
      expect(settle(done)).toEqual([]);
    });
  });
});

describe('F30 — intervalles de temps', () => {
  it('jours et heures locales : le même jour, la même heure, même la nuit d’un changement d’heure', () => {
    forAll(3000, (d) => {
      const tz = d.pick(ZONES);
      const day = d.pick(DAYS);
      const noon = atLocalTime(fromLocalDateStr(day, tz), '12:00', tz);
      expect(localDateStr(noon, tz)).toBe(day);
      expect(startOfLocalDay(noon, tz).getTime()).toBe(fromLocalDateStr(day, tz).getTime());
      const n = d.int(-400, 400);
      const moved = addLocalDays(noon, n, tz);
      expect(fmtHm(moved, tz)).toBe('12:00');
      expect(addLocalDays(moved, -n, tz).getTime()).toBe(noon.getTime());
      // Heure qui existe ce jour-là : relue à l'identique. Sinon elle est repoussée, jamais avancée.
      const hm = hhmm(d);
      const at = atLocalTime(noon, hm, tz);
      expect(localDateStr(at, tz)).toBe(day);
      expect(fmtHm(at, tz) >= hm).toBe(true);
    });
  });

  it('« 0 h 30 » après une sortie est après elle, à moins d’un jour ; « 23 h 45 » avant est avant', () => {
    forAll(3000, (d) => {
      const tz = d.pick(ZONES);
      const start = atLocalTime(fromLocalDateStr(d.pick(DAYS), tz), hhmm(d, 5), tz);
      const hm = hhmm(d, 5);
      const [a, b] = [afterStart(hm, start, tz).getTime() - start.getTime(), start.getTime() - beforeStart(hm, start, tz).getTime()];
      expect(a > 0 && a <= 25 * 60 * MIN).toBe(true);
      expect(b >= 0 && b <= 25 * 60 * MIN).toBe(true);
    });
  });

  it('plage d’aide : jamais vide ni à l’envers, y compris après minuit', () => {
    forAll(2000, (d) => {
      const tz = d.pick(ZONES);
      const [windowStart, windowEnd] = [hhmm(d, 15), hhmm(d, 15)];
      const w = windowOf({ windowStart, windowEnd, durationMinutes: 30 }, d.pick(DAYS), undefined, tz);
      // La nuit où une heure n'existe pas, une plage entière peut se réduire à rien : elle ne devient jamais négative.
      expect(w.to.getTime()).toBeGreaterThanOrEqual(w.from.getTime());
      expect(w.to.getTime() - w.from.getTime()).toBeLessThanOrEqual(25 * 60 * MIN);
    });
  });

  it('conflits : exactement les paires qui se chevauchent ; une proposition ne tombe sur rien et ne touche aucun soin', () => {
    forAll(600, (d) => {
      const tz = d.pick(ZONES);
      const day = fromLocalDateStr(d.pick(DAYS), tz);
      const slots: Slot[] = Array.from({ length: d.int(2, 9) }, (_, i) => {
        const startAt = new Date(atLocalTime(day, '07:00', tz).getTime() + d.int(0, 64) * 15 * MIN);
        return { id: `s${i}`, title: `Élément ${i}`, category: d.pick(['CARE', 'HUMAN_AID', 'LEISURE', 'COURSE', 'ROUTINE'] as unknown as Slot['category'][]), startAt, endAt: new Date(startAt.getTime() + d.int(1, 12) * 15 * MIN), isFixed: d.chance(0.3) };
      });
      const key = (a: Slot, b: Slot) => [a.id, b.id].sort().join('+');
      const expected = slots.flatMap((a, i) => slots.slice(i + 1).filter((b) => a.startAt < b.endAt && b.startAt < a.endAt).map((b) => key(a, b))).sort();
      const found = detectConflicts(slots, tz);
      expect(found.map((c) => key(c.a, c.b)).sort()).toEqual(expected);
      for (const c of found) {
        if (!c.proposedSlot) continue;
        const target = slots.find((s) => s.id === c.proposedSlot!.eventId)!;
        expect(isImmovable(target)).toBe(false);
        expect(c.proposedSlot.endAt.getTime() - c.proposedSlot.startAt.getTime()).toBe(target.endAt.getTime() - target.startAt.getTime());
        expect(slots.some((s) => s.id !== target.id && overlaps(s, c.proposedSlot!))).toBe(false);
      }
      const now = new Date(atLocalTime(day, '12:00', tz).getTime() + d.int(0, 60) * MIN);
      const free = findFreeSlot(slots[0], slots, 8, 23, tz, now);
      if (free) expect(free.startAt.getTime()).toBeGreaterThanOrEqual(now.getTime());
    });
  });

  it('créneau commun : comparé à une recherche exhaustive, quart d’heure par quart d’heure', () => {
    forAll(400, (d) => {
      const tz = d.pick(ZONES);
      const fromDay = d.pick(DAYS);
      const days = [0, 1, 2].map((n) => localDateStr(addLocalDays(fromLocalDateStr(fromDay, tz), n, tz), tz));
      const p: Period = { fromDay, toDay: days[2], timeZone: tz, durationMin: d.pick([60, 90, 120]) };
      const answer = (): FreeAnswer => ({ ranges: Array.from({ length: d.int(1, 4) }, () => ({ date: d.pick(days), from: hhmm(d, 15), to: hhmm(d, 15) })), travelMin: d.pick([null, 0, 15, 30]), validFrom: days[0], validTo: days[2], timeZone: tz });
      const guests: Guest[] = Array.from({ length: d.int(2, 5) }, (_, i) => ({ id: `g${i}`, required: i === 0 || d.chance(0.6), declined: d.chance(0.1), answer: d.chance(0.85) ? answer() : null }));
      const now = new Date(fromLocalDateStr(fromDay, tz).getTime() - 60 * MIN);
      const r = compare(guests, p, now);

      // Plages libres : réunies, dans l'ordre, sans chevauchement.
      for (const g of guests) if (g.answer) freeSpans(g.answer).reduce((prev, [s, e]) => { expect(s >= prev && e > s).toBe(true); return e; }, -Infinity);

      const live = guests.filter((g) => g.required || !g.declined).map((g) => ({ ...g, spans: g.answer && !g.declined ? freeSpans(g.answer) : [] }));
      const fits = (g: (typeof live)[number], s: number) => g.spans.some(([a, b]) => a <= s && b >= s + p.durationMin * MIN);
      const [first, end] = [fromLocalDateStr(fromDay, tz).getTime(), addLocalDays(fromLocalDateStr(days[2], tz), 1, tz).getTime()];
      let everyone = false;
      let required = false;
      for (let s = first; s < end; s += 15 * MIN) {
        const yes = live.filter((g) => fits(g, s));
        if (!yes.length) continue;
        if (yes.length === live.length) everyone = true;
        if (live.every((g) => !g.required || fits(g, s))) required = true;
      }
      // Rien d'inventé, rien d'oublié.
      expect(r.proposals[0]?.kind === 'ALL').toBe(everyone);
      expect(['ALL', 'REQUIRED'].includes(r.proposals[0]?.kind)).toBe(required);
      if (required) expect(r.state).not.toBe('NO_COMMON');
      for (const s of r.proposals) {
        expect(s.endAt.getTime() - s.startAt.getTime()).toBe(p.durationMin * MIN);
        expect(s.yes).toBe(live.filter((g) => fits(g, s.startAt.getTime())).length);
        expect(s.yes + s.no.required + s.no.optional + s.waiting.required + s.waiting.optional).toBe(s.total);
        expect(s.until.getTime()).toBeGreaterThanOrEqual(s.endAt.getTime());
      }
    });
  });
});
