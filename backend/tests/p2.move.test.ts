import { beforeAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { buildPlan } from '../src/modules/planner/engine';
import { getFullProfile } from '../src/modules/profile/service';
import { earliestArrival, searchStops, transitSnapshot } from '../src/modules/move/transit';
import { newUser, needsConsent } from './helpers';

/**
 * Freedom Move — horaires réels STAN (GTFS publié, valable du 28/10/2026 au 24/02/2027).
 * Les dates de test sont fixées dans cette période pour rester déterministes.
 */
const snap = transitSnapshot()!;
const gare = searchStops(snap, 'Gare - Pierre Semard')[0];
const brabois = searchStops(snap, 'Parc de Brabois')[0];
let placeId = '';

beforeAll(async () => {
  // Lieu réel fictif pour le test (non marqué démo, coordonnées près de l'arrêt Parc de Brabois).
  const p = await prisma.place.create({
    data: { name: `Test Move ${Date.now()}`, category: 'RESTAURANT', address: '1 rue du Test', city: 'Vandœuvre-lès-Nancy', latitude: brabois.lat, longitude: brabois.lon + 0.001, origin: 'COMMUNITY' },
  });
  placeId = p.id;
});

describe('Moteur d’itinéraires (GTFS STAN)', () => {
  it('calcule un trajet réel, sans jamais confirmer une accessibilité non déclarée', () => {
    const j = earliestArrival(snap, { lat: gare.lat, lon: gare.lon, label: 'A' }, { lat: brabois.lat, lon: brabois.lon, label: 'B' }, new Date('2027-01-11T18:00:00+01:00'), {
      speedKmh: 3,
      maxWalkMinutes: 10,
      transferBufferS: 240,
    })!;
    expect(j).toBeTruthy();
    const rides = j.legs.filter((l) => l.kind === 'ride');
    expect(rides.length).toBeGreaterThan(0);
    expect(new Date(j.departure).getTime()).toBeGreaterThanOrEqual(new Date('2027-01-11T18:00:00+01:00').getTime());
    expect(j.accessibility).not.toBe('confirmed');
    expect(j.accessibilityNotes.join(' ')).toMatch(/Horaires théoriques/);
    // Les heures s'enchaînent.
    for (let i = 1; i < j.legs.length; i++) {
      const a = j.legs[i - 1] as any;
      const b = j.legs[i] as any;
      if (a.arrival && b.departure) expect(new Date(b.departure).getTime()).toBeGreaterThanOrEqual(new Date(a.arrival).getTime() - 1000);
    }
  });

  it('refuse une date hors de la période des horaires publiés', async () => {
    const u = await newUser();
    const r = await u.post('/api/v1/move/journeys', { from: { stopId: gare.id }, to: { placeId }, departAt: '2027-06-01T18:00:00+02:00' });
    expect(r.status).toBe(422);
    expect(r.body.error.code).toBe('outside_timetable');
  });

  it('API : source, recherche d’arrêts, trajet', async () => {
    const u = await newUser();
    const src = await u.get('/api/v1/move/source');
    expect(src.body.transit.validTo).toBe('20270224');
    expect(src.body.transit.vehiclesWithDeclaredAccessibility).toBe(0);
    expect(src.body.alternatives.find((a: any) => a.id === 'handistan').phone).toBe('03 83 51 05 43');
    const stops = await u.get('/api/v1/move/stops?q=brabois');
    expect(stops.body.items.length).toBeGreaterThan(0);
    const r = await u.post('/api/v1/move/journeys', { from: { stopId: gare.id }, to: { placeId }, arriveBy: '2027-01-11T19:30:00+01:00' });
    expect(r.status).toBe(200);
    expect(r.body.method).toBe('calculated');
    expect(new Date(r.body.journey.arrival).getTime()).toBeLessThanOrEqual(new Date('2027-01-11T19:30:00+01:00').getTime());
  });
});

describe('Profil de mobilité et Freedom Planner', () => {
  it('arrêt habituel vérifié et chiffré', async () => {
    const u = await newUser();
    expect((await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { homeStopId: 'NEXISTEPAS' } })).status).toBe(400);
    const ok = await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { homeStopId: gare.id, maxWalkMinutes: 8, returnBy: '23:30' } });
    expect(ok.status).toBe(200);
    expect(ok.body.sensitive.homeStopId).toBe(gare.id);
    const row = await prisma.profile.findUniqueOrThrow({ where: { userId: u.userId } });
    expect(row.sensitiveEnc).not.toContain(gare.id);
  });

  it('sans arrêt habituel : durée forfaitaire annoncée comme telle', async () => {
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { ...needsConsent, transportPrefs: ['public_transport'], mobilityModes: ['manual_wheelchair'] });
    const profile = await getFullProfile(u.userId);
    const c = await buildPlan(u.userId, 'restaurant lundi 19h', profile, { forcePlaceId: placeId, now: new Date('2027-01-08T10:00:00+01:00'), intent: undefined });
    expect(c.travel?.method).toBe('fixed_estimate');
    expect((c.travel as any).reason).toMatch(/arrêt de départ/);
    expect(c.steps.find((s) => s.id === 'transport')!.details.join(' ')).toMatch(/forfaitaire/);
  });

  it('avec arrêt habituel : aller et retour calculés, heure limite vérifiée', async () => {
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { ...needsConsent,
      city: 'Vandœuvre-lès-Nancy',
      transportPrefs: ['public_transport'],
      mobilityModes: ['manual_wheelchair'],
      sensitive: { homeStopId: gare.id, returnBy: '20:30' },
    });
    const profile = await getFullProfile(u.userId);
    const c = await buildPlan(u.userId, 'restaurant lundi 19h', profile, { forcePlaceId: placeId, now: new Date('2027-01-08T10:00:00+01:00') });
    expect(c.travel?.method).toBe('calculated');
    const t = c.travel as any;
    expect(t.outbound.legs.some((l: any) => l.kind === 'ride')).toBe(true);
    // Arrivée avant le début (19 h) moins la marge d'installation.
    expect(new Date(t.outbound.arrival).getTime()).toBeLessThanOrEqual(new Date('2027-01-11T18:30:00+01:00').getTime());
    expect(c.window!.departure).toBe(t.outbound.departure);
    // Retour impossible avant 20:30 pour un repas de 19 h → signalé, plan à confirmer.
    expect(c.feasibility).not.toBe('ready');
    expect(c.feasibilityReasons.join(' ')).toMatch(/heure limite|Pas de retour/);
    expect(c.disclaimers[0]).toMatch(/horaires théoriques réels/);
  });
});

