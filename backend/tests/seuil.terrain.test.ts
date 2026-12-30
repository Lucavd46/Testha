import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, expect, it } from 'vitest';
import { importTerrain } from '../src/importers/terrain';
import { prisma } from '../src/lib/prisma';
import { newUser } from './helpers';

// Lieu fictif : aucun relevé réel ici.
const id = randomUUID();
const now = new Date();
const today = now.toISOString().slice(0, 10);
const day = (n: number) => new Date(now.getTime() - n * 86_400_000).toISOString().slice(0, 10);
const row = (extra: object = {}) => ({ ref: `test:${id}`, name: 'Salle Fictive', observedOn: day(2), by: 'T', values: { ENTRANCE_STEP_FREE: 'yes', ACCESSIBLE_TOILET: 'no' }, ...extra });
const attrs = async () => Object.fromEntries((await prisma.accessibilityAttribute.findMany({ where: { placeId: id } })).map((a) => [a.key, a]));

beforeAll(async () => {
  await prisma.place.create({ data: { id, name: 'Salle Fictive', address: '1 rue du Test', category: 'CONCERT_VENUE', city: 'Nancy', latitude: 48.69, longitude: 6.18, sourceName: 'test', externalId: id, attributes: { create: [{ key: 'ENTRANCE_STEP_FREE', value: 'no', status: 'DECLARED', source: 'Acceslibre', contested: true }] } } });
});
afterAll(async () => { await prisma.place.deleteMany({ where: { id } }); });

it('aperçu : rien n’est écrit', async () => {
  expect(await importTerrain([row()], { preview: true })).toMatchObject({ written: 2, preview: true });
  expect((await attrs()).ENTRANCE_STEP_FREE).toMatchObject({ value: 'no', status: 'DECLARED' });
});

it.each([
  ['date future', row({ observedOn: day(-3) }), /date future/],
  ['date impossible', row({ observedOn: '2026-02-31' }), /date impossible/],
  ['sans personne', row({ by: ' ' }), /./],
  ['valeur inventée', row({ values: { ACCESSIBLE_TOILET: 'je crois' } }), /Valeur non reconnue/],
  ['largeur imprécise', row({ values: { DOOR_WIDTH_CM: 'large' } }), /Largeur imprécise/],
  ['contradiction', row({ values: { ENTRANCE_STEP_FREE: 'yes', STEPS_COUNT: '2' } }), /contredisent/],
  ['lieu inconnu', row({ ref: 'test:absent' }), /introuvable/],
])('%s : tout est refusé', async (_n, bad, message) => {
  await expect(importTerrain([row(), bad])).rejects.toThrow(message);
  expect((await attrs()).ACCESSIBLE_TOILET).toBeUndefined();
});

it('un relevé daté devient vérifié, visible, tracé ; un plus ancien ne le remplace pas', async () => {
  expect(await importTerrain([row()])).toMatchObject({ written: 2 });
  expect(await importTerrain([row()])).toMatchObject({ written: 0, unchanged: 2 });
  expect(await importTerrain([row({ observedOn: day(9), values: { ENTRANCE_STEP_FREE: 'no' } })])).toMatchObject({ written: 0, older: 1 });
  expect(await prisma.attributeChange.count({ where: { placeId: id, cause: 'terrain' } })).toBe(2);
  const u = await newUser();
  const r = await u.get(`/api/v1/places/${id}`).set('X-Seuil-Catalogue', 'nancy-v1').expect(200);
  expect(r.body.attributes).toEqual(expect.arrayContaining([
    expect.objectContaining({ key: 'ENTRANCE_STEP_FREE', value: 'yes', confidence: 'VERIFIED', source: 'Relevé SEUIL sur place' }),
    expect.objectContaining({ key: 'ACCESSIBLE_TOILET', value: 'no', confidence: 'VERIFIED' }),
  ]));
  // Relevé du jour même : accepté, jamais daté dans le futur.
  expect(await importTerrain([row({ observedOn: today, values: { DOOR_WIDTH_CM: '90' } })])).toMatchObject({ written: 1 });
  expect((await attrs()).DOOR_WIDTH_CM!.verifiedAt!.getTime()).toBeLessThanOrEqual(Date.now());
});
