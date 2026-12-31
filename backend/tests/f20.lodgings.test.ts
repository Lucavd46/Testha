import { randomUUID } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { board, type Content, type Fact } from '../src/modules/lodgings/calc';
import { newUser, needsConsent, type TestUser } from './helpers';

/** F20 « Vérifier une chambre avant de la réserver ». Hôtel, chambres et mesures ENTIÈREMENT FICTIFS. */
const day = (n: number) => new Date(Date.now() + n * 864e5).toISOString().slice(0, 10);
let u: TestUser, other: TestUser, hotel: string;
beforeAll(async () => {
  [u, other] = [await newUser(), await newUser()];
  for (const x of [u, other]) await x.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { minDoorWidthCm: 80, maxStepCm: 2 } });
  hotel = (await prisma.place.create({ data: { name: 'Hôtel Fictif', category: 'HOTEL', address: '1 rue Fictive', city: 'Lyonfictif', latitude: 45.7, longitude: 4.8, phone: '+33 4 00 00 00 00', isDemo: true, origin: 'DEMO', attributes: { create: [{ key: 'ELEVATOR', value: 'yes', status: 'VERIFIED', verifiedAt: new Date() }, { key: 'DOOR_WIDTH_CM', value: '90', status: 'DECLARED', collectedAt: new Date() }, { key: 'ENTRANCE_STEP_FREE', value: 'yes', status: 'VERIFIED', verifiedAt: new Date() }] } } })).id;
});
afterAll(async () => { await prisma.place.delete({ where: { id: hotel } }); });

const start = async (o: object = {}, who = u) => (await who.post('/api/v1/lodgings', { clientId: randomUUID(), name: 'Hôtel Fictif', placeId: hotel, ...o })).body;
const send = (l: any, change: object, who = u) => who.post(`/api/v1/lodgings/${l.id}/changes`, { version: l.version, change });
async function ok(l: any, change: object, who = u) {
  const r = await send(l, change, who);
  expect(r.status, JSON.stringify(r.body)).toBe(200);
  return r.body;
}
const room = (l: any, name: string) => l.rooms.find((r: any) => r.label === name);
const cell = (l: any, key: string, name?: string) => l.rows.find((r: any) => r.key === key).cells[name ? room(l, name).id : 'building'];
const fact = (l: any, key: string, value: unknown, name: string | null, o: object = {}) => ok(l, { op: 'addFact', fact: { key, value, roomId: name && room(l, name).id, source: 'phone', ...o } });
async function two() {
  let l = await start();
  l = await ok(l, { op: 'addRoom', label: '12' });
  l = await ok(l, { op: 'addRoom', label: '14' });
  return l;
}

