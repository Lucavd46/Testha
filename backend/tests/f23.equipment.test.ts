import { writeFileSync } from 'node:fs';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { distance, judgeCharge, type Charge, type Item, type OutingNote } from '../src/modules/equipment/calc';
import { newUser, needsConsent, type TestUser } from './helpers';

/** F23 « Retrouver ses équipements et anticiper une panne ». Équipements, prestataires et lieux ENTIÈREMENT FICTIFS. */
const TAG = `f23-${Date.now()}`, CITY = `Rouleville ${TAG}`, API = '/api/v1/equipment';
const day = (n: number) => new Date(Date.now() + n * 864e5).toLocaleDateString('en-CA', { timeZone: 'Europe/Paris' });
let hall: string;
beforeAll(async () => {
  hall = (await prisma.place.create({ data: { name: 'Salle Fictive', category: 'CONCERT_VENUE', address: '1 rue Fictive', city: CITY, latitude: 45.7, longitude: 4.8, origin: 'COMMUNITY', attributes: { create: [{ key: 'DOOR_WIDTH_CM', value: '75', status: 'DECLARED', collectedAt: new Date() }, { key: 'ENTRANCE_STEP_FREE', value: 'yes', status: 'DECLARED', collectedAt: new Date() }] } } })).id;
});
afterAll(async () => { await prisma.place.deleteMany({ where: { city: CITY } }); });

async function person() {
  const u = await newUser();
  expect((await u.patch('/api/v1/me/profile', { ...needsConsent, city: CITY, mobilityModes: ['manual_wheelchair'], transportPrefs: ['adapted_transport'], sensitive: { accessNeeds: ['step_free_entrance'], minDoorWidthCm: 70, maxStepCm: 3 } })).status).toBe(200);
  return u;
}
const look = async (u: TestUser) => (await u.get(API)).body;
async function ok(u: TestUser, change: object) {
  const r = await u.post(`${API}/changes`, { version: (await look(u)).version, change });
  expect(r.status, JSON.stringify(r.body)).toBe(200);
  return r.body;
}
const item = (name: string, o: object = {}) => ({ op: 'item', item: { kind: 'electric_wheelchair', name, ...o } });
const ident = (v: any, name: string) => v.items.find((i: any) => i.name === name).id as string;
const ahead = async (u: TestUser, id: string) => (await u.get(`${API}/preview?id=${id}`)).body;
async function use(u: TestUser, id: string) {
  const p = await ahead(u, id), r = await u.post(`${API}/switch`, { version: p.version, id, token: p.token });
  expect(r.status, JSON.stringify(r.body)).toBe(200);
  return r.body;
}
async function plan(u: TestUser, n: number, confirm = false) {
  const input = { placeId: hall, date: day(n), startTime: '20:00', door: { leaveAt: '22:00', tripMinutes: 20 } };
  const proposal = (await u.post('/api/v1/planner/outing-checks', input)).body.proposals[0];
  const r = await u.post('/api/v1/planner/outing-checks/save', { ...input, proposalId: proposal.id }), id = (r.body.plan ?? r.body).id as string;
  if (confirm) await prisma.plan.update({ where: { id }, data: { status: 'CONFIRMED' } });
  return id;
}
const raw = async (id: string) => JSON.stringify((await prisma.plan.findUniqueOrThrow({ where: { id } })).content);
async function two(u: TestUser) {
  await ok(u, item('Léger fictif', { kind: 'manual_wheelchair', widthCm: 62, passageCm: 70, stepCm: 3 }));
  return ok(u, item('Large fictif', { model: 'Modèle Fictif 3', widthCm: 72, lengthCm: 110, heightCm: 95, weightKg: 140, passageCm: 80, stepCm: 3, rangeKm: 12, charger: 'Chargeur fictif 24 V', accessories: ['Tablette amovible'], provider: { name: 'Atelier Fictif', phone: '+33 1 99 00 00 01', hours: 'En semaine' }, dates: [{ label: 'Révision', on: day(20) }] }));
}

