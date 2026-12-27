import { writeFileSync } from 'node:fs';
import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import type { PlaceCategory } from '@prisma/client';
import { prisma } from '../src/lib/prisma';
import { findSpontaneous, freeWindow, type SpontaneousInput } from '../src/modules/ideas/spontaneous';
import { NETWORKS } from '../src/modules/move/networks';
import { buildSnapshot, setTransitSnapshots, transitSnapshot, type RawSnapshot, type Snapshot } from '../src/modules/move/transit';
import { parseIntent } from '../src/modules/planner/intent';
import { checkOuting } from '../src/modules/planner/outingCheck';
import { EMPTY_SENSITIVE, getFullProfile, type FullProfile, type Sensitive } from '../src/modules/profile/service';
import { newUser, needsConsent, type TestUser } from './helpers';

/**
 * F18 « Sortir spontanément avec un temps limité » : recette déterministe du fichier de vagues.
 * Ville, lieux, lignes et prix ENTIÈREMENT FICTIFS, Europe/Paris. Samedi 16 janvier 2027.
 */
const CITY = `Tempsville ${Date.now()}`;
const at = (hm: string, day = '2027-01-16') => new Date(`${day}T${hm}:00+01:00`);
const NOW = at('15:30');
const HOME = { lat: 45.75, lon: 4.83 };
const OTHER = { lat: 45.79, lon: 4.8 };
const VENUE = { lat: 45.77, lon: 4.86 };
const stop = (id: string, name: string, p: { lat: number; lon: number }) => ({ id, name, ...p, parent: null, gtfsWheelchair: 'yes' as const, osmWheelchair: null, osmId: null });

/** Maison (A), Salle (B), Gare (C). Un départ toutes les 15 min dans chaque sens, 15 min de trajet vers B, 20 vers C. */
function network(): Snapshot {
  const trips: RawSnapshot['trips'] = [];
  for (let m = 9 * 60; m <= 22 * 60; m += 15) trips.push([0, 0, 0, 'yes', 0, [m * 60, 15 * 60, 0]], [0, 0, 0, 'yes', 1, [m * 60, 15 * 60, 0]], [0, 0, 0, 'yes', 2, [m * 60, 20 * 60, 0]]);
  return buildSnapshot({
    source: { name: 'Réseau fictif', agency: 'Test', agencyUrl: 'https://exemple.invalid', agencyPhone: null, licence: 'test', url: 'https://exemple.invalid', feedVersion: null, validFrom: '20270101', validTo: '20270430', sha256: '', osmMatchedStops: 0, gtfsWheelchairStops: 0, gtfsWheelchairTrips: 0 },
    stops: [stop('A', 'Arrêt Maison', HOME), stop('B', 'Arrêt Salle', VENUE), stop('C', 'Arrêt Gare', OTHER)], routes: [{ id: 'N1', short: 'N1', long: 'N1', type: 3, color: null }],
    services: [['20270116', '20270117']], headsigns: ['Direction fictive'], patterns: [[0, 1], [1, 0], [1, 2]], trips, transfers: [],
  }, NETWORKS.find((n) => n.id === 'tcl')!);
}

let u: TestUser;
let base: FullProfile;
const who = (s: Partial<Sensitive> = {}, o: Partial<FullProfile> = {}): FullProfile => ({
  ...base, city: CITY, mobilityModes: ['electric_wheelchair'], transportPrefs: ['taxi'], interests: [], ...o,
  sensitive: { ...EMPTY_SENSITIVE, accessNeeds: ['step_free_entrance'], maxWalkMinutes: 15, prepTimeMinutes: 10, ...s },
});
/** La recette : de 16 h à 18 h, 10 préparation, 20 aller, 15 attente, 25 retour, 10 de marge. */
const RECIPE: SpontaneousInput = { startAt: '16:00', minutes: 120, tripMinutes: 20, waitMinutes: 15, tripBackMinutes: 25, marginMinutes: 10, minStayMinutes: 40, budgetCents: 4500 };
const find = (i: SpontaneousInput = {}, p = who(), now = NOW) => findSpontaneous(u.userId, { ...RECIPE, ...i }, now, p);
type Result = Awaited<ReturnType<typeof find>>;
const why = (r: Result, title: string) => r.excluded.find((e) => e.title === title);

