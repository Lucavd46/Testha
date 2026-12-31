import { randomUUID } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { localDateStr } from '../src/lib/tz';
import { purgeAccounts } from '../src/modules/auth/retention';
import { checkSlot, compare, freeSpans, tradeOff, type FreeAnswer, type FreeRange, type Guest, type Period } from '../src/modules/together/consultCalc';
import { adultConsent, newUser, type TestUser } from './helpers';

/** F17 « Trouver un créneau commun en préservant les agendas » : recette du fichier de vagues. Comptes et plages fictifs. */
const TZ = 'Europe/Paris';
const period = (fromDay: string, toDay: string, durationMin = 120): Period => ({ fromDay, toDay, timeZone: TZ, durationMin });
const free = (p: Period, ranges: [string, string, string][], extra: Partial<FreeAnswer> = {}): FreeAnswer => ({
  ranges: ranges.map(([date, from, to]): FreeRange => ({ date, from, to })), travelMin: null, validFrom: p.fromDay, validTo: p.toDay, timeZone: TZ, ...extra,
});
const guest = (id: string, answer: FreeAnswer | null, extra: Partial<Guest> = {}): Guest => ({ id, required: true, declined: false, answer, ...extra });
const NOW = new Date('2027-01-04T08:00:00Z');
const iso = (d: Date) => d.toISOString();

