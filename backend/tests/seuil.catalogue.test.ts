import { randomUUID } from 'node:crypto';
import { expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { newUser } from './helpers';

it('SEUIL : Nancy seule, même via les liens directs et les anciens plans', async () => {
  const u = await newUser();
  const marker = 'Seuil' + randomUUID().slice(0, 8);
  const strict = (path: string) => u.get('/api/v1' + path).set('X-Seuil-Catalogue', 'nancy-v1');
  const ids = [randomUUID(), randomUUID(), randomUUID()];
  const planId = randomUUID();
  try {
    for (const [i, id] of ids.entries()) {
      const city = i === 2 ? 'Lyon' : 'Nancy';
      const isDemo = i === 1;
      await prisma.place.create({ data: {
        id, name: marker + i, city, isDemo, address: 'Test', latitude: 48.6, longitude: 6.1, category: 'OTHER',
      } });
      await prisma.cultureEvent.create({ data: {
        id, source: 'test', sourceId: id, title: marker + i, city, isDemo, license: 'test',
        startDate: new Date(Date.now() + 86400000),
      } });
    }
    const [real, legacy] = await Promise.all([
      strict('/places?q=' + marker + '&dataset=all').expect(200),
      u.get('/api/v1/places?q=' + marker + '&dataset=all').expect(200),
    ]);
    expect(real.headers['x-seuil-catalogue']).toBe('nancy-v1');
    expect(real.body.items).toMatchObject([{ id: ids[0] }]);
    expect(legacy.body.items).toHaveLength(3);
    expect((await strict('/places?q=' + marker + '&dataset=demo').expect(200)).body.items).toEqual([]);
    for (const [i, id] of ids.entries()) {
      await strict('/places/' + id).expect(i === 0 ? 200 : 404);
      await strict('/events/' + id).expect(i === 0 ? 200 : 404);
    }
    await prisma.plan.create({ data: {
      id: planId, userId: u.userId, date: new Date(), title: marker, intent: marker,
      content: { steps: [{ place: { isDemo: true } }] },
    } });
    await strict('/planner/plans/' + planId).expect(404);
  } finally {
    await prisma.plan.deleteMany({ where: { id: planId } });
    await prisma.cultureEvent.deleteMany({ where: { id: { in: ids } } });
    await prisma.place.deleteMany({ where: { id: { in: ids } } });
  }
});
