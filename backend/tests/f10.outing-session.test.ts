import './clock';
import { randomUUID } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { remindersFor } from '../src/modules/life/summary';
import { NETWORKS } from '../src/modules/move/networks';
import { buildSnapshot, distanceM, setTransitSnapshots, SPEED_KMH, transitSnapshot, walkSeconds, type RawSnapshot, type Snapshot } from '../src/modules/move/transit';
import { replan, summary, type Live } from '../src/modules/outing/live';
import { applyProposal, proposeNext, restoreRevision, startSession } from '../src/modules/outing/routes';
import { checkOuting, saveOuting } from '../src/modules/planner/outingCheck';
import { getFullProfile } from '../src/modules/profile/service';
import { newUser, needsConsent, type TestUser } from './helpers';

/** F10 « Pendant la sortie ». Lieux, lignes et horaires ENTIÈREMENT FICTIFS : la soirée de la recette F8, le 16 janvier 2027. */
const TAG = `f10-${randomUUID()}`;
const CITY = `Imprévuville ${TAG}`;
const at = (hm: string, day = '2027-01-16') => new Date(`${day}T${hm}:00+01:00`);
const paris = (x: string | null) => x && new Date(x).toLocaleTimeString('fr-FR', { timeZone: 'Europe/Paris', hour: '2-digit', minute: '2-digit' });
const stop = (id: string, name: string, lat: number, lon: number) => ({ id, name, lat, lon, parent: null, gtfsWheelchair: 'yes' as const, osmWheelchair: null, osmId: null });
const HOME = { lat: 45.75, lon: 4.83 };
const B = { lat: 45.77, lon: 4.86 };
const VENUE_LAT = (() => {
  let lat = B.lat;
  while (walkSeconds(distanceM(lat, B.lon, B.lat, B.lon), SPEED_KMH.manual_wheelchair) < 596) lat += 0.00001;
  return lat;
})();
// Second arrêt, à 12 min de l'autre côté du lieu : desservi une seule fois, à 00 h 20.
const C = { lat: VENUE_LAT + (VENUE_LAT - B.lat) * 1.2, lon: B.lon };

function network(): Snapshot {
  const patterns: number[][] = [];
  const trips: RawSnapshot['trips'] = [];
  const run = (stops: number[], start: number, ride: number) => {
    patterns.push(stops);
    trips.push([0, 0, 0, 'yes', patterns.length - 1, [start * 60, ride * 60, 0]]);
  };
  for (let m = 17 * 60; m <= 21 * 60; m += 30) run([0, 1], m, 14);
  for (const m of [22 * 60 + 40, 23 * 60 + 10, 23 * 60 + 38, 23 * 60 + 58]) run([1, 0], m, 14);
  run([2, 0], 23 * 60 + 5, 30);
  const raw: RawSnapshot = {
    source: { name: 'Réseau fictif', agency: 'Test', agencyUrl: 'https://exemple.invalid', agencyPhone: null, licence: 'test', url: 'https://exemple.invalid', feedVersion: null, validFrom: '20270101', validTo: '20270430', sha256: '', osmMatchedStops: 0, gtfsWheelchairStops: 0, gtfsWheelchairTrips: 0 },
    stops: [stop('A', 'Domicile fictif', HOME.lat, HOME.lon), stop('B', 'Salle fictive', B.lat, B.lon), stop('C', 'Autre arrêt', C.lat, C.lon)],
    routes: [{ id: 'N1', short: 'N1', long: 'N1', type: 3, color: null }],
    services: [['20270116']],
    headsigns: ['Direction fictive'],
    patterns, trips, transfers: [],
  };
  return buildSnapshot(raw, NETWORKS.find((n) => n.id === 'tcl')!);
}