describe('Signalement d’obstacles (modéré)', () => {
  it('invisible avant modération, publié après, pas d’auto-modération, isolation', async () => {
    const a = await newUser();
    const b = await newUser();
    const m = await newUser();
    await prisma.user.update({ where: { id: m.userId }, data: { role: 'MODERATOR' } });
    const created = await a.post('/api/v1/move/obstacles', { kind: 'ELEVATOR_OUT_OF_ORDER', stopId: brabois.id, description: 'Ascenseur à l’arrêt' });
    expect(created.status).toBe(201);
    const id = created.body.id;
    const box = `?minLat=${brabois.lat - 0.01}&maxLat=${brabois.lat + 0.01}&minLon=${brabois.lon - 0.01}&maxLon=${brabois.lon + 0.01}`;
    expect((await b.get(`/api/v1/move/obstacles${box}`)).body.items.some((o: any) => o.id === id)).toBe(false);
    expect((await a.get(`/api/v1/move/obstacles${box}`)).body.items.find((o: any) => o.id === id).status).toBe('PENDING');
    // Un membre ne peut ni modérer ni lever le signalement d'un autre.
    expect((await b.post(`/api/v1/moderation/obstacles/${id}/decision`, { decision: 'approve' })).status).toBe(403);
    expect((await b.post(`/api/v1/move/obstacles/${id}/resolve`)).status).toBe(404);
    const list = await m.get('/api/v1/moderation/obstacles');
    expect(list.body.items.find((o: any) => o.id === id).userId).toBeUndefined();
    expect((await m.post(`/api/v1/moderation/obstacles/${id}/decision`, { decision: 'approve' })).status).toBe(200);
    expect((await m.post(`/api/v1/moderation/obstacles/${id}/decision`, { decision: 'reject' })).status).toBe(409);
    const visible = await b.get(`/api/v1/move/obstacles${box}`);
    expect(visible.body.items.find((o: any) => o.id === id).mine).toBe(false);
    // Le trajet vers un lieu proche mentionne l'obstacle.
    const r = await b.post('/api/v1/move/journeys', { from: { stopId: gare.id }, to: { placeId }, departAt: '2027-01-11T18:00:00+01:00' });
    expect(r.body.obstacles.some((o: any) => o.id === id)).toBe(true);
    expect((await a.post(`/api/v1/move/obstacles/${id}/resolve`)).status).toBe(204);
    expect((await b.get(`/api/v1/move/obstacles${box}`)).body.items.some((o: any) => o.id === id)).toBe(false);
  });

  it('un modérateur ne valide pas son propre signalement', async () => {
    const m = await newUser();
    await prisma.user.update({ where: { id: m.userId }, data: { role: 'MODERATOR' } });
    const c = await m.post('/api/v1/move/obstacles', { kind: 'WORKS', lat: 48.69, lon: 6.18 });
    expect((await m.post(`/api/v1/moderation/obstacles/${c.body.id}/decision`, { decision: 'approve' })).status).toBe(403);
  });
});
