import { afterAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { newUser, type TestUser } from './helpers';

async function moderator() {
  const m = await newUser();
  await prisma.user.update({ where: { id: m.userId }, data: { role: 'MODERATOR' } });
  return m;
}
const placeId = async (u: TestUser, q: string) => (await u.get(`/api/v1/places?q=${q}`)).body.items[0].id as string;
const touched: string[] = [];
afterAll(async () => {
  // Les lieux de démo sont partagés entre fichiers de test : on remet les attributs modifiés en état.
  await prisma.contribution.deleteMany({ where: { placeId: { in: touched } } });
});

describe('Modération des contributions', () => {
  it('réservée aux modérateurs', async () => {
    const u = await newUser();
    expect((await u.get('/api/v1/moderation/contributions')).status).toBe(403);
  });

  it('une contribution n’est appliquée qu’après approbation, comme « déclarée »', async () => {
    const u = await newUser();
    const m = await moderator();
    const id = await placeId(u, 'Repaire');
    touched.push(id);
    const before = await prisma.accessibilityAttribute.findUnique({ where: { placeId_key: { placeId: id, key: 'PMR_SEATING' } } });
    const c = await u.post(`/api/v1/places/${id}/contributions`, { key: 'PMR_SEATING', value: 'yes' });
    expect(c.status).toBe(202);
    const pending = (await m.get('/api/v1/moderation/contributions')).body.items;
    expect(pending.some((x: any) => x.id === c.body.contribution.id)).toBe(true);
    expect(pending[0].userId).toBeUndefined();
    // Avant décision : rien n'a changé
    const mid = await prisma.accessibilityAttribute.findUnique({ where: { placeId_key: { placeId: id, key: 'PMR_SEATING' } } });
    expect(mid?.value ?? null).toBe(before?.value ?? null);

    const ok = await m.post(`/api/v1/moderation/contributions/${c.body.contribution.id}/decision`, { decision: 'approve', note: 'Photo fournie' });
    expect(ok.status).toBe(200);
    expect(ok.body).toMatchObject({ status: 'APPROVED', moderationNote: 'Photo fournie' });
    const after = await prisma.accessibilityAttribute.findUniqueOrThrow({ where: { placeId_key: { placeId: id, key: 'PMR_SEATING' } } });
    expect(after).toMatchObject({ value: 'yes', status: 'DECLARED', source: 'Communauté UNLIMITED (modérée)' });
    // Décision unique
    expect((await m.post(`/api/v1/moderation/contributions/${c.body.contribution.id}/decision`, { decision: 'reject' })).status).toBe(409);
    // Remise en état
    if (before) await prisma.accessibilityAttribute.update({ where: { id: after.id }, data: { value: before.value, status: before.status, source: before.source, verifiedAt: before.verifiedAt, collectedAt: before.collectedAt } });
    else await prisma.accessibilityAttribute.delete({ where: { id: after.id } });
  });

  it('rejet d’une contradiction : l’information vérifiée redevient fiable', async () => {
    const u = await newUser();
    const m = await moderator();
    const id = await placeId(u, 'Margot');
    touched.push(id);
    const c = await u.post(`/api/v1/places/${id}/contributions`, { key: 'ENTRANCE_STEP_FREE', value: 'no' });
    expect(c.body.outcome).toBe('pending_contested');
    expect((await prisma.accessibilityAttribute.findFirstOrThrow({ where: { placeId: id, key: 'ENTRANCE_STEP_FREE' } })).contested).toBe(true);
    const r = await m.post(`/api/v1/moderation/contributions/${c.body.contribution.id}/decision`, { decision: 'reject', note: 'Contredit par la visite' });
    expect(r.body.status).toBe('REJECTED');
    const attr = await prisma.accessibilityAttribute.findFirstOrThrow({ where: { placeId: id, key: 'ENTRANCE_STEP_FREE' } });
    expect(attr).toMatchObject({ value: 'yes', status: 'VERIFIED', contested: false });
  });

  it('décisions concurrentes : une seule passe', async () => {
    const u = await newUser();
    const m = await moderator();
    const id = await placeId(u, 'Lucioles');
    touched.push(id);
    const c = await u.post(`/api/v1/places/${id}/contributions`, { key: 'COMPANION_POLICY', value: 'Gratuit pour l’accompagnant' });
    const rs = await Promise.all(
      ['approve', 'reject', 'approve', 'reject'].map((decision) => m.post(`/api/v1/moderation/contributions/${c.body.contribution.id}/decision`, { decision })),
    );
    expect(rs.filter((r) => r.status === 200)).toHaveLength(1);
    expect(rs.filter((r) => r.status === 409)).toHaveLength(3);
    const winner = rs.find((r) => r.status === 200)!.body.status;
    if (winner === 'APPROVED') {
      const a = await prisma.accessibilityAttribute.findFirstOrThrow({ where: { placeId: id, key: 'COMPANION_POLICY' } });
      expect(a.status).toBe('DECLARED');
    }
  });

  it('un modérateur ne peut pas valider sa propre contribution', async () => {
    const m = await moderator();
    const id = await placeId(m, 'Repaire');
    touched.push(id);
    const c = await m.post(`/api/v1/places/${id}/contributions`, { key: 'ELEVATOR', value: 'yes' });
    expect((await m.post(`/api/v1/moderation/contributions/${c.body.contribution.id}/decision`, { decision: 'approve' })).status).toBe(403);
  });

  it('signalements : traités une seule fois, avec trace du modérateur', async () => {
    const u = await newUser();
    const m = await moderator();
    const id = await placeId(u, 'Repaire');
    const rep = await u.post(`/api/v1/places/${id}/reports`, { type: 'WORKS', description: 'Travaux devant l’entrée' });
    const r = await m.post(`/api/v1/moderation/reports/${rep.body.id}/decision`, { decision: 'resolve', note: 'Travaux terminés' });
    expect(r.body).toMatchObject({ status: 'RESOLVED', moderatorId: m.userId });
    expect((await m.post(`/api/v1/moderation/reports/${rep.body.id}/decision`, { decision: 'reject' })).status).toBe(409);
  });
});