let u: TestUser;
let placeId = '';
let sessionId = '';
let planId = '';
const row = async () => (await prisma.outingSession.findUniqueOrThrow({ where: { id: sessionId } })) as unknown as { content: Live; step: number; version: number; state: string };
const stepOf = async (kind: string, way: string) => (await row()).content.steps.findIndex((s) => s.kind === kind && s.way === way);
const goTo = async (kind: string, way: string) => prisma.outingSession.update({ where: { id: sessionId }, data: { step: await stepOf(kind, way) } });

/** Plan validé de la recette F8 : retour par le bus de 23 h 58, 00 h 24 chez soi. */
async function fresh() {
  await prisma.outingSession.deleteMany({ where: { userId: u.userId } });
  await prisma.calendarEvent.deleteMany({ where: { userId: u.userId } });
  await prisma.plan.deleteMany({ where: { userId: u.userId } });
  const input = { placeId, date: '2027-01-16', startTime: '20:00', door: { leaveAt: '23:45', homeToStopMinutes: 12, stopToHomeMinutes: 12, connectionMinutes: 3, settleMinutes: 15 } };
  const now = at('10:00', '2027-01-15');
  const { answer } = await checkOuting(u.userId, input as never, now);
  void now;
  const plan = await saveOuting(u.userId, { ...input, proposalId: answer.proposals[0].id } as never);
  await prisma.plan.update({ where: { id: plan.id }, data: { status: 'CONFIRMED' } });
  const c = plan.content as unknown as { window: { departure: string; start: string; end: string; homeArrival: string } };
  await prisma.calendarEvent.createMany({ data: [
    { userId: u.userId, planId: plan.id, category: 'OUTING', title: 'Sortie', startAt: new Date(c.window.start), endAt: new Date(c.window.end) },
    { userId: u.userId, planId: plan.id, category: 'TRANSPORT', title: 'Trajet retour', startAt: new Date(c.window.end), endAt: new Date(c.window.homeArrival) },
  ] });
  planId = plan.id;
  sessionId = (await startSession(u.userId, planId, at('18:30'))).id;
}

beforeAll(async () => {
  setTransitSnapshots([transitSnapshot('stan')!, network()]);
  u = await newUser();
  const r = await u.patch('/api/v1/me/profile', { ...needsConsent, city: CITY, mobilityModes: ['manual_wheelchair'], transportPrefs: ['public_transport'], sensitive: { accessNeeds: ['step_free_entrance'], homeStopId: 'tcl:A', maxWalkMinutes: 15, returnBy: '00:30' } });
  expect(r.status).toBe(200);
  placeId = (await prisma.place.create({ data: { name: 'Salle Fictive', category: 'CONCERT_VENUE', address: '1 rue Fictive', city: CITY, latitude: VENUE_LAT, longitude: B.lon, origin: 'COMMUNITY', phone: '+33 1 99 00 00 01', attributes: { create: [{ key: 'ENTRANCE_STEP_FREE', value: 'yes', status: 'VERIFIED', verifiedAt: new Date('2026-12-20'), collectedAt: new Date('2026-12-20') }] } } })).id;
});
afterAll(async () => {
  setTransitSnapshots();
  await prisma.place.deleteMany({ where: { id: placeId } });
});