describe('F17 — calcul des créneaux communs', () => {
  const p = period('2027-01-08', '2027-01-10');

  it('une réponse absente : en attente, jamais un accord', () => {
    const a = free(p, [['2027-01-08', '19:00', '23:00']]);
    const r = compare([guest('a', a), guest('b', a), guest('c', null)], p, NOW);
    expect(r).toMatchObject({ state: 'WAITING', waiting: 1 });
    expect(r.proposals[0]).toMatchObject({ kind: 'WAITING', yes: 2, total: 3, waiting: { required: 1, optional: 0 } });
    expect(tradeOff(r.proposals[0])).toBe('1 réponse indispensable attendue');
    expect(compare([guest('a', null)], p, NOW)).toEqual({ state: 'WAITING', waiting: 1, proposals: [] });
  });

  it('une plage après minuit se poursuit le lendemain, même coupée en deux', () => {
    const a = free(p, [['2027-01-08', '22:00', '02:00']]);
    const b = free(p, [['2027-01-08', '23:30', '00:00'], ['2027-01-09', '00:00', '03:00']]);
    const r = compare([guest('a', a), guest('b', b)], p, NOW);
    expect(r.state).toBe('ALL_ANSWERED');
    expect(r.proposals).toHaveLength(1);
    expect([iso(r.proposals[0].startAt), iso(r.proposals[0].endAt), iso(r.proposals[0].until)]).toEqual(['2027-01-08T22:30:00.000Z', '2027-01-09T00:30:00.000Z', '2027-01-09T01:00:00.000Z']);
    expect(tradeOff(r.proposals[0])).toBe('Tout le monde peut');
  });

  it('changement d’heure : la durée est réelle, pas celle de l’horloge', () => {
    const spring = period('2027-03-27', '2027-03-28', 180);
    // 01:00 à 04:00 ne dure que deux heures la nuit du passage à l'heure d'été.
    expect(freeSpans(free(spring, [['2027-03-28', '01:00', '04:00']])).map(([s, e]) => (e - s) / 3600_000)).toEqual([2]);
    const short = free(spring, [['2027-03-28', '01:00', '04:00']]);
    expect(compare([guest('a', short), guest('b', short)], spring, NOW).proposals).toEqual([]);
    expect(compare([guest('a', short), guest('b', short)], spring, NOW).state).toBe('NO_COMMON');
    const night = free(spring, [['2027-03-27', '23:00', '04:00']]);
    const r = compare([guest('a', night), guest('b', night)], spring, NOW).proposals[0];
    expect([iso(r.startAt), iso(r.endAt), iso(r.until)]).toEqual(['2027-03-27T22:00:00.000Z', '2027-03-28T01:00:00.000Z', '2027-03-28T02:00:00.000Z']);
    // Retour à l'heure d'hiver : une heure de plus.
    expect(freeSpans(free(period('2027-10-30', '2027-10-31'), [['2027-10-30', '23:00', '04:00']])).map(([s, e]) => (e - s) / 3600_000)).toEqual([6]);
  });

  it('la limite de trajet réduit la plage des deux côtés', () => {
    const a = free(p, [['2027-01-08', '18:00', '23:00']], { travelMin: 30 }), b = free(p, [['2027-01-08', '18:00', '23:00']]);
    const s = compare([guest('a', a), guest('b', b)], p, NOW).proposals[0];
    expect([iso(s.startAt), iso(s.until)]).toEqual(['2027-01-08T17:30:00.000Z', '2027-01-08T21:30:00.000Z']);
    const far = free(p, [['2027-01-08', '18:00', '23:00']], { travelMin: 100 });
    expect(compare([guest('a', far), guest('b', b)], p, NOW).state).toBe('NO_COMMON');
  });

  it('indispensable ou facultatif : trois propositions au plus, compromis expliqués, la meilleure d’abord', () => {
    const week = period('2027-01-08', '2027-01-14');
    const a = free(week, [8, 9, 10, 11, 12].map((d): [string, string, string] => [`2027-01-${String(d).padStart(2, '0')}`, '19:00', '22:00']));
    const c = free(week, [['2027-01-11', '19:00', '22:00']]);
    const r = compare([guest('a', a), guest('b', a), guest('c', c, { required: false })], week, NOW);
    expect(r.state).toBe('ALL_ANSWERED');
    expect(r.proposals.map((s) => [localDateStr(s.startAt, TZ), s.kind, s.yes, tradeOff(s)])).toEqual([
      ['2027-01-11', 'ALL', 3, 'Tout le monde peut'],
      ['2027-01-08', 'REQUIRED', 2, '1 personne facultative ne peut pas'],
      ['2027-01-09', 'REQUIRED', 2, '1 personne facultative ne peut pas'],
    ]);
    // La même personne, indispensable : un seul créneau reste.
    expect(compare([guest('a', a), guest('b', a), guest('c', c)], week, NOW).proposals.map((s) => s.kind)).toEqual(['ALL']);
    // Facultative et absente : elle ne compte plus. Indispensable et absente : rien n'est possible.
    expect(compare([guest('a', a), guest('c', null, { required: false, declined: true })], week, NOW)).toMatchObject({ state: 'ALL_ANSWERED', waiting: 0 });
    const blocked = compare([guest('a', a), guest('c', null, { declined: true })], week, NOW);
    expect(blocked.state).toBe('NO_COMMON');
    expect(blocked.proposals[0]).toMatchObject({ kind: 'PARTIAL', no: { required: 1, optional: 0 } });
  });

  it('en dehors des dates de la réponse, elle reste attendue', () => {
    const a = free(p, [['2027-01-10', '14:00', '18:00']]);
    const b = free(p, [['2027-01-08', '14:00', '18:00']], { validTo: '2027-01-09' });
    expect(checkSlot([guest('a', a), guest('b', b)], new Date('2027-01-10T13:00:00Z'), p)).toMatchObject({ kind: 'WAITING', yes: 1 });
    expect(checkSlot([guest('a', a), guest('b', { ...b, validTo: '2027-01-10' })], new Date('2027-01-10T13:00:00Z'), p).kind).toBe('PARTIAL');
    expect(compare([guest('a', a), guest('b', b)], p, NOW)).toMatchObject({ state: 'WAITING', waiting: 0 });
  });

  it('rien dans le passé, début arrondi au quart d’heure', () => {
    const a = free(p, [['2027-01-08', '19:00', '23:00']]);
    expect(iso(compare([guest('a', a)], p, new Date('2027-01-08T18:07:00Z')).proposals[0].startAt)).toBe('2027-01-08T18:15:00.000Z');
    expect(compare([guest('a', a)], p, new Date('2027-01-08T21:30:00Z')).proposals).toEqual([]);
  });
});

