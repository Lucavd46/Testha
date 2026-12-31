import { writeFileSync } from 'node:fs';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import type { InfoStatus } from '@prisma/client';
import { prisma } from '../src/lib/prisma';
import { NETWORKS } from '../src/modules/move/networks';
import { buildSnapshot, distanceM, setTransitSnapshots, SPEED_KMH, transitSnapshot, walkSeconds, type RawSnapshot, type Snapshot } from '../src/modules/move/transit';
import { checkOuting, type OutingCheckInput } from '../src/modules/planner/outingCheck';
import { beforeStart, afterStart } from '../src/modules/planner/doorToDoor';
import type { DoorSettings } from '../src/modules/planner/doorToDoor';
import { EMPTY_SENSITIVE, getFullProfile, type FullProfile, type Sensitive } from '../src/modules/profile/service';
import { newUser, needsConsent, type TestUser } from './helpers';

/**
 * F8 « Est-ce que je peux vraiment y aller ? » : recette déterministe du fichier de vagues.
 * Lieux, lignes et horaires ENTIÈREMENT FICTIFS, Europe/Paris, samedi 16 janvier 2027.
 */
const TAG = `f8-${Date.now()}`;
const CITY = `Rentreville ${TAG}`;
const NOW = new Date('2027-01-15T10:00:00+01:00');
const stop = (id: string, name: string, lat: number, lon: number) => ({ id, name, lat, lon, parent: null, gtfsWheelchair: 'yes' as const, osmWheelchair: null, osmId: null });
const HOME_POS = { lat: 45.75, lon: 4.83 };
const STOP_POS = { lat: 45.77, lon: 4.86 };

function network(): Snapshot {
  const patterns: number[][] = [];
  const trips: RawSnapshot['trips'] = [];
  const run = (service: number, stops: number[], start: number, ride: number) => {
    patterns.push(stops);
    trips.push([0, service, 0, 'yes', patterns.length - 1, [start * 60, ride * 60, 0]]);
  };
  // Aller : toutes les 30 min jusqu'à 21 h. Retour : 23 h 10, 23 h 38, puis 23 h 58 → 00 h 12.
  for (let m = 17 * 60; m <= 21 * 60; m += 30) run(0, [0, 1], m, 14);
  for (const m of [22 * 60 + 40, 23 * 60 + 10, 23 * 60 + 38, 23 * 60 + 58]) run(0, [1, 0], m, 14);
  // Nuit du changement d'heure (28 mars 2027) : départs en heures GTFS au-delà de 24 h.
  run(1, [0, 1], 22 * 60, 14);
  run(1, [1, 0], 24 * 60 + 90, 60);
  const raw: RawSnapshot = {
    source: { name: 'Réseau fictif', agency: 'Test', agencyUrl: 'https://exemple.invalid', agencyPhone: null, licence: 'test', url: 'https://exemple.invalid', feedVersion: null, validFrom: '20270101', validTo: '20270430', sha256: '', osmMatchedStops: 0, gtfsWheelchairStops: 0, gtfsWheelchairTrips: 0 },
    stops: [stop('A', 'Domicile fictif', HOME_POS.lat, HOME_POS.lon), stop('B', 'Salle fictive', STOP_POS.lat, STOP_POS.lon)],
    routes: [{ id: 'N1', short: 'N1', long: 'N1', type: 3, color: null }],
    services: [['20270116'], ['20270327']],
    headsigns: ['Direction fictive'],
    patterns,
    trips,
    transfers: [],
  };
  return buildSnapshot(raw, NETWORKS.find((n) => n.id === 'tcl')!);
}

let u: TestUser;
let base: FullProfile;
let place = '';
let ramp = '';
const ids: string[] = [];
const who = (s: Partial<Sensitive> = {}, o: Partial<FullProfile> = {}): FullProfile => ({
  ...base, city: CITY, mobilityModes: ['manual_wheelchair'], transportPrefs: ['public_transport'], ...o,
  sensitive: { ...EMPTY_SENSITIVE, accessNeeds: ['step_free_entrance'], homeStopId: 'tcl:A', maxWalkMinutes: 15, returnBy: '00:30', ...s },
});
const DOOR: DoorSettings = { leaveAt: '23:45', homeToStopMinutes: 12, stopToHomeMinutes: 12, connectionMinutes: 3, settleMinutes: 15 };
const check = async (door: DoorSettings = DOOR, o: Partial<OutingCheckInput> = {}, p = who(), now = NOW) =>
  (await checkOuting(u.userId, { placeId: place, date: '2027-01-16', startTime: '20:00', door, ...o } as OutingCheckInput, now, p)).answer;