describe('F23 — recette', () => {
  it('deux largeurs : une porte devient incompatible après aperçu, les plans passés restent inchangés', async () => {
    const u = await person();
    const [draft, kept, past] = [await plan(u, 10), await plan(u, 12, true), await plan(u, 11, true)];
    const gone = (await prisma.plan.findUniqueOrThrow({ where: { id: past } })).content as any, shift = (iso: string) => new Date(Date.parse(iso) - 16 * 864e5).toISOString();
    await prisma.plan.update({ where: { id: past }, data: { date: new Date(Date.now() - 5 * 864e5), content: { ...gone, window: Object.fromEntries(Object.entries(gone.window).map(([k, x]) => [k, shift(x as string)])) } } });
    const [oldKept, oldPast] = [await raw(kept), await raw(past)];
    const v = await two(u);
    expect([v.currentId, v.outOfSync]).toEqual([null, false]);
    await use(u, ident(v, 'Léger fictif'));

    // L'aperçu dit tout, et n'enregistre rien.
    const p = await ahead(u, ident(v, 'Large fictif'));
    expect(p.criteria).toEqual([
      expect.objectContaining({ label: 'Largeur de passage', before: '70 cm', after: '80 cm', changed: true }),
      expect.objectContaining({ label: 'Marche franchissable', changed: false }),
      expect.objectContaining({ label: 'Façon de se déplacer', before: 'fauteuil manuel', after: 'fauteuil électrique', changed: true }),
    ]);
    expect(p.checked).toBe(2);
    expect(p.plans.map((x: any) => [x.id, x.state])).toEqual([[draft, 'worse'], [kept, 'worse']]);
    expect(p.plans[0].lines).toEqual([expect.stringMatching(/≥ 80 cm.*convient aujourd’hui, ne convient pas avec cet équipement/)]);
    expect((await u.get('/api/v1/me/profile')).body.sensitive.minDoorWidthCm).toBe(70);

    expect((await use(u, ident(v, 'Large fictif'))).currentId).toBe(ident(v, 'Large fictif'));
    const profile = (await u.get('/api/v1/me/profile')).body;
    expect([profile.sensitive.minDoorWidthCm, profile.sensitive.maxStepCm, profile.sensitive.accessNeeds, profile.mobilityModes]).toEqual([80, 3, ['step_free_entrance'], ['electric_wheelchair']]);
    // Brouillon recalculé ; plan validé et plan passé intacts en base, mais le plan validé prévient.
    expect((await u.get(`/api/v1/planner/plans/${draft}`)).body.content.feasibility).toBe('blocked');
    expect([await raw(kept), await raw(past)]).toEqual([oldKept, oldPast]);
    expect((await u.get(`/api/v1/planner/plans/${kept}`)).body.alerts.join(' ')).toMatch(/80 cm.*non satisfait/);
    expect((await u.get(`/api/v1/planner/plans/${past}`)).body.alerts).toEqual([]);
    // Et le retour au premier équipement rend la porte compatible.
    expect((await ahead(u, ident(v, 'Léger fictif'))).plans[0].state).toBe('better');
    await use(u, ident(v, 'Léger fictif'));
    expect((await u.get(`/api/v1/planner/plans/${draft}`)).body.content.feasibility).not.toBe('blocked');
  });

  it('une prise non documentée ne compte pas', async () => {
    const u = await person(), id = await plan(u, 9), v = await two(u);
    await use(u, ident(v, 'Large fictif'));
    const prep = async () => (await u.get(`${API}/outings/${id}`)).body;
    const charge = { placeId: hall, label: 'Prise du vestiaire', available: 'yes', compatible: 'yes' };
    let p = await ok(u, { op: 'charge', charge: { ...charge, source: 'guess' } }).then(prep);
    expect(p.charge).toMatchObject({ state: 'unknown', title: 'Aucune recharge documentée sur place', points: [{ state: 'unknown', reasons: ['Supposée : personne ne l’a confirmée'] }] });
    p = await ok(u, { op: 'charge', charge: { ...charge, id: p.charge.points[0].id, source: 'phone', validUntil: day(8) } }).then(prep);
    expect(p.charge.points[0].reasons).toEqual(['Information à redemander']);
    p = await ok(u, { op: 'charge', charge: { ...charge, id: p.charge.points[0].id, source: 'phone' } }).then(prep);
    expect(p.charge).toMatchObject({ state: 'ok', title: 'Recharge documentée : Prise du vestiaire' });

    // Distance : ce qui manque reste dit ; dépasser se voit même si une partie manque.
    expect(p.distance).toMatchObject({ state: 'unknown', missing: ['Trajet aller et retour, hors véhicule', 'Sur place'], rangeKm: 12 });
    p = await ok(u, { op: 'outing', planId: id, tripKm: 0, siteKm: 1.5 }).then(prep);
    expect(p.distance).toMatchObject({ state: 'unknown', title: 'Marge à choisir', knownKm: 1.5 });
    p = await ok(u, { op: 'outing', planId: id, marginKm: 3 }).then(prep);
    expect(p.distance).toMatchObject({ state: 'ok', knownKm: 1.5 });
    p = await ok(u, { op: 'outing', planId: id, siteKm: 10 }).then(prep);
    expect(p.distance).toMatchObject({ state: 'no', title: 'Dépasse de 1 km la distance que vous avez notée' });

    // Liste de la soirée, avec ce qui va avec l'équipement ; une case cochée reste cochée.
    expect(p.kit).toMatchObject({ type: 'evening', lines: expect.arrayContaining([{ text: 'Chargeur : Chargeur fictif 24 V', done: false }, { text: 'Tablette amovible', done: false }]) });
    await ok(u, { op: 'kit', type: 'evening', lines: ['Cape fictive', 'Cape fictive'] });
    p = await ok(u, { op: 'outing', planId: id, done: ['Cape fictive'] }).then(prep);
    expect([p.kit.lines[0], p.kit.lines.length, p.kit.left]).toEqual([{ text: 'Cape fictive', done: true }, 3, 2]);
  });
});