async function venue(name: string, o: { category?: PlaceCategory; hours?: string | null; step?: 'yes' | 'no' } = {}) {
  const p = await prisma.place.create({ data: {
    name, category: o.category ?? 'MUSEUM', address: '1 rue Fictive', city: CITY, latitude: VENUE.lat, longitude: VENUE.lon, origin: 'COMMUNITY', isDemo: false, openingHours: o.hours === undefined ? 'Mo-Su 09:00-20:00' : o.hours,
    attributes: { create: [{ key: 'ENTRANCE_STEP_FREE', value: o.step ?? 'yes', status: 'VERIFIED', verifiedAt: new Date('2026-12-20'), collectedAt: new Date('2026-12-20') }] },
  } });
  return p.id;
}
const show = (title: string, placeId: string, start: Date, end: Date | null, priceText: string | null = '8 €') =>
  prisma.cultureEvent.create({ data: { source: 'test', sourceId: randomUUID(), license: 'test', title, types: ['Concert'], startDate: start, endDate: end, allDay: false, venueName: `${title} (salle)`, city: CITY, lat: VENUE.lat, lon: VENUE.lon, placeId, priceText } });
const clear = async () => {
  await prisma.cultureEvent.deleteMany({ where: { city: CITY } });
  await prisma.place.deleteMany({ where: { city: CITY } });
  await prisma.ideaNote.deleteMany({ where: { userId: u.userId } });
  await prisma.calendarEvent.deleteMany({ where: { userId: u.userId } });
};

beforeAll(async () => {
  u = await newUser();
  await u.patch('/api/v1/me/profile', { ...needsConsent, city: 'Paris' });
  base = await getFullProfile(u.userId);
});
beforeEach(async () => {
  setTransitSnapshots([transitSnapshot('stan')!, network()]);
  await clear();
});
afterAll(async () => {
  await clear();
  setTransitSnapshots();
});

describe('F18 — fenêtre', () => {
  it('recette : 120 − 10 − 20 − 15 − 25 − 10 = 40 minutes ; retour inconnu, aucune heure inventée', () => {
    const i = { from: at('16:00'), to: at('18:00'), prep: 10, trip: 20, wait: 15, back: 25, margin: 10 };
    expect(freeWindow(i)).toEqual({ onSiteMinutes: 40, startsAt: at('16:45'), leaveBy: at('17:25'), homeBy: at('17:50') });
    expect(freeWindow({ ...i, back: null })).toEqual({ onSiteMinutes: null, startsAt: at('16:45'), leaveBy: null, homeBy: at('17:50') });
    expect(freeWindow({ ...i, trip: 0, back: 0 }).onSiteMinutes).toBe(85);
    expect(freeWindow({ ...i, trip: 90 }).onSiteMinutes).toBe(-30);
  });
  it('passage à l’heure d’été : une durée reste une durée', () => {
    // 28 mars 2027 : 2 h devient 3 h à Paris. De 1 h à 4 h au mur, il n'y a que deux heures.
    const r = freeWindow({ from: new Date('2027-03-28T01:00:00+01:00'), to: new Date('2027-03-28T04:00:00+02:00'), prep: 10, trip: 20, wait: 15, back: 25, margin: 10 });
    expect(r.onSiteMinutes).toBe(40);
  });
});

