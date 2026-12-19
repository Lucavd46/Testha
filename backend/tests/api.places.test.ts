import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { newUser, withWheelchairProfile } from './helpers';

describe('Lieux', () => {
  it('recherche filtrée par ville et catégorie, données de démo signalées', async () => {
    const u = await newUser();
    const r = await u.get('/api/v1/places?city=Paris&category=CONCERT_VENUE');
    expect(r.status).toBe(200);
    expect(r.body.items.length).toBe(3);
    expect(r.body.items.every((p: any) => p.isDemo === true && p.city === 'Paris')).toBe(true);
  });
  it('lieu sans aucune donnée → accessibilité inconnue, jamais accessible', async () => {
    const u = await newUser();
    const r = await u.get('/api/v1/places?q=Repaire');
    expect(r.body.items[0].accessLevel).toBe('unknown');
  });
  it('matchMyNeeds exclut les lieux contraires aux besoins, garde les inconnus', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const all = await u.get('/api/v1/places?city=Paris&category=CONCERT_VENUE');
    const filtered = await u.get('/api/v1/places?city=Paris&category=CONCERT_VENUE&matchMyNeeds=true');
    const names = filtered.body.items.map((p: any) => p.name);
    expect(names).not.toContain('Le Caveau des Étoiles');
    expect(names[0]).toBe('La Station Lumière'); // tout vérifié → premier
    expect(all.body.items.length).toBeGreaterThan(filtered.body.items.length);
  });
  it('recherche géographique par rayon', async () => {
    const u = await newUser();
    const r = await u.get('/api/v1/places?lat=48.8625&lng=2.3795&radiusKm=1');
    expect(r.body.items.length).toBeGreaterThan(0);
    expect(r.body.items.every((p: any) => p.distanceKm <= 1)).toBe(true);
  });
  it('fiche détaillée avec les 9 attributs et leurs statuts', async () => {
    const u = await newUser();
    const id = (await u.get('/api/v1/places?q=Comptoir%20Vert')).body.items[0].id;
    const r = await u.get(`/api/v1/places/${id}`);
    expect(r.status).toBe(200);
    expect(r.body.attributes).toHaveLength(9);
    const toilet = r.body.attributes.find((a: any) => a.key === 'ACCESSIBLE_TOILET');
    expect(toilet).toMatchObject({ status: 'UNKNOWN', value: null });
    const entrance = r.body.attributes.find((a: any) => a.key === 'ENTRANCE_STEP_FREE');
    expect(entrance.status).toBe('DECLARED');
  });
  it('404 sur un identifiant inconnu, 400 sur un identifiant invalide', async () => {
    const u = await newUser();
    expect((await u.get('/api/v1/places/00000000-0000-4000-8000-000000000000')).status).toBe(404);
    expect((await u.get('/api/v1/places/abc')).status).toBe(400);
  });
});

describe('Avis, signalements, contributions, favoris', () => {
  it('un avis par personne, modifiable et supprimable', async () => {
    const u = await newUser();
    const id = (await u.get('/api/v1/places?q=Margot')).body.items[0].id;
    expect((await u.put(`/api/v1/places/${id}/review`, { rating: 4, comment: 'Super accueil' })).status).toBe(200);
    expect((await u.put(`/api/v1/places/${id}/review`, { rating: 5, accessibilityRating: 5 })).status).toBe(200);
    let d = await u.get(`/api/v1/places/${id}`);
    expect(d.body.reviews.filter((r: any) => r.mine)).toHaveLength(1);
    expect(d.body.reviews.find((r: any) => r.mine).rating).toBe(5);
    expect((await u.put(`/api/v1/places/${id}/review`, { rating: 9 })).status).toBe(400);
    await u.del(`/api/v1/places/${id}/review`);
    d = await u.get(`/api/v1/places/${id}`);
    expect(d.body.reviews.filter((r: any) => r.mine)).toHaveLength(0);
  });
  it('signalement visible sur la fiche', async () => {
    const u = await newUser();
    const id = (await u.get('/api/v1/places?q=Bar%20%C3%A0%20Ondes')).body.items[0].id;
    const r = await u.post(`/api/v1/places/${id}/reports`, { type: 'ELEVATOR_OUT_OF_ORDER', description: 'Ascenseur en panne' });
    expect(r.status).toBe(201);
    const d = await u.get(`/api/v1/places/${id}`);
    expect(d.body.openReports.some((x: any) => x.type === 'ELEVATOR_OUT_OF_ORDER')).toBe(true);
  });
  it('contribution = déclarée ; une info vérifiée n’est jamais écrasée', async () => {
    const u = await newUser();
    const repaire = (await u.get('/api/v1/places?q=Repaire')).body.items[0].id;
    const c1 = await u.post(`/api/v1/places/${repaire}/contributions`, { key: 'ENTRANCE_STEP_FREE', value: 'yes' });
    expect(c1.status).toBe(201);
    expect(c1.body.attribute.status).toBe('DECLARED');
    const margot = (await u.get('/api/v1/places?q=Margot')).body.items[0].id;
    const c2 = await u.post(`/api/v1/places/${margot}/contributions`, { key: 'ENTRANCE_STEP_FREE', value: 'no' });
    expect(c2.status).toBe(202);
    // V2 : la donnée vérifiée n'est pas écrasée, mais une contradiction la fait passer « à revérifier ».
    expect(c2.body.outcome).toBe('contested');
    const stored = await prisma.accessibilityAttribute.findFirstOrThrow({ where: { placeId: margot, key: 'ENTRANCE_STEP_FREE' } });
    expect(stored).toMatchObject({ value: 'yes', status: 'VERIFIED', contested: true });
    const d = await u.get(`/api/v1/places/${margot}`);
    expect(d.body.attributes.find((a: any) => a.key === 'ENTRANCE_STEP_FREE')).toMatchObject({ status: 'UNKNOWN', contested: true });
    // Remise en état pour les autres tests (données de démo partagées)
    await prisma.accessibilityAttribute.update({ where: { id: stored.id }, data: { contested: false } });
    await prisma.report.deleteMany({ where: { placeId: margot, userId: u.userId } });
  });
  it('favoris : ajout idempotent, liste, retrait', async () => {
    const u = await newUser();
    const id = (await u.get('/api/v1/places?q=Lucioles')).body.items[0].id;
    expect((await u.put(`/api/v1/favorites/${id}`)).status).toBe(204);
    expect((await u.put(`/api/v1/favorites/${id}`)).status).toBe(204);
    expect((await u.get('/api/v1/favorites')).body.items).toHaveLength(1);
    expect((await u.get(`/api/v1/places/${id}`)).body.isFavorite).toBe(true);
    await u.del(`/api/v1/favorites/${id}`);
    expect((await u.get('/api/v1/favorites')).body.items).toHaveLength(0);
  });
});