describe('F20 — recette', () => {
  it('deux chambres, un ascenseur : changer de chambre rouvre la salle d’eau, pas l’ascenseur', async () => {
    let l = await two();
    expect(cell(l, 'lift')).toMatchObject({ state: 'ok', text: 'Oui' });
    // Une entrée sans marche ne prouve pas que tout le chemin l'est.
    expect(cell(l, 'street_path').state).toBe('unknown');
    l = await fact(l, 'bath_width', { value: 82, unit: 'cm' }, '12', { by: 'Accueil, Claire' });
    expect(cell(l, 'bath_width', '12')).toMatchObject({ state: 'ok', text: '82 cm' });
    expect(cell(l, 'bath_width', '14')).toMatchObject({ state: 'unknown', text: 'Inconnu' });
    expect(l.facts.find((f: any) => f.key === 'bath_width')).toMatchObject({ sourceText: 'Hôtel, par téléphone', by: 'Accueil, Claire', roomId: room(l, '12').id });

    l = await ok(l, { op: 'choose', roomId: room(l, '12').id });
    expect(l.review).toBe('to_do');
    l = await ok(l, { op: 'review' });
    expect(l.review).toBe('done');
    l = await ok(l, { op: 'choose', roomId: room(l, '14').id });
    expect(l.review).toBe('to_do');
    expect(cell(l, 'lift').state).toBe('ok');
    expect(room(l, '14').toAsk).toContain('Largeur de porte de la salle d’eau');
    expect(room(l, '14').toAsk).not.toContain('Ascenseur utilisable');
    expect(l.questions.find((q: any) => q.key === 'lift')).toBeUndefined();
    expect(l.message).toContain('Chambre 14 : quelle est la largeur de passage de la porte de la salle d’eau');
    // La mesure de l'ancienne chambre n'est ni perdue ni déplacée.
    expect(cell(l, 'bath_width', '12').text).toBe('82 cm');
  });
  it('centimètres, millimètres, unité invraisemblable et marge personnelle', async () => {
    let l = await two();
    l = await fact(l, 'bath_width', { value: 825, unit: 'mm' }, '12');
    expect(cell(l, 'bath_width', '12')).toMatchObject({ state: 'ok', text: '825 mm (82,5 cm)' });
    const wrong = await send(l, { op: 'addFact', fact: { key: 'bath_width', value: { value: 825, unit: 'cm' }, roomId: room(l, '12').id, source: 'phone' } });
    expect([wrong.status, wrong.body.error.code, wrong.body.error.message]).toEqual([422, 'check_unit', '825 cm : cette mesure semble impossible. Est-ce 825 mm ?']);
    expect((await send(l, { op: 'addFact', fact: { key: 'bath_width', value: { value: 82, unit: 'mm' }, roomId: room(l, '12').id, source: 'phone' } })).body.error.message).toContain('Est-ce 82 cm ?');
    l = await ok(l, { op: 'margin', value: { value: 30, unit: 'mm' } });
    expect(l.rows.find((r: any) => r.key === 'bath_width').wantText).toBe('Au moins 80 cm, plus 3 cm de marge');
    expect(cell(l, 'bath_width', '12')).toMatchObject({ state: 'tight', why: 'Passe avec 2,5 cm, moins que votre marge.' });
    l = await ok(l, { op: 'criterion', key: 'bath_width', want: { value: 83, unit: 'cm' } });
    expect(cell(l, 'bath_width', '12')).toMatchObject({ state: 'no', why: 'Il manque 0,5 cm.' });
    l = await ok(l, { op: 'criterion', key: 'bath_width', ignored: true });
    expect(room(l, '12').problems).toEqual([]);
    expect(l.rows.find((r: any) => r.key === 'bath_width').ignored).toBe(true);
    // Le repère du profil, lui, n'a pas changé.
    expect((await u.get('/api/v1/me/profile')).body.sensitive.minDoorWidthCm).toBe(80);
  });
  it('mesures contradictoires : ni tranchées ni effacées ; la personne en écarte une', async () => {
    let l = await two();
    l = await fact(l, 'door_width', { value: 85, unit: 'cm' }, '12');
    l = await ok(l, { op: 'choose', roomId: room(l, '12').id });
    l = await ok(l, { op: 'review' });
    l = await fact(l, 'door_width', { value: 78, unit: 'cm' }, '12', { source: 'review' });
    expect(cell(l, 'door_width', '12')).toMatchObject({ state: 'opposed', text: '85 cm ou 78 cm' });
    expect(l.review).toBe('to_do');
    expect(room(l, '12').toAsk).toContain('Passage utile de la porte');
    const wrong = l.facts.find((f: any) => f.value === 780);
    l = await ok(l, { op: 'aside', factId: wrong.id, aside: true });
    expect(cell(l, 'door_width', '12')).toMatchObject({ state: 'ok', text: '85 cm' });
    expect(l.facts.find((f: any) => f.id === wrong.id).aside).toBe(true);
    expect(l.review).toBe('done');
  });
  it('photo : aucune mesure, et un oui reste à confirmer ; ancien : à redemander ; futur : refusé', async () => {
    let l = await two();
    const f = { roomId: room(l, '12').id, source: 'photo' };
    expect((await send(l, { op: 'addFact', fact: { key: 'door_width', value: { value: 85, unit: 'cm' }, ...f } })).body.error.code).toBe('photo_measure');
    l = await fact(l, 'shower', 'yes', '12', { source: 'photo' });
    expect(cell(l, 'shower', '12').state).toBe('photo');
    l = await fact(l, 'turning', { value: 150, unit: 'cm' }, '12', { on: day(-200) });
    expect(cell(l, 'turning', '12').state).toBe('old');
    l = await fact(l, 'turning', { value: 150, unit: 'cm' }, '12');
    expect(cell(l, 'turning', '12')).toMatchObject({ state: 'noted', why: 'Pas de repère choisi : à vous de juger.' });
    expect((await send(l, { op: 'addFact', fact: { key: 'shower', value: 'yes', roomId: f.roomId, source: 'phone', on: day(2) } })).body.error.code).toBe('future_fact');
  });
  it('côté du lit, critère ajouté, numéro corrigé, portée respectée', async () => {
    let l = await two();
    l = await ok(l, { op: 'criterion', key: 'bed_side', want: 'left' });
    l = await fact(l, 'bed_side', 'right', '12');
    l = await fact(l, 'bed_side', 'both', '14');
    expect([cell(l, 'bed_side', '12').state, cell(l, 'bed_side', '14').state]).toEqual(['no', 'ok']);
    l = await ok(l, { op: 'addCriterion', label: 'Lit réglable en hauteur', scope: 'room', kind: 'yes' });
    const own = l.rows.find((r: any) => r.custom);
    l = await ok(l, { op: 'addFact', fact: { key: own.key, value: 'no', roomId: room(l, '12').id, source: 'email' } });
    expect(room(l, '12').problems).toEqual(['Côté libre du lit', 'Lit réglable en hauteur']);
    l = await ok(l, { op: 'fixRoom', roomId: room(l, '12').id, label: '12 bis' });
    expect(room(l, '12 bis').problems).toHaveLength(2);
    expect((await send(l, { op: 'addRoom', label: '14' })).body.error.code).toBe('room_exists');
    expect((await send(l, { op: 'addFact', fact: { key: 'lift', value: 'yes', roomId: room(l, '14').id, source: 'phone' } })).body.error.code).toBe('bad_scope');
    expect((await send(l, { op: 'addFact', fact: { key: 'lift', value: 'left', source: 'phone' } })).body.error.code).toBe('bad_value');
    l = await ok(l, { op: 'removeRoom', roomId: room(l, '12 bis').id });
    expect(l.facts.filter((f: any) => f.key === 'bed_side')).toHaveLength(1);
  });
  it('une panne notée par la personne contredit la fiche Explorer sans la modifier', async () => {
    let l = await two();
    l = await fact(l, 'lift', 'no', null);
    expect(cell(l, 'lift').state).toBe('opposed');
    expect((await send(l, { op: 'aside', factId: 'place:ELEVATOR', aside: true })).status).toBe(400);
    expect(await prisma.accessibilityAttribute.count({ where: { placeId: hotel, contested: true } })).toBe(0);
  });
  it('questions : neutres, l’immeuble une seule fois, sans repère personnel', async () => {
    const l = await two();
    expect(l.message.match(/ascenseur, en cm/g)).toHaveLength(2);
    expect(l.message.match(/rue à la réception/g)).toHaveLength(1);
    expect(l.message.match(/Chambre 12 : /g)).toHaveLength(10);
    expect(l.message).not.toMatch(/fauteuil|handicap|80 cm|transfert/i);
    expect(l.contact.phone).toBe('+33 4 00 00 00 00');
  });
});