describe('Recette F10', () => {
  it('le déroulé reprend le plan validé, étape par étape, et ne se lance que le jour même', async () => {
    await fresh();
    const s = await row();
    expect(paris(summary(s.content).home)).toBe('00:24');
    expect(s.content.steps[0]).toMatchObject({ kind: 'home_stop', way: 'outbound' });
    // SEUIL J9 : dernière sortie possible du lieu pour être chez soi à 00 h 30.
    expect(paris(s.content.exitBy!)).toBe('23:45');
    expect((await startSession(u.userId, planId, at('18:31'))).id).toBe(sessionId);
    await prisma.outingSession.deleteMany({ where: { id: sessionId } });
    await expect(startSession(u.userId, planId, at('20:00', '2027-01-15'))).rejects.toMatchObject({ code: 'too_early' });
  });

  it('15 min de retard à la sortie : le bus de 23 h 58 disparaît, aucune solution publiée, rien d’inventé', async () => {
    await fresh();
    await goTo('activity', 'stay');
    const r = await proposeNext(u.userId, sessionId, { version: 1, issue: 'delay', minutes: 15 }, at('23:40'));
    expect(r.proposals).toEqual([]);
    expect(JSON.stringify(r)).not.toContain('23:58');
    expect(r.unknowns.join(' ')).toContain('Aucun départ publié');
    expect(r.contacts.map((c) => c.phone)).toContain('+33 1 99 00 00 01');
    expect(r.manual.length).toBeGreaterThan(1);
    // Rien n'a changé.
    expect((await row()).version).toBe(1);
  });

  it('alternative plus chère : prix et durée dits par la personne, puis une seule révision malgré deux appuis', async () => {
    await fresh();
    await goTo('activity', 'stay');
    const r = await proposeNext(u.userId, sessionId, { version: 1, issue: 'delay', minutes: 15, tripMinutes: 25, costEuros: 38 }, at('23:40'));
    expect(r.proposals).toHaveLength(1);
    const p = r.proposals[0];
    expect(p).toMatchObject({ mode: 'taxi', costEuros: 38, deltaMinutes: 1, marginMinutes: 5 });
    expect(paris(p.home)).toBe('00:25');
    expect(p.costText).toContain('Prix du trajet prévu : inconnu');
    expect(p.redo.join(' ')).toContain('disponibilité non vérifiée');
    const twice = await Promise.all([1, 2].map(() => applyProposal(u.userId, sessionId, { version: 1, proposalId: p.id }, at('23:41'))));
    expect(twice.map((s) => s.version)).toEqual([2, 2]);
    expect(await prisma.outingRevision.count({ where: { sessionId } })).toBe(1);
    // Le planning suit : retour de 00 h 00 à 00 h 25.
    const back = await prisma.calendarEvent.findFirstOrThrow({ where: { planId, category: 'TRANSPORT' } });
    expect([paris(back.startAt.toISOString()), paris(back.endAt.toISOString())]).toEqual(['00:00', '00:25']);
    // Ce qui est passé n'a pas bougé.
    const l = (await row()).content;
    expect(l.steps[0].kind).toBe('home_stop');
    // Le retour a changé de mode : l'ancienne heure limite ne vaut plus rien.
    expect(l.exitBy).toBeNull();
    expect(l.steps.at(-1)).toMatchObject({ kind: 'trip', way: 'inbound', minutes: 25 });

    // Revenir au premier déroulé : possible tant que le bus n'est pas parti, refusé ensuite.
    await expect(restoreRevision(u.userId, sessionId, { number: 1, version: 2 }, at('23:59'))).rejects.toMatchObject({ code: 'no_longer_possible' });
    const again = await restoreRevision(u.userId, sessionId, { number: 1, version: 2 }, at('23:42'));
    expect(paris(summary(again.content).home)).toBe('00:24');
    expect(again.version).toBe(3);
  });

  it('ascenseur en panne : l’arrêt disparaît de toutes les propositions, y compris les suivantes', async () => {
    await fresh();
    await goTo('activity', 'stay');
    const r = await proposeNext(u.userId, sessionId, { version: 1, issue: 'elevator', stopId: 'tcl:B' }, at('22:30'));
    expect(JSON.stringify(r.proposals)).not.toContain('Salle fictive');
    expect(r.excluded.join(' ')).toContain('ascenseur');
    // Retour anticipé ensuite : l'autre arrêt, jamais celui de l'ascenseur en panne.
    const e = await proposeNext(u.userId, sessionId, { version: 1, issue: 'early_end' }, at('22:45'));
    expect(e.proposals[0].title).toBe('Rentrer maintenant');
    expect(e.proposals[0].steps.filter((s) => s.kind === 'ride').map((s) => s.label)).toEqual(['Ligne N1, de Autre arrêt à Domicile fictif']);
    await applyProposal(u.userId, sessionId, { version: 1, proposalId: e.proposals[0].id }, at('22:46'));
    // Reprendre le trajet d'origine repasserait par l'ascenseur en panne.
    await expect(restoreRevision(u.userId, sessionId, { number: 1, version: 2 }, at('22:47'))).rejects.toMatchObject({ code: 'no_longer_possible' });
  });

  it('bus manqué à l’arrêt : le suivant s’il existe ; proposition périmée refusée', async () => {
    await fresh();
    // Sortie avancée : la personne rate le bus de 23 h 10.
    await goTo('activity', 'stay');
    const early = await proposeNext(u.userId, sessionId, { version: 1, issue: 'early_end' }, at('22:50'));
    await applyProposal(u.userId, sessionId, { version: 1, proposalId: early.proposals[0].id }, at('22:50'));
    await goTo('ride', 'inbound');
    const r = await proposeNext(u.userId, sessionId, { version: 2, issue: 'missed_bus' }, at('23:12'));
    const ride = r.proposals[0].steps.find((s) => s.kind === 'ride')!;
    expect(paris(ride.from)).toBe('23:38');
    await expect(applyProposal(u.userId, sessionId, { version: 2, proposalId: r.proposals[0].id }, at('23:39'))).rejects.toMatchObject({ code: 'stale_proposal' });
    await expect(applyProposal(u.userId, sessionId, { version: 1, proposalId: r.proposals[0].id }, at('23:13'))).rejects.toMatchObject({ code: 'outdated' });
  });

  it('retard à l’aller : seule la suite change, l’arrivée est dite et le lieu est à prévenir', async () => {
    await fresh();
    const r = await proposeNext(u.userId, sessionId, { version: 1, issue: 'delay', minutes: 60 }, at('18:30'));
    const p = r.proposals[0];
    expect(p.steps[0].way).toBe('outbound');
    expect(paris(p.home)).toBe('00:24');
    expect(p.redo.join(' ')).toMatch(/Prévenir le lieu : arrivée vers/);
    const kept = (await applyProposal(u.userId, sessionId, { version: 1, proposalId: p.id }, at('18:31'))).content;
    expect(paris(kept.exitBy!)).toBe('23:45');
  });

  it('accompagnant absent : jamais « continuer sans » si l’aide est indispensable', async () => {
    await fresh();
    await goTo('activity', 'stay');
    const { content: l, step } = await row();
    const profile = await getFullProfile(u.userId);
    const who = (essentialNeeds: string[] | null) => ({ ...profile, sensitive: { ...profile.sensitive, needsCompanion: true, essentialNeeds } }) as typeof profile;
    expect(replan(l, step, { issue: 'companion' }, who(null), at('21:00')).proposals).toEqual([]);
    expect(replan(l, step, { issue: 'companion' }, who(['step_free_entrance']), at('21:00')).proposals.map((p) => p.title)).toEqual(['Continuer sans votre accompagnant·e']);
  });

  it('un soin fixe après la sortie est signalé, jamais déplacé', async () => {
    await fresh();
    await goTo('activity', 'stay');
    const care = await prisma.calendarEvent.create({ data: { userId: u.userId, category: 'CARE', title: 'Soin du soir', startAt: at('00:26', '2027-01-17'), endAt: at('00:40', '2027-01-17') } });
    const r = await proposeNext(u.userId, sessionId, { version: 1, issue: 'delay', minutes: 15, tripMinutes: 40 }, at('23:40'));
    expect(r.proposals[0].toConfirm.join(' ')).toContain('L’app n’y touche pas');
    expect(r.proposals[0].state).toBe('late');
    await applyProposal(u.userId, sessionId, { version: 1, proposalId: r.proposals[0].id }, at('23:40'));
    expect((await prisma.calendarEvent.findUniqueOrThrow({ where: { id: care.id } })).startAt).toEqual(care.startAt);
  });

  it('rappels : seulement si demandés, ceux du nouveau déroulé remplacent les anciens, plus aucun à la fin', async () => {
    await fresh();
    await goTo('activity', 'stay');
    const reminders = async (now: Date) => (await remindersFor(u.userId, now, new Date(+now + 7 * 86400_000), now)).reminders.filter((r) => r.kind === 'outing');
    expect(await reminders(at('22:00'))).toEqual([]);
    expect((await u.put(`/api/v1/outing-sessions/${sessionId}/reminders`, { on: true })).body.remindersOn).toBe(true);
    const before = await reminders(at('22:00'));
    expect(before.map((r) => paris(r.at.toISOString()))).toEqual(['23:30', '23:53']);
    expect(before.map((r) => r.publicText).join(' ')).not.toContain('Salle');
    const r = await proposeNext(u.userId, sessionId, { version: 1, issue: 'early_end', tripMinutes: 25 }, at('22:20'));
    await applyProposal(u.userId, sessionId, { version: 1, proposalId: r.proposals[0].id }, at('22:21'));
    const after = await reminders(at('22:22'));
    expect(after.map((x) => paris(x.at.toISOString()))).not.toContain('23:53');
    await u.post(`/api/v1/planner/plans/${planId}/cancel`);
    expect((await row()).state).toBe('ENDED');
    expect(await reminders(at('22:22'))).toEqual([]);
    expect(await prisma.outingRevision.count({ where: { sessionId } })).toBe(0);
  });

  it('étape suivante et précédente, reprise après fermeture, et aucun accès depuis un autre compte', async () => {
    await fresh();
    const url = `/api/v1/outing-sessions/${sessionId}`;
    expect((await u.put(`${url}/step`, { step: 2, version: 1 })).body.step).toBe(2);
    expect((await u.put(`${url}/step`, { step: 1, version: 1 })).body.step).toBe(1);
    expect((await u.get('/api/v1/outing-sessions/current')).body.session).toMatchObject({ id: sessionId, step: 1, note: expect.stringContaining('Aucune surveillance') });
    expect((await u.put(`${url}/step`, { step: 60, version: 1 })).status).toBe(422);
    const other = await newUser();
    expect((await other.get(url)).status).toBe(404);
    expect((await other.post(`${url}/end`)).status).toBe(404);
    expect((await other.get('/api/v1/outing-sessions/current')).body).toEqual({ session: null });
    expect((await u.post(`${url}/replan`, { version: 1, issue: 'delay' })).status).toBe(400);
    const raw = await prisma.$queryRaw<{ t: string }[]>`SELECT content::text AS t FROM "OutingSession" WHERE id = ${sessionId}`;
    expect(raw[0].t).not.toContain('Salle');
    await u.post(`${url}/end`);
    expect((await u.put(`${url}/step`, { step: 2, version: 1 })).status).toBe(409);
  });

  it.runIf(process.env.FIXTURES)('fixtures de l’application', async () => {
    await fresh();
    const plain = (x: object) => JSON.parse(JSON.stringify(x).replaceAll(TAG, '').trim());
    await goTo('activity', 'stay');
    const session = (await u.get('/api/v1/outing-sessions/current')).body.session;
    const none = await proposeNext(u.userId, sessionId, { version: 1, issue: 'delay', minutes: 15 }, at('23:40'));
    const taxi = await proposeNext(u.userId, sessionId, { version: 1, issue: 'delay', minutes: 15, tripMinutes: 25, costEuros: 38 }, at('23:40'));
    await applyProposal(u.userId, sessionId, { version: 1, proposalId: taxi.proposals[0].id }, at('23:41'));
    const after = (await u.get('/api/v1/outing-sessions/current')).body.session;
    writeFileSync('../mobile/test/fixtures/outing_session.json', `${JSON.stringify(plain({ session, none, taxi, after }), null, 1)}\n`);
  });
});