// ── Par l'API ──
const root = '/api/v1/together';
type M = TestUser & { pid: string };
async function join(alias: string): Promise<M> {
  const u = await newUser();
  const r = await u.put(root + '/me', { alias, interests: [], ...adultConsent });
  expect(r.status).toBe(200);
  return { ...u, pid: r.body.id };
}
async function makeGroup(owner: M, ...members: M[]) {
  const path = `${root}/groups/${(await owner.post(root + '/groups', { clientId: randomUUID(), name: 'Sorties du samedi' })).body.id}`;
  for (const m of members) {
    await owner.post(root + '/invitations', { profileId: m.pid });
    const c = (await m.get(root)).body.connections.find((x: any) => x.profile.id === owner.pid);
    await m.post(`${root}/connections/${c.id}/accept`);
    await owner.post(path + '/invitations', { profileId: m.pid });
    expect((await m.post(path + '/accept')).status).toBe(204);
  }
  return path;
}
const dayIn = (n: number) => localDateStr(new Date(Date.now() + n * 86400_000), TZ);
const read = async (u: M, url: string) => (await u.get(url)).body;
async function ask(u: M, path: string, extra: object = {}) {
  const r = await u.post(path + '/consults', { clientId: randomUUID(), title: 'Un verre ensemble', fromDay: dayIn(5), toDay: dayIn(9), durationMin: 120, ...extra });
  expect(r.status, JSON.stringify(r.body)).toBe(201);
  return `${path}/consults/${r.body.id}`;
}
const evening = (n: number, from = '19:00', to = '23:00') => ({ date: dayIn(n), from, to });