describe('F18 — options', () => {
  it('recette complète : 40 min sur place, repartir à 17 h 25, chez soi à 17 h 50 ; 45 min exclue', async () => {
    const id = await venue('Musée Bref');
    await show('Concert de 45 minutes', id, at('16:45'), at('17:30'));
    const r = await find();
    expect(r.window).toMatchObject({ onSiteMinutes: 40, minutes: 120, leaveBy: '2027-01-16T17:25:00+01:00', homeBy: '2027-01-16T17:50:00+01:00' });
    expect(r.options).toHaveLength(1);
    expect(r.options[0]).toMatchObject({ title: 'Musée Bref', onSiteMinutes: 40, startsAt: '2027-01-16T16:45:00+01:00', leaveBy: '2027-01-16T17:25:00+01:00', home: '2027-01-16T17:50:00+01:00', leaveHome: '2027-01-16T16:10:00+01:00' });
    expect(why(r, 'Concert de 45 minutes')).toMatchObject({ filter: 'time', text: 'Il reste 40 min sur place, il en faut 45.' });
    expect(r.questions).toEqual([]);
  });
  it('au moins 45 min : le lieu est exclu, et chaque changement seul dit ce qu’il débloque', async () => {
    await venue('Musée Bref');
    const r = await find({ minStayMinutes: 45 });
    expect(r.options).toEqual([]);
    expect(why(r, 'Musée Bref')?.text).toBe('Il reste 40 min sur place, il en faut 45.');
    expect(r.unlocks.map((x) => [x.field, x.change, x.count, x.titles])).toEqual([
      ['minutes', { minutes: 135 }, 1, ['Musée Bref']],
      ['minStayMinutes', { minStayMinutes: 40 }, 1, ['Musée Bref']],
      ['marginMinutes', { marginMinutes: 5 }, 1, ['Musée Bref']],
    ]);
    // Ce qui est annoncé est vrai.
    for (const x of r.unlocks) expect((await find({ minStayMinutes: 45, ...x.change })).options.map((o) => o.title)).toEqual(['Musée Bref']);
  });
  it('retour inconnu : à part, jamais parmi les options, sans heure inventée ; la question est posée', async () => {
    await venue('Musée Bref');
    const r = await find({ tripBackMinutes: null });
    expect(r.options).toEqual([]);
    expect(r.toCheck).toHaveLength(1);
    expect(r.toCheck[0]).toMatchObject({ title: 'Musée Bref', onSiteMinutes: null, leaveBy: null, home: null, returnText: null });
    expect(r.toCheck[0].toCheck[0]).toContain('Durée du retour inconnue');
    expect(r.window.onSiteMinutes).toBeNull();
    expect(r.questions).toEqual([{ field: 'tripBackMinutes', text: 'Combien de temps dure le retour ?', blocking: false }]);
  });
  it('seul l’aller inconnu bloque ; les autres durées viennent du profil ou sont dites supposées', async () => {
    await venue('Musée Bref');
    const r = await findSpontaneous(u.userId, { startAt: '16:00' }, NOW, who());
    expect(r.questions.filter((q) => q.blocking).map((q) => q.field)).toEqual(['tripMinutes']);
    expect([...r.options, ...r.toCheck, ...r.excluded]).toEqual([]);
    expect(r.assumptions.map((a) => [a.field, a.minutes, a.source])).toEqual([
      ['prepMinutes', 10, 'profile'], ['tripMinutes', null, 'unknown'], ['waitMinutes', 15, 'default'], ['minStayMinutes', 45, 'default'], ['tripBackMinutes', null, 'unknown'], ['marginMinutes', 10, 'default'],
    ]);
    // L'aller seul suffit : le retour au même endroit est supposé égal, et dit comme tel.
    const same = await findSpontaneous(u.userId, { startAt: '16:00', tripMinutes: 20 }, NOW, who());
    expect(same.assumptions.find((a) => a.field === 'tripBackMinutes')).toMatchObject({ minutes: 20, source: 'same' });
    expect(same.options[0].onSiteMinutes).toBe(45);
  });
  it('rentrer ailleurs : le retour n’est pas supposé égal à l’aller, et le nom choisi est repris', async () => {
    await venue('Musée Bref');
    const unknown = await find({ returnElsewhere: true, returnLabel: 'Chez une amie', tripBackMinutes: undefined });
    expect(unknown.toCheck).toHaveLength(1);
    const r = await find({ returnElsewhere: true, returnLabel: 'Chez une amie' });
    expect(r.options[0].returnText).toContain('à destination (Chez une amie) à 17 h 50');
    expect(r.back).toMatchObject({ same: false, label: 'Chez une amie' });
  });
  it('fermeture, accès, budget, idée écartée : exclus avec leur raison ; l’accès ne se débloque pas', async () => {
    await venue('Ferme tôt', { hours: 'Mo-Su 09:00-17:00' });
    await venue('Avec marche', { step: 'no', category: 'BAR' });
    const id = await venue('Salle', { category: 'CONCERT_VENUE' });
    await show('Trop cher', id, at('16:45'), at('17:15'), '60 €');
    const r = await find();
    expect(why(r, 'Ferme tôt')).toMatchObject({ filter: 'closed', text: 'Ferme à 17 h 00 : 15 min possibles sur place, il en faut 40.' });
    expect(why(r, 'Avec marche')?.filter).toBe('access');
    expect(why(r, 'Trop cher')?.filter).toBe('budget');
    expect(r.unlocks).toEqual([{ field: 'budgetCents', label: 'Monter le budget à 60 €', change: { budgetCents: 6000 }, count: 1, titles: ['Trop cher'] }]);
  });
  it('un soin fixe et l’heure limite du profil bornent le temps, sans être déplacés', async () => {
    await venue('Musée Bref');
    await prisma.calendarEvent.create({ data: { userId: u.userId, title: 'Soin fictif', category: 'CARE', startAt: at('17:45'), endAt: at('18:15'), isFixed: true } });
    const r = await find({ minStayMinutes: 20 });
    expect(r.window).toMatchObject({ minutes: 105, onSiteMinutes: 25, to: '2027-01-16T17:45:00+01:00' });
    expect(r.notices).toEqual(['Le temps s’arrête à 17 h 45, avant « Soin fictif ».']);
    // Plus de temps ne débloque rien : le soin ne bouge pas.
    expect((await find({ minStayMinutes: 30 })).unlocks.map((x) => x.field)).not.toContain('minutes');
    expect((await find({}, who({ returnBy: '17:30' }))).window.to).toBe('2027-01-16T17:30:00+01:00');
  });
  it('un temps libre qui passe minuit garde les bonnes dates', async () => {
    await venue('Bar de nuit', { category: 'BAR', hours: 'Mo-Su 18:00-04:00' });
    const r = await find({ startAt: '23:00' }, who(), at('22:50'));
    expect(r.options[0]).toMatchObject({ startsAt: '2027-01-16T23:45:00+01:00', leaveBy: '2027-01-17T00:25:00+01:00', home: '2027-01-17T00:50:00+01:00', onSiteMinutes: 40 });
  });
  it('transports publiés : trajet propre au lieu, autre arrêt de retour possible, temps jusqu’à l’arrêt demandé', async () => {
    await venue('Musée Bref');
    const pt: SpontaneousInput = { startAt: '16:00', minutes: 150, transport: 'public_transport', waitMinutes: 15, marginMinutes: 10, minStayMinutes: 30 };
    const p = who({ homeStopId: 'tcl:A' }, { transportPrefs: ['public_transport'] });
    const ask = await findSpontaneous(u.userId, pt, NOW, p);
    expect(ask.questions.map((q) => [q.field, q.blocking])).toEqual([['homeToStopMinutes', true], ['stopToHomeMinutes', false]]);
    const r = await findSpontaneous(u.userId, { ...pt, homeToStopMinutes: 5, stopToHomeMinutes: 5 }, NOW, p);
    expect(r.options).toHaveLength(1);
    const o = r.options[0];
    expect(+new Date(o.leaveHome!)).toBeGreaterThanOrEqual(+at('16:10'));
    expect(+new Date(o.home!)).toBeLessThanOrEqual(+at('18:20'));
    expect(o.onSiteMinutes).toBeGreaterThanOrEqual(30);
    const gare = await findSpontaneous(u.userId, { ...pt, homeToStopMinutes: 5, returnElsewhere: true, returnStopId: 'tcl:C' }, NOW, p);
    expect(gare.back).toMatchObject({ stop: 'Arrêt Gare', same: false });
    const c = await checkOuting(u.userId, gare.options[0].check, NOW, p);
    expect(c.answer.proposals[0].door.segments.filter((s) => s.kind === 'ride').map((s) => s.label)).toEqual(['Ligne N1, de Arrêt Maison à Arrêt Salle', 'Ligne N1, de Arrêt Salle à Arrêt Gare']);
  });
  it('le choix devient un brouillon modifiable avec les mêmes heures, sans ressaisie', async () => {
    const start = new Date(Date.now() + 26 * 3600_000);
    await venue('Musée Bref', { hours: '24/7' });
    const later = new Date(Math.ceil(start.getTime() / 60_000) * 60_000);
    // `now` futur : la vérification et l'enregistrement utilisent l'heure réelle, avant la sortie.
    const r = await findSpontaneous(u.userId, { ...RECIPE, startAt: undefined, returnElsewhere: true, returnLabel: 'Chez une amie' }, later, who());
    const o = r.options[0];
    expect(o.onSiteMinutes).toBe(40);
    const check = await u.post('/api/v1/planner/outing-checks', o.check);
    expect(check.status, JSON.stringify(check.body)).toBe(200);
    expect(check.body.settings).toMatchObject({ prepMinutes: 10, tripMinutes: 20, tripBackMinutes: 25, settleMinutes: 15, comfortMinutes: 10, returnLabel: 'Chez une amie' });
    const p = check.body.proposals.find((x: { mode: string }) => x.mode === 'taxi');
    expect(+new Date(p.door.home)).toBe(+new Date(o.home!));
    const plan = await u.post('/api/v1/planner/outing-checks/save', { ...o.check, proposalId: p.id });
    expect(plan.status, JSON.stringify(plan.body)).toBeLessThan(300);
    const kept = await prisma.plan.findFirstOrThrow({ where: { userId: u.userId }, orderBy: { createdAt: 'desc' } });
    expect((kept.content as { adjustments: { door: object } }).adjustments.door).toMatchObject({ tripBackMinutes: 25, returnLabel: 'Chez une amie', prepMinutes: 10 });
    expect(kept.status).toBe('DRAFT');
    await prisma.plan.deleteMany({ where: { userId: u.userId } });
  });
  it('route : validation, ville absente, heure passée, raccourci réglable', async () => {
    expect((await u.post('/api/v1/ideas/spontaneous', { minutes: 5 })).status).toBe(400);
    expect((await u.post('/api/v1/ideas/spontaneous', { latitude: 1 })).status).toBe(400);
    await expect(find({ startAt: '14:00' })).rejects.toMatchObject({ code: 'departure_passed' });
    await expect(find({}, who({}, { city: null }))).rejects.toMatchObject({ code: 'city_needed' });
    const s = (await u.get('/api/v1/ideas/settings')).body;
    expect(s.quickMinutes).toBe(120);
    await u.put('/api/v1/ideas/settings', { ...s, quickMinutes: null });
    expect((await u.get('/api/v1/ideas/settings')).body.quickMinutes).toBeNull();
  });
  it.runIf(process.env.FIXTURES === '1')('écrit la fixture de l’application', async () => {
    await venue('Musée Fictif');
    await venue('Café Fictif', { category: 'BAR', hours: null });
    const id = await venue('Salle Fictive', { category: 'CONCERT_VENUE' });
    await show('Concert de 45 minutes', id, at('16:45'), at('17:30'));
    const clean = (r: object) => JSON.parse(JSON.stringify(r).replaceAll(CITY, 'Tempsville'));
    writeFileSync('../mobile/test/fixtures/spontaneous.json', JSON.stringify({
      ask: clean(await findSpontaneous(u.userId, { startAt: '16:00' }, NOW, who())),
      found: clean(await find()),
      none: clean(await find({ minStayMinutes: 45 })),
      unknownBack: clean(await find({ tripBackMinutes: null })),
    }, null, 1));
  });
});

describe('F18 — phrases', () => {
  it('« dans 2 heures » part de maintenant, « j’ai deux heures » est une durée', () => {
    const p = (t: string, now = at('15:30')) => { const i = parseIntent(t, now, [], 'Europe/Paris'); return [i.startTime, i.timeExplicit, i.durationMinutes, i.dateLabel]; };
    expect(p('un café dans 2 heures').slice(0, 2)).toEqual(['17:30', true]);
    expect(p('un café dans une demi-heure')[0]).toBe('16:00');
    expect(p('un bar dans 2 heures', at('23:00')).slice(0, 1).concat(p('un bar dans 2 heures', at('23:00')).slice(3))).toEqual(['01:00', 'demain']);
    expect(p('J’ai deux heures pour un musée')[2]).toBe(120);
    expect(p('J’ai 2 heures pour un musée')[1]).toBe(false);
    expect(p('un café à 2 h')[0]).toBe('02:00');
  });
});