describe('F20 — voyage, confidentialité', () => {
  it('dossier de voyage : résumé de la chambre ; retirer la nuit garde la fiche ; absent du résumé partagé', async () => {
    let t = (await u.post('/api/v1/trips', { clientId: randomUUID(), title: 'Séjour fictif', startsOn: '2027-01-15', endsOn: '2027-01-17' })).body;
    t = (await u.post(`/api/v1/trips/${t.id}/changes`, { version: 1, apply: true, acknowledge: true, change: { op: 'add', item: { kind: 'stay', title: 'Hôtel Fictif', date: '2027-01-15', endDate: '2027-01-17' } } })).body.trip;
    const itemId = t.items[0].id;
    expect((await u.post('/api/v1/lodgings', { clientId: randomUUID(), name: 'x', tripId: t.id, itemId: randomUUID() })).body.error.code).toBe('no_stay');
    let l = await start({ tripId: t.id, itemId });
    l = await ok(l, { op: 'addRoom', label: '12' });
    l = await ok(l, { op: 'choose', roomId: room(l, '12').id });
    const d = (await u.get(`/api/v1/trips/${t.id}/dossier`)).body;
    expect(d.rooms[0]).toMatchObject({ itemId, chosen: '12', review: 'to_do' });
    expect(d.rooms[0].lines.find((x: any) => x.label === 'Ascenseur utilisable')).toMatchObject({ state: 'ok', text: 'Oui' });
    expect((await u.get(`/api/v1/trips/${t.id}/summary?assist=1&contact=1&address=1`)).body.text).not.toMatch(/Ascenseur|chambre 12/i);
    await u.post(`/api/v1/trips/${t.id}/changes`, { version: t.version, apply: true, change: { op: 'remove', id: itemId } });
    expect((await u.get(`/api/v1/lodgings/${l.id}`)).body).toMatchObject({ tripId: null, itemId: null });
  });
  it('chiffré, isolé entre comptes, exporté, effacé avec l’accord ; version dépassée refusée', async () => {
    const l = await start({}, other);
    expect((await send(l, { op: 'rename', name: 'Volé' })).status).toBe(404);
    expect((await u.get(`/api/v1/lodgings/${l.id}`)).status).toBe(404);
    expect((await u.del(`/api/v1/lodgings/${l.id}`)).status).toBe(404);
    const [raw] = await prisma.$queryRaw<{ name: string; content: object }[]>`SELECT name, content FROM "Lodging" WHERE id = ${l.id}`;
    expect(raw.name.startsWith('v1.')).toBe(true);
    expect(Object.keys(raw.content)).toEqual(['enc']);
    await ok(l, { op: 'addRoom', label: '3' }, other);
    expect((await send(l, { op: 'addRoom', label: '4' }, other)).body.error.code).toBe('lodging_changed');
    expect((await other.get('/api/v1/me/export')).body.lodgings[0].content.rooms[0].label).toBe('3');
    await other.del('/api/v1/me/consents/needs');
    expect((await other.get('/api/v1/lodgings')).body.items).toEqual([]);
    expect((await other.post('/api/v1/lodgings', { clientId: randomUUID(), name: 'x' })).body.error.code).toBe('needs_consent_required');
  });
  it('mesures voisines : la moins favorable compte', () => {
    const f = (value: number, o: Partial<Fact> = {}): Fact => ({ id: randomUUID(), key: 'door_width', roomId: 'r', value, given: null, source: 'phone', by: null, note: null, on: '2027-01-10', aside: false, ...o });
    const c: Content = { rooms: [{ id: 'r', label: '1' }], chosenId: null, reviewed: null, marginMm: 0, settings: { door_width: { ignored: false, want: 800 } }, custom: [], facts: [f(830), f(820)] };
    const at = (facts: Fact[]) => board({ ...c, facts }, [], '2027-01-12', () => 2).rows.find((r) => r.key === 'door_width')!.cells.r;
    expect(at([f(830), f(820)])).toMatchObject({ state: 'ok', text: '82 cm' });
    expect(at([f(805), f(795)]).state).toBe('opposed');
  });
  it.runIf(process.env.FIXTURES === '1')('écrit la fixture de l’application', async () => {
    const empty = await start();
    let l = await two();
    l = await ok(l, { op: 'margin', value: { value: 3, unit: 'cm' } });
    l = await fact(l, 'bath_width', { value: 82, unit: 'cm' }, '12', { by: 'Accueil fictif' });
    l = await fact(l, 'door_width', { value: 850, unit: 'mm' }, '12', { source: 'measured' });
    l = await fact(l, 'door_width', { value: 78, unit: 'cm' }, '14', { source: 'website' });
    l = await fact(l, 'shower', 'yes', '14', { source: 'photo' });
    l = await fact(l, 'bath_sill', { value: 1, unit: 'cm' }, '12');
    l = await fact(l, 'bath_sill', { value: 4, unit: 'cm' }, '12', { source: 'review' });
    const compare = l;
    l = await ok(l, { op: 'choose', roomId: room(l, '12').id });
    const chosen = await ok(l, { op: 'review' });
    const swapped = await ok(chosen, { op: 'choose', roomId: room(l, '14').id });
    const out = JSON.stringify({ empty, compare, chosen, swapped, list: (await u.get(`/api/v1/lodgings?placeId=${hotel}`)).body.items.slice(0, 1) }, null, 1);
    writeFileSync('../mobile/test/fixtures/lodgings.json', [[l.id, 'l'], [hotel, 'x'], [room(l, '12').id, 'r12'], [room(l, '14').id, 'r14']].reduce((s, [a, b]) => s.replaceAll(a, b), out));
  });
});