describe('F17 — recette : trois membres, une réponse absente', () => {
  it('attente, relance, événement privé jamais transmis, membre retiré puis recalcul, confirmation revérifiée', async () => {
    const [ana, ben, cleo] = [await join('Ana'), await join('Ben'), await join('Cleo')];
    const path = await makeGroup(ana, ben, cleo);
    // Un événement privé existe dans le planning de Ben. Il ne doit apparaître nulle part ailleurs.
    const secret = 'Rendez-vous secret ' + randomUUID().slice(0, 8);
    const start = new Date(Date.now() + 5 * 86400_000);
    expect((await ben.post('/api/v1/calendar', { title: secret, category: 'PERSONAL', startAt: start.toISOString(), endAt: new Date(start.getTime() + 3600_000).toISOString() })).status).toBeLessThan(300);
    const url = await ask(ana, path);

    // Notification : le titre de la consultation, rien d'autre.
    const seen = (await ben.get(root + '/activity')).body.items.find((i: any) => i.kind === 'CONSULT');
    expect(seen).toMatchObject({ title: 'Un verre ensemble', count: 1 });
    expect((await ana.put(url + '/answer', { ranges: [evening(5), evening(6, '22:00', '02:00')] })).status).toBe(204);
    expect((await ben.put(url + '/answer', { ranges: [evening(6, '20:00', '03:00')], travelMin: 45 })).status).toBe(204);
    expect((await ben.get(root + '/activity')).body.items.some((i: any) => i.kind === 'CONSULT')).toBe(false);

    const view = await read(ana, url);
    expect(view).toMatchObject({ state: 'WAITING', people: 3, waiting: 1, required: true, canManage: true, groupName: 'Sorties du samedi' });
    // Ana 22 h à 2 h, Ben 20 h 45 à 2 h 15 trajet compris : le créneau passe minuit.
    expect(view.proposals[0]).toMatchObject({ kind: 'WAITING', yes: 2, total: 3, canConfirm: false });
    expect(localDateStr(new Date(view.proposals[0].startAt), TZ)).toBe(dayIn(6));
    expect(localDateStr(new Date(view.proposals[0].endAt), TZ)).toBe(dayIn(7));
    expect(view.guests.map((g: any) => [g.alias, g.state]).sort()).toEqual([['Ana', 'ANSWERED'], ['Ben', 'ANSWERED'], ['Cleo', 'WAITING']]);

    // Ni plages, ni trajet, ni événement de Ben chez les autres, où que ce soit.
    for (const u of [ana, cleo]) for (const where of [url, path, path + '/consults', path + '/summary', root + '/activity', '/api/v1/me/export']) {
      const text = JSON.stringify(await read(u, where));
      expect([where, text.includes(secret), text.includes('"20:00"'), text.includes('"travelMin":45')]).toEqual([where, false, false, false]);
    }
    expect((await read(cleo, url)).guests).toBeNull();
    expect((await read(ben, url)).mine).toEqual({ declined: false, ranges: [evening(6, '20:00', '03:00')], travelMin: 45, validFrom: dayIn(5), validTo: dayIn(9) });
    expect(JSON.stringify(await read(ben, '/api/v1/me/export'))).toContain('"travelMin":45');
    const raw = await prisma.$queryRaw<{ t: string }[]>`SELECT "content"::text AS t FROM "TogetherConsultAnswer" WHERE "consultId" = ${url.split('/').at(-1)}`;
    expect(raw).toHaveLength(2);
    expect(raw.every((r) => r.t.includes('enc') && !r.t.includes('ranges'))).toBe(true);

    const best = view.proposals[0];
    const confirm = (u: M, extra: object = {}) => u.post(url + '/confirm', { startAt: best.startAt, yes: best.yes, label: 'Café du centre', ...extra });
    expect(best.startAt).toMatch(/T22:00:00[+]0[12]:00$/);
    expect((await confirm(ben)).status).toBe(404);
    expect((await confirm(ana)).body.error.code).toBe('answers_missing');
    // Cléo quitte le groupe : le calcul suit sans autre action.
    const member = view.guests.find((g: any) => g.alias === 'Cleo').memberId;
    expect((await ana.del(`${path}/members/${member}`)).status).toBe(204);
    const now = await read(ana, url);
    expect(now).toMatchObject({ state: 'ALL_ANSWERED', people: 2, waiting: 0 });
    expect(now.proposals[0]).toMatchObject({ kind: 'ALL', yes: 2, total: 2, canConfirm: true, tradeOff: 'Tout le monde peut', startAt: best.startAt });
    expect((await cleo.get(url)).status).toBe(404);

    // Ben change d'avis pendant qu'Ana regarde l'ancien écran : rien n'est créé.
    await ben.put(url + '/answer', { ranges: [evening(7)] });
    const stale = await confirm(ana);
    expect([stale.status, stale.body.error.code]).toEqual([409, 'slot_changed']);
    expect(stale.body.error.message).toContain('nouvelle consultation');
    expect((await read(ana, url)).state).toBe('NO_COMMON');
    await ben.put(url + '/answer', { ranges: [evening(6, '20:00', '03:00')], travelMin: 45 });
    const twice = await Promise.all([confirm(ana), confirm(ana)]);
    expect(twice.map((r) => r.status).sort()).toEqual([200, 201]);
    expect(new Set(twice.map((r) => r.body.outingId)).size).toBe(1);
    expect(await read(ben, `${path}/outings/${twice[0].body.outingId}`)).toMatchObject({ going: 0, myDecision: null, location: 'Café du centre', startAt: new Date(best.startAt).toISOString() });
    // Les plages ont servi : elles sont effacées.
    expect(await read(ben, url)).toMatchObject({ status: 'CHOSEN', mine: null, proposals: [], state: null, canAnswer: false });
    expect((await ben.put(url + '/answer', { ranges: [evening(6)] })).body.error.code).toBe('consult_closed');
  });
});