const paris = (iso: string | null) => iso && new Date(iso).toLocaleTimeString('fr-FR', { timeZone: 'Europe/Paris', hour: '2-digit', minute: '2-digit' });

async function venue(name: string, status: InfoStatus | null, category: 'CONCERT_VENUE' | 'RESTAURANT' = 'CONCERT_VENUE') {
  // 10 min de l'arrêt à la vitesse prudente du fauteuil manuel.
  let lat = STOP_POS.lat;
  while (walkSeconds(distanceM(lat, STOP_POS.lon, STOP_POS.lat, STOP_POS.lon), SPEED_KMH.manual_wheelchair) < 596) lat += 0.00001;
  const p = await prisma.place.create({
    data: {
      name, category, address: '1 rue Fictive', city: CITY, latitude: lat, longitude: STOP_POS.lon, origin: 'COMMUNITY',
      ...(status ? { attributes: { create: [{ key: 'ENTRANCE_STEP_FREE', value: 'yes', status, verifiedAt: new Date('2026-12-20'), collectedAt: new Date('2026-12-20') }] } } : {}),
    },
  });
  ids.push(p.id);
  return p.id;
}

beforeAll(async () => {
  setTransitSnapshots([transitSnapshot('stan')!, network()]);
  u = await newUser();
  base = await getFullProfile(u.userId);
  place = await venue('Salle Fictive', 'VERIFIED');
  ramp = await venue('Salle Sans Info', null);
});
afterAll(async () => {
  setTransitSnapshots();
  await prisma.place.deleteMany({ where: { id: { in: ids } } });
});

describe('Recette F8', () => {
  it('23 h 45, bus 23 h 58, 00 h 12, puis 12 min : 00 h 24 et 6 min de marge avant 00 h 30', async () => {
    const r = await check();
    const p = r.proposals[0];
    expect(p.mode).toBe('public_transport');
    expect(paris(p.door.home)).toBe('00:24');
    expect(p.door.marginMinutes).toBe(6);
    expect(p.door.state).toBe('ok');
    const back = p.door.segments.filter((s) => s.way === 'inbound');
    expect(back.map((s) => [s.kind, paris(s.from), paris(s.to), s.minutes])).toEqual([
      ['walk', '23:45', '23:55', expect.closeTo(10, 0)],
      ['wait', '23:55', '23:58', expect.closeTo(3, 0)],
      ['ride', '23:58', '00:12', 14],
      ['stop_home', '00:12', '00:24', 12],
    ]);
    // Le retour arrive bien le dimanche.
    expect(p.door.home).toBe('2027-01-17T00:24:00+01:00');
    expect(p.returnText).toContain('6 min de marge');
  });

  it('seuil de confort de 10 min : 4 min manquantes, et une sortie plus tôt à prévisualiser', async () => {
    const p = (await check({ ...DOOR, comfortMinutes: 10 })).proposals[0];
    expect(p.door.state).toBe('short');
    expect(p.door.missingMinutes).toBe(4);
    expect(p.verdict).toBe('to_confirm');
    const change = p.issues.find((i) => i.change)!.change!;
    expect(change.door.leaveAt).toBe('23:25');
    // La modification proposée tient vraiment ses promesses.
    const again = (await check(change.door)).proposals[0];
    expect(again.door.state).toBe('ok');
    expect(again.door.marginMinutes).toBe(26);
  });

  it('20 min de dernier trajet : 00 h 32, dépassement de 2 min, proposition refusée avec une solution', async () => {
    const p = (await check({ ...DOOR, stopToHomeMinutes: 20 })).proposals[0];
    expect(paris(p.door.home)).toBe('00:32');
    expect(p.door.overrunMinutes).toBe(2);
    expect(p.verdict).toBe('refused');
    expect(p.issues[0]).toMatchObject({ level: 'blocking', change: { door: { leaveAt: '23:25' } } });
  });

  it('rampe inconnue : « À confirmer » même si les horaires passent', async () => {
    const r = await check(DOOR, { placeId: ramp });
    expect(r.proposals[0].door.state).toBe('ok');
    expect(r.proposals[0].verdict).toBe('to_confirm');
    expect(r.headline).toContain('indispensable');
    expect(r.access.map((a) => a.state)).toContain('missing');
  });

  it('entrée vérifiée et horaires tenus : la sortie peut être « possible »', async () => {
    const table = await venue('Table Fictive', 'VERIFIED', 'RESTAURANT');
    await prisma.accessibilityAttribute.createMany({ data: (['DOOR_WIDTH_CM', 'ACCESSIBLE_TOILET'] as const).map((key) => ({ placeId: table, key, value: key === 'DOOR_WIDTH_CM' ? '95' : 'yes', status: 'VERIFIED' as const, verifiedAt: new Date('2026-12-20'), collectedAt: new Date('2026-12-20') })) });
    // Sortie à 22 h 15 : un autre bus suit, ce n'est pas le dernier retour.
    const p = (await check({ ...DOOR, leaveAt: '22:15' }, { placeId: table })).proposals[0];
    expect([p.issues, p.toConfirm]).toEqual([[], []]);
    expect(p.verdict).toBe('ok');
    // Même salle, sans programme connu : la raison est dite, pas seulement le verdict.
    const c = (await check()).proposals[0];
    expect(c.verdict).toBe('to_confirm');
    expect(c.toConfirm.join(' ')).toContain('Aucun événement connu');
  });

  it('Lyon sans données TCL : aucun bus inventé', async () => {
    setTransitSnapshots([transitSnapshot('stan')!]);
    try {
      const r = await check();
      expect(r.noTransit).toBeTruthy();
      expect(JSON.stringify(r.proposals)).not.toMatch(/"kind":"ride"|Ligne /);
      expect(r.proposals[0]).toMatchObject({ mode: 'other', verdict: 'to_confirm', door: { home: null, state: 'unknown' } });
      expect(r.questions.map((q) => q.field)).toContain('tripMinutes');
    } finally {
      setTransitSnapshots([transitSnapshot('stan')!, network()]);
    }
  });
});