describe('F23 — règles', () => {
  const it0 = { rangeKm: 5, charger: 'x' } as Item, n = (o: object = {}): OutingNote => ({ planId: 'p', kit: null, done: [], homeKm: null, tripKm: null, siteKm: null, marginKm: null, ...o });
  it('distance calculée : marche connue aller et retour, reste à dire ; retour non calculé = partie manquante', () => {
    const leg = (m: number) => ({ legs: [{ kind: 'walk', distanceM: m }, { kind: 'ride' }] });
    const both = distance({ travel: { method: 'calculated', outbound: leg(400), inbound: leg(600) } } as never, n({ homeKm: 1, siteKm: 0, marginKm: 0 }), it0);
    expect(both).toMatchObject({ state: 'ok', knownKm: 2, missing: [] });
    expect(both.parts.map((p) => p.estimated)).toEqual([true, true, false, false]);
    expect(distance({ travel: { method: 'calculated', outbound: leg(400), inbound: null } } as never, n(), it0).missing).toEqual(['Retour, hors véhicule', 'Entre chez vous et l’arrêt, aller et retour', 'Sur place']);
    expect(distance({}, n({ tripKm: 1, siteKm: 1, marginKm: 1 }), null).title).toBe('Distance habituelle non notée');
  });
  it('prise : refus, incompatibilité, ancienneté', () => {
    const c = (o: Partial<Charge>): Charge => ({ id: 'c', placeId: 'p', label: 'Prise', available: 'yes', compatible: 'yes', source: 'seen', on: '2027-01-01', validUntil: null, note: null, ...o });
    expect(judgeCharge(c({}), '2027-02-01', it0).state).toBe('ok');
    expect(judgeCharge(c({ available: 'no' }), '2027-02-01', it0).state).toBe('no');
    expect(judgeCharge(c({ compatible: null }), '2027-02-01', it0).state).toBe('unknown');
    expect(judgeCharge(c({}), '2027-08-01', it0).reasons).toEqual(['Information à redemander']);
    expect(judgeCharge(c({}), '2027-02-01', { ...it0, charger: null }).state).toBe('unknown');
  });
  it('aperçu périmé refusé ; valeur absente garde le critère ; modifier l’équipement utilisé demande un nouvel aperçu', async () => {
    const u = await person();
    let v = await ok(u, item('Sans mesure fictif', { kind: 'other' }));
    const id = v.items[0].id, p = await ahead(u, id);
    expect(p.criteria.map((c: any) => [c.changed, !!c.note])).toEqual([[false, true], [false, true], [false, true]]);
    await u.patch('/api/v1/me/profile', { sensitive: { minDoorWidthCm: 72 } });
    expect((await u.post(`${API}/switch`, { version: p.version, id, token: p.token })).body.error.code).toBe('preview_changed');
    await use(u, id);
    v = await ok(u, { op: 'item', item: { id, kind: 'other', name: 'Sans mesure fictif', passageCm: 78 } });
    expect(v.outOfSync).toBe(true);
    expect((await u.get('/api/v1/me/profile')).body.sensitive.minDoorWidthCm).toBe(72);
    expect((await u.post(`${API}/changes`, { version: v.version, change: item('sans mesure FICTIF') })).body.error.code).toBe('item_exists');
    expect((await u.post(`${API}/changes`, { version: v.version, change: item('Trop étroit', { widthCm: 80, passageCm: 70 }) })).body.error.code).toBe('passage_too_small');
    expect((await u.post(`${API}/changes`, { version: 1, change: item('Autre') })).body.error.code).toBe('equipment_changed');
    // Retirer l'équipement utilisé ne touche pas aux critères.
    v = await ok(u, { op: 'removeItem', id });
    expect([v.items, v.currentId]).toEqual([[], null]);
    expect((await u.get('/api/v1/me/profile')).body.sensitive.minDoorWidthCm).toBe(72);
  });
  it('panne : contacts enregistrés, fiche minimale, lieu et nom non cochés, aucune consigne de réparation', async () => {
    const u = await person(), id = await plan(u, 7, true), v = await two(u);
    await use(u, ident(v, 'Large fictif'));
    await u.post('/api/v1/life/helpers', { name: 'Proche Fictif', role: 'OTHER', phone: '+33 1 99 00 00 02' });
    const b = (await u.get(`${API}/breakdown?planId=${id}`)).body;
    expect(b.contacts.map((c: any) => [c.name, c.phone])).toEqual([['Atelier Fictif', '+33 1 99 00 00 01'], ['Proche Fictif', '+33 1 99 00 00 02']]);
    expect(b.card.map((l: any) => [l.key, l.on])).toEqual([['what', true], ['size', true], ['model', false], ['place', false], ['name', false]]);
    expect(b.card[1].text).toBe('Pour le transport : largeur 72 cm, longueur 110 cm, hauteur 95 cm, poids 140 kg.');
    expect(b.note).toContain('ne donne pas de consigne de réparation');
    const bare = (await (await person()).get(`${API}/breakdown`)).body;
    expect([bare.item, bare.plan, bare.contacts, bare.returns]).toEqual([null, null, [], []]);
  });
});