describe('F17 — règles', () => {
  it('ni nom d’événement, ni motif, ni domicile : le serveur les refuse', async () => {
    const [ana, ben] = [await join('Ana'), await join('Ben')];
    const url = await ask(ana, await makeGroup(ana, ben));
    for (const body of [
      { ranges: [{ ...evening(5), title: 'Kiné' }] }, { ranges: [evening(5)], reason: 'Fatigue' }, { ranges: [evening(5)], home: '1 rue' }, { declined: true, ranges: [evening(5)] },
      { ranges: [] }, { ranges: [{ ...evening(5), to: '19:00' }] }, { ranges: [evening(5)], travelMin: 999 }, { ranges: [evening(12)] }, { ranges: [evening(5)], validFrom: dayIn(6) }, { ranges: [evening(5)], validTo: dayIn(20) },
    ]) expect([JSON.stringify(body), (await ben.put(url + '/answer', body)).status]).toEqual([JSON.stringify(body), 400]);
    expect((await read(ben, url)).mine).toBeNull();
  });

  it('facultatif : l’organisateur décide, « je ne viens pas » ne bloque plus, la réponse se retire', async () => {
    const [ana, ben, cleo] = [await join('Ana'), await join('Ben'), await join('Cleo')];
    const path = await makeGroup(ana, ben, cleo);
    const url = await ask(ana, path);
    await ana.put(url + '/answer', { ranges: [evening(5)] });
    await ben.put(url + '/answer', { ranges: [evening(5)] });
    await cleo.put(url + '/answer', { declined: true });
    const blocked = await read(ana, url);
    expect(blocked).toMatchObject({ state: 'NO_COMMON', declined: 1, waiting: 0 });
    expect(blocked.proposals[0]).toMatchObject({ kind: 'PARTIAL', canConfirm: false, tradeOff: '1 personne indispensable ne peut pas' });
    const memberId = blocked.guests.find((g: any) => g.alias === 'Cleo').memberId;
    expect((await ben.put(url + '/guests', { optionalIds: [memberId] })).status).toBe(404);
    expect((await ana.put(url + '/guests', { optionalIds: [randomUUID()] })).status).toBe(404);
    expect((await ana.put(url + '/guests', { optionalIds: [memberId] })).status).toBe(204);
    expect(await read(cleo, url)).toMatchObject({ required: false, state: 'ALL_ANSWERED', people: 3 });
    expect((await ben.del(url + '/answer')).status).toBe(204);
    expect(await read(ana, url)).toMatchObject({ state: 'WAITING', waiting: 1 });
    // Un lecteur n'a rien à répondre, et sa réponse disparaît.
    const benId = blocked.guests.find((g: any) => g.alias === 'Ben').memberId;
    expect((await ana.put(`${path}/members/${benId}/role`, { role: 'READER' })).status).toBe(204);
    expect((await ben.put(url + '/answer', { ranges: [evening(5)] })).body.error.code).toBe('reader_only');
    expect(await read(ana, url)).toMatchObject({ state: 'ALL_ANSWERED', people: 2, waiting: 0 });
  });

  it('chacun lit et écrit dans son fuseau', async () => {
    const [ana, ben] = [await join('Ana'), await join('Ben')];
    expect((await ben.patch('/api/v1/me/profile', { timeZone: 'America/Montreal' })).status).toBe(200);
    const url = await ask(ana, await makeGroup(ana, ben), { durationMin: 60 });
    await ana.put(url + '/answer', { ranges: [evening(5)] });
    expect((await ben.put(url + '/answer', { ranges: [evening(5, '12:00', '15:00')] })).status).toBe(204);
    const [a, b] = [await read(ana, url), await read(ben, url)];
    expect([a.myTimeZone, b.myTimeZone]).toEqual(['Europe/Paris', 'America/Montreal']);
    expect(new Date(a.proposals[0].startAt)).toEqual(new Date(b.proposals[0].startAt));
    expect(a.proposals[0].startAt).toMatch(/[+]0[12]:00$/);
    expect(b.proposals[0].startAt).toMatch(/-0[45]:00$/);
  });

  it('création : période bornée, double envoi, droit de proposer, arrêt qui efface les réponses', async () => {
    const [ana, ben] = [await join('Ana'), await join('Ben')];
    const path = await makeGroup(ana, ben);
    const body = { clientId: randomUUID(), title: 'Balade', fromDay: dayIn(1), toDay: dayIn(3), durationMin: 60 };
    for (const bad of [{ toDay: dayIn(0), fromDay: dayIn(1) }, { toDay: dayIn(40) }, { fromDay: '2027-02-31' }, { durationMin: 10 }, { fromDay: dayIn(-5), toDay: dayIn(-2) }]) expect((await ana.post(path + '/consults', { ...body, ...bad })).status).toBe(400);
    expect((await ben.post(path + '/consults', body)).status).toBe(404);
    const made = [await ana.post(path + '/consults', body), await ana.post(path + '/consults', body)];
    expect(made.map((r) => r.status)).toEqual([201, 200]);
    expect((await ana.post(path + '/consults', { ...body, title: 'Autre' })).status).toBe(409);
    const url = `${path}/consults/${made[0].body.id}`;
    await ben.put(url + '/answer', { ranges: [evening(2)] });
    expect((await ben.post(url + '/cancel')).status).toBe(404);
    expect((await ana.post(url + '/cancel')).status).toBe(204);
    expect(await prisma.togetherConsultAnswer.count({ where: { consultId: made[0].body.id } })).toBe(0);
    expect(await read(ana, url)).toMatchObject({ status: 'CANCELLED', state: null, proposals: [] });
    expect((await ana.del(url)).status).toBe(204);
    expect((await ana.get(url)).status).toBe(404);
  });

  it('période passée : plus de réponse possible, plages effacées par le ménage quotidien', async () => {
    const [ana, ben] = [await join('Ana'), await join('Ben')];
    const url = await ask(ana, await makeGroup(ana, ben));
    const consultId = url.split('/').at(-1)!;
    await ana.put(url + '/answer', { ranges: [evening(5)] });
    await prisma.togetherConsult.update({ where: { id: consultId }, data: { fromDay: dayIn(-6), toDay: dayIn(-3) } });
    expect(await read(ana, url)).toMatchObject({ status: 'OVER', canAnswer: false, state: null });
    expect((await ben.put(url + '/answer', { declined: true })).body.error.code).toBe('consult_closed');
    await purgeAccounts();
    expect(await prisma.togetherConsultAnswer.count({ where: { consultId } })).toBe(0);
  });
});

