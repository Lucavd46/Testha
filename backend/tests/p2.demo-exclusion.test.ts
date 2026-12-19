import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { config } from '../src/config';
import { prisma } from '../src/lib/prisma';
import { newUser, withWheelchairProfile } from './helpers';

/** Production simulée : SHOW_DEMO_DATA=false. Aucun endpoint ne doit exposer un lieu fictif. */
describe('Exclusion des données fictives (configuration de production)', () => {
  const previous = config.SHOW_DEMO_DATA;
  let demoId = '';
  beforeAll(async () => {
    demoId = (await prisma.place.findFirstOrThrow({ where: { isDemo: true } })).id;
    (config as { SHOW_DEMO_DATA: boolean }).SHOW_DEMO_DATA = false;
  });
  afterAll(() => {
    (config as { SHOW_DEMO_DATA: boolean }).SHOW_DEMO_DATA = previous;
  });

  it('recherche, détail, favoris, avis, signalements, contributions', async () => {
    const u = await newUser();
    for (const q of ['', '?dataset=demo', '?dataset=all', '?includeDemo=true', '?city=Paris']) {
      const r = await u.get(`/api/v1/places${q}`);
      expect(r.status).toBe(200);
      expect(r.body.items.every((p: any) => p.isDemo === false)).toBe(true);
    }
    expect((await u.get(`/api/v1/places/${demoId}`)).status).toBe(404);
    expect((await u.put(`/api/v1/favorites/${demoId}`)).status).toBe(404);
    expect((await u.put(`/api/v1/places/${demoId}/review`, { rating: 5 })).status).toBe(404);
    expect((await u.post(`/api/v1/places/${demoId}/reports`, { type: 'OTHER', description: 'x' })).status).toBe(404);
    expect((await u.post(`/api/v1/places/${demoId}/contributions`, { key: 'ENTRANCE_STEP_FREE', value: 'yes' })).status).toBe(404);
    // Favori fictif créé avant le passage en production : n'apparaît plus
    await prisma.favorite.create({ data: { userId: u.userId, placeId: demoId } });
    expect((await u.get('/api/v1/favorites')).body.items).toHaveLength(0);
  });

  it('accueil, plan et assistant ne proposent aucun lieu fictif', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const home = (await u.get('/api/v1/home')).body;
    expect(home.recommended.every((p: any) => p.isDemo === false)).toBe(true);
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'un concert samedi prochain soir à Paris' })).body;
    expect(plan.content.place?.isDemo ?? false).toBe(false);
    expect((plan.content.alternatives ?? []).every((a: any) => a.isDemo === false)).toBe(true);
    const chat = (await u.post('/api/v1/assistant/messages', { message: 'Trouve-moi un restaurant accessible' })).body;
    expect(JSON.stringify(chat)).not.toMatch(/"isDemo":true/);
  });
});