/** Mêmes réponses pour l'app : `FIXTURES=1 npx vitest run tests/f8.outing-check.test.ts` régénère les fixtures Flutter. */
it.runIf(process.env.FIXTURES)('fixtures de l’application', async () => {
  const taxi = who({}, { transportPrefs: ['public_transport', 'taxi'] });
  const plain = (r: object) => JSON.parse(JSON.stringify(r).replaceAll(TAG, '').replaceAll('Rentreville ', 'Rentreville'));
  const out = {
    ok: await check(DOOR, { placeId: ramp }),
    short: await check({ ...DOOR, comfortMinutes: 10 }),
    late: await check({ ...DOOR, stopToHomeMinutes: 20, tripMinutes: null }, {}, taxi),
    unknown: await check({ leaveAt: '23:45', connectionMinutes: 3 }),
  };
  writeFileSync('../mobile/test/fixtures/outing_checks.json', `${JSON.stringify(plain(out), null, 1)}\n`);
});

describe('Inconnu, zéro et contraintes', () => {
  it('temps inconnu : aucune heure chez soi inventée, et la question est posée', async () => {
    const r = await check({ leaveAt: '23:45', connectionMinutes: 3 });
    const p = r.proposals[0];
    expect(p.door).toMatchObject({ home: null, leaveHome: null, state: 'unknown', marginMinutes: null });
    expect(paris(p.door.backAtStop)).toBe('00:12');
    expect(r.questions.map((q) => q.field)).toEqual(['homeToStopMinutes', 'stopToHomeMinutes']);
  });

  it('zéro est une réponse : aucune question, arrivée à l’heure de l’arrêt', async () => {
    const r = await check({ ...DOOR, homeToStopMinutes: 0, stopToHomeMinutes: 0 });
    expect(paris(r.proposals[0].door.home)).toBe('00:12');
    expect(r.proposals[0].door.leaveHome).toBe(r.proposals[0].door.leaveStop);
    expect(r.questions).toEqual([]);
  });

  it('dernière heure pour quitter la salle : le dernier bus qui tient l’heure limite', async () => {
    expect(paris((await check()).proposals[0].door.latestExit)).toBe('23:45');
    expect(paris((await check({ ...DOOR, leaveAt: '22:20' })).proposals[0].door.latestExit)).toBe('23:45');
  });

  it('partir tôt : rester plus longtemps est une proposition distincte', async () => {
    const r = await check({ ...DOOR, leaveAt: '22:20' });
    expect(r.proposals.map((p) => p.title)).toEqual(['En transports en commun', 'Rester jusqu’à 23 h 45']);
    expect(new Set(r.proposals.map((p) => p.id)).size).toBe(2);
  });

  it('trois propositions au plus, les refusées en dernier, sans doublon', async () => {
    const r = await check({ ...DOOR, stopToHomeMinutes: 20, tripMinutes: 25 }, {}, who({}, { transportPrefs: ['public_transport', 'taxi', 'car', 'adapted_transport'] }));
    expect(r.proposals).toHaveLength(3);
    expect(r.proposals.every((p) => p.verdict !== 'refused' || p.mode === 'public_transport')).toBe(true);
    expect(r.proposals.map((p) => p.mode)).toEqual(['taxi', 'car', 'adapted_transport']);
    expect(paris(r.proposals[0].door.home)).toBe('00:10');
    expect(r.proposals[0].cost).toEqual({ known: null, missing: expect.stringContaining('non connus') });
  });

  it('heure limite d’arrivée : un aller plus tôt', async () => {
    const late = (await check()).proposals[0].door.arriveVenue!;
    const early = (await check({ ...DOOR, arriveBy: '19:00' })).proposals[0].door.arriveVenue!;
    expect(new Date(early) <= new Date('2027-01-16T19:00:00+01:00')).toBe(true);
    expect(new Date(early) < new Date(late)).toBe(true);
  });

  it('« aucune heure limite » n’est pas « non précisé »', async () => {
    expect((await check({ ...DOOR, returnBy: null })).proposals[0].door.state).toBe('none');
    const r = await check();
    expect(r.settings).toMatchObject({ returnBy: '00:30', returnByFromProfile: true });
  });

  it('un soin fixe pendant la sortie : refus, rien n’est déplacé', async () => {
    const e = await prisma.calendarEvent.create({ data: { userId: u.userId, title: 'Soin fictif', category: 'CARE', startAt: new Date('2027-01-16T21:00:00+01:00'), endAt: new Date('2027-01-16T21:30:00+01:00'), isFixed: true } });
    try {
      const p = (await check()).proposals[0];
      expect(p.verdict).toBe('refused');
      expect(p.issues.map((i) => i.text).join(' ')).toContain('jamais déplacé');
      expect((await prisma.calendarEvent.findUniqueOrThrow({ where: { id: e.id } })).startAt).toEqual(e.startAt);
    } finally {
      await prisma.calendarEvent.delete({ where: { id: e.id } });
    }
  });

  it('nuit du passage à l’heure d’été : les durées restent vraies', async () => {
    // 01 h 30 + 60 min de trajet : 03 h 30 à la montre, 60 min en réalité.
    const p = (await check({ ...DOOR, leaveAt: '01:15', returnBy: '04:00' }, { date: '2027-03-27', startTime: '23:00' }, who(), new Date('2027-03-26T10:00:00+01:00'))).proposals[0];
    const ride = p.door.segments.find((s) => s.way === 'inbound' && s.kind === 'ride')!;
    expect(ride.minutes).toBe(60);
    expect(paris(ride.to)).toBe('03:30');
    expect(paris(p.door.home)).toBe('03:42');
    expect(p.door.marginMinutes).toBe(18);
  });

  it('heures de la soirée : avant et après minuit', () => {
    const s = new Date('2027-01-17T00:30:00+01:00');
    expect(beforeStart('23:45', s, 'Europe/Paris').toISOString()).toBe('2027-01-16T22:45:00.000Z');
    expect(afterStart('02:00', new Date('2027-01-16T20:00:00+01:00'), 'Europe/Paris').toISOString()).toBe('2027-01-17T01:00:00.000Z');
  });
});

