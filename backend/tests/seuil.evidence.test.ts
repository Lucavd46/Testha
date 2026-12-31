import { randomUUID } from 'node:crypto';
import { expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { newUser } from './helpers';
import { evidenceIssue, confirmationExpiry, type Attr } from '../src/modules/places/accessibility';

const now = new Date('2026-12-30T12:00:00Z');
const sample: Attr = { key: 'ELEVATOR', status: 'VERIFIED', source: 'Test', value: 'yes', verifiedAt: now };

it('durées distinctes, date future, source vide et fermeture', () => {
  const cutoff = new Date(now.getTime() + 7 * 86400000);
  expect(evidenceIssue(sample, cutoff, [])).toBeTruthy();
  expect(evidenceIssue({ ...sample, key: 'DOOR_WIDTH_CM', value: '90' }, cutoff, [])).toBeNull();
  expect(evidenceIssue({ ...sample, verifiedAt: cutoff }, now, [])).toBeTruthy();
  expect(evidenceIssue({ ...sample, source: '  ' }, now, [])).toBeTruthy();
  expect(evidenceIssue(sample, now, ['CLOSED'])).toBeTruthy();
});

it('deux avis distincts et concordants, sans prolonger la preuve', () => {
  const attr: Attr = { ...sample, status: 'DECLARED', collectedAt: now, verifiedAt: null };
  const s = { userId: 'a', createdAt: new Date(now.getTime() - 86400000), key: sample.key, value: 'yes' };
  const other = { ...s, userId: 'b' };
  expect(confirmationExpiry(attr, [s, s], now)).toBeNull();
  expect(confirmationExpiry(attr, [s, other], now)?.getTime()).toBe(now.getTime() + 6 * 86400000);
  expect(confirmationExpiry(attr, [s, other, { ...s, value: 'no' }], now)).toBeNull();
});

it('une preuve périmée ou incomplète ne valide ni la fiche ni la liste', async () => {
  const u = await newUser();
  const id = randomUUID();
  const name = 'Proof' + id.slice(0, 8);
  const api = (suffix: string) => u.get('/api/v1/places' + suffix).set('X-Seuil-Catalogue', 'nancy-v1');
  const fresh = new Date(Date.now() - 10000);
  const old = new Date(Date.now() - 8 * 86400000);
  try {
    await prisma.place.create({ data: {
      id, name, address: 'Test', category: 'OTHER', city: 'Nancy', latitude: 48.6, longitude: 6.1,
      attributes: { create: [
        { ...sample, verifiedAt: old },
        { ...sample, key: 'ENTRANCE_STEP_FREE', verifiedAt: fresh, source: null },
        { ...sample, key: 'ACCESSIBLE_TOILET', verifiedAt: fresh },
      ] },
    } });
    const detail = await api('/' + id).expect(200);
    expect(detail.body.attributes).toEqual(expect.arrayContaining([
      expect.objectContaining({ key: 'ELEVATOR', confidence: 'UNKNOWN', value: null, stale: true }),
      expect.objectContaining({ key: 'ENTRANCE_STEP_FREE', confidence: 'UNKNOWN', value: null }),
      expect.objectContaining({ key: 'ACCESSIBLE_TOILET', confidence: 'VERIFIED', observedAt: fresh.toISOString() }),
    ]));
    expect((await api('?q=' + name).expect(200)).body.items).toMatchObject([{ id, accessLevel: 'unknown' }]);
  } finally {
    await prisma.place.deleteMany({ where: { id } });
  }
});