/** Réponses réelles pour les tests de l'app, dates déplacées en 2030. */
it.runIf(process.env.FIXTURES)('écrit les réponses de référence de l’app', async () => {
  const [ana, ben, cleo] = [await join('Ana'), await join('Ben'), await join('Cleo')];
  const path = await makeGroup(ana, ben, cleo);
  const url = await ask(ana, path);
  const out: Record<string, unknown> = { fresh: await read(ben, url) };
  await ana.put(url + '/answer', { ranges: [evening(5), evening(6, '22:00', '02:00'), evening(8)] });
  await ben.put(url + '/answer', { ranges: [evening(5), evening(6, '20:00', '03:00')], travelMin: 30 });
  out.waiting = await read(ana, url);
  out.answered = await read(ben, url);
  await cleo.put(url + '/answer', { declined: true });
  out.none = await read(ana, url);
  const cleoId = (out.none as any).guests.find((g: any) => g.alias === 'Cleo').memberId;
  await ana.put(url + '/guests', { optionalIds: [cleoId] });
  out.ready = await read(ana, url);
  await ana.post(url + '/confirm', { startAt: (out.ready as any).proposals[0].startAt, yes: 2, label: 'Café du centre' });
  out.chosen = await read(ana, url);
  writeFileSync('../mobile/test/fixtures/common_slot.json', JSON.stringify(out, null, 1) + '\n');
});