describe('API : garder, relire, modifier', () => {
  const day = () => new Date(Date.now() + 5 * 86400_000).toISOString().slice(0, 10);
  it('vérifie sans rien enregistrer, puis crée un brouillon relu avec les mêmes réglages', async () => {
    const v = await newUser();
    await v.patch('/api/v1/me/profile', { ...needsConsent, transportPrefs: ['taxi'], sensitive: { returnBy: '23:30' } });
    const body = { placeId: place, date: day(), startTime: '19:00', door: { leaveAt: '21:00', tripMinutes: 30, comfortMinutes: 15, settleMinutes: 0 } };
    const r = await v.post('/api/v1/planner/outing-checks', body);
    expect(r.status).toBe(200);
    expect(await prisma.plan.count({ where: { userId: v.userId } })).toBe(0);
    const p = r.body.proposals[0];
    expect(p.door).toMatchObject({ state: 'ok', marginMinutes: 120 });
    const saved = await v.post('/api/v1/planner/outing-checks/save', { ...body, proposalId: p.id });
    expect(saved.status).toBe(201);
    expect(saved.body).toMatchObject({ status: 'DRAFT', content: { place: { placeId: place }, door: { marginMinutes: 120 } } });

    // Relecture depuis le plan : l'identifiant et les réglages sont ceux choisis.
    const again = await v.post('/api/v1/planner/outing-checks', { planId: saved.body.id });
    expect(again.body).toMatchObject({ place: { id: place }, planId: saved.body.id, settings: { tripMinutes: 30, settleMinutes: 0, leaveAt: '21:00' } });
    // Modification : le même brouillon, pas un deuxième.
    const change = { planId: saved.body.id, door: { tripMinutes: 40 } };
    const next = await v.post('/api/v1/planner/outing-checks', change);
    const upd = await v.post('/api/v1/planner/outing-checks/save', { ...change, proposalId: next.body.proposals[0].id });
    expect(upd.body.id).toBe(saved.body.id);
    expect(upd.body.content.door.marginMinutes).toBe(110);

    // Autre sortie : les durées habituelles sont reprises, et c'est dit ; l'heure de sortie ne l'est pas.
    const other = await v.post('/api/v1/planner/outing-checks', { placeId: ramp, date: day(), startTime: '18:00', door: {} });
    expect(other.body.settings).toMatchObject({ comfortMinutes: 15, settleMinutes: 0, leaveAt: null, tripMinutes: null, reused: true });

    // Validation, puis nouvelle vérification : le plan validé ne bouge pas, un brouillon le remplacera.
    const ok = await v.post(`/api/v1/planner/plans/${upd.body.id}/confirm`, { acknowledgeWarnings: true });
    expect(ok.status, JSON.stringify(ok.body)).toBe(200);
    const c = { planId: upd.body.id, door: { leaveAt: '21:30' } };
    const c1 = await v.post('/api/v1/planner/outing-checks', c);
    const c2 = await v.post('/api/v1/planner/outing-checks/save', { ...c, proposalId: c1.body.proposals[0].id });
    expect(c2.body).toMatchObject({ status: 'DRAFT', replacesId: upd.body.id });
    expect((await v.get(`/api/v1/planner/plans/${upd.body.id}`)).body.status).toBe('CONFIRMED');
  });

  it('refuse : plan d’une autre personne, sujet multiple, durée négative, heure manquante, proposition périmée ou refusée', async () => {
    const v = await newUser();
    const w = await newUser();
    const mine = await v.post('/api/v1/planner/plans', { intent: 'restaurant samedi soir' });
    expect((await w.post('/api/v1/planner/outing-checks', { planId: mine.body.id })).status).toBe(404);
    expect((await v.post('/api/v1/planner/outing-checks', { placeId: place, planId: mine.body.id })).status).toBe(400);
    expect((await v.post('/api/v1/planner/outing-checks', { placeId: place, date: day(), startTime: '19:00', door: { tripMinutes: -1 } })).status).toBe(400);
    expect((await v.post('/api/v1/planner/outing-checks', { placeId: place })).body.error.code).toBe('time_needed');
    expect((await v.post('/api/v1/planner/outing-checks/save', { placeId: place, date: day(), startTime: '19:00', proposalId: '000000000000' })).status).toBe(409);
    const late = { placeId: place, date: day(), startTime: '19:00', door: { leaveAt: '23:00', tripMinutes: 60, returnBy: '23:30' } };
    await v.patch('/api/v1/me/profile', { ...needsConsent, transportPrefs: ['taxi'] });
    const r = await v.post('/api/v1/planner/outing-checks', late);
    expect(r.body.proposals[0]).toMatchObject({ verdict: 'refused', door: { overrunMinutes: 30 } });
    expect((await v.post('/api/v1/planner/outing-checks/save', { ...late, proposalId: r.body.proposals[0].id })).status).toBe(422);
  });
});