describe('F23 — confidentialité', () => {
  it('accord exigé, chiffré, isolé, exporté, effacé avec l’accord', async () => {
    const none = await newUser();
    expect((await none.post(`${API}/changes`, { version: 0, change: item('X') })).body.error.code).toBe('needs_consent_required');
    const u = await person(), other = await person(), id = await plan(u, 6), v = await two(u);
    const [row] = await prisma.$queryRaw<{ content: object }[]>`SELECT content FROM "EquipmentSet" ORDER BY "createdAt" DESC LIMIT 1`;
    expect(Object.keys(row.content)).toEqual(['enc']);
    expect((await look(other)).items).toEqual([]);
    expect((await other.get(`${API}/preview?id=${ident(v, 'Large fictif')}`)).status).toBe(404);
    expect((await other.get(`${API}/outings/${id}`)).status).toBe(404);
    expect((await other.get(`${API}/breakdown?planId=${id}`)).status).toBe(404);
    expect((await other.post(`${API}/changes`, { version: 0, change: { op: 'outing', planId: id, siteKm: 1 } })).status).toBe(404);
    expect((await u.get('/api/v1/me/export')).body.equipment.content.items).toHaveLength(2);
    expect((await u.del('/api/v1/me/consents/needs')).status).toBeLessThan(300);
    expect(await look(u)).toMatchObject({ version: 0, items: [], currentId: null });
  });
  it.runIf(process.env.FIXTURES === '1')('écrit la fixture de l’application', async () => {
    const u = await person(), empty = await look(u), id = await plan(u, 10), kept = await plan(u, 12, true), v = await two(u);
    const list = await use(u, ident(v, 'Léger fictif')), light = ident(v, 'Léger fictif'), large = ident(v, 'Large fictif');
    const preview = await ahead(u, large);
    await use(u, large);
    await ok(u, { op: 'charge', charge: { placeId: hall, label: 'Prise du vestiaire', available: 'yes', compatible: 'yes', source: 'guess' } });
    const outing = (await u.get(`${API}/outings/${id}`)).body, breakdown = (await u.get(`${API}/breakdown?planId=${id}`)).body;
    const ids: [string, string][] = [[light, 'light'], [large, 'large'], [id, 'p1'], [kept, 'p2'], [hall, 'x'], [outing.charge.points[0].id, 'c1'], [` ${TAG}`, '']];
    writeFileSync('../mobile/test/fixtures/equipment.json', ids.reduce((s, [a, b]) => s.replaceAll(a, b), JSON.stringify({ empty, list, preview, outing, breakdown }, null, 1)));
  });
});
