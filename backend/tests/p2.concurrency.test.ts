import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { newUser, withWheelchairProfile } from './helpers';

describe('Validation des plans : accès concurrents', () => {
  it('deux plans sur le même créneau validés en même temps : un seul passe', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const a = (await u.post('/api/v1/planner/plans', { intent: 'cinéma demain à 20h' })).body;
    const b = (await u.post('/api/v1/planner/plans', { intent: 'un restaurant demain à 20h' })).body;
    expect(a.content.window && b.content.window).toBeTruthy();
    for (let round = 0; round < 3; round++) {
      // remise à zéro entre les tours
      await prisma.calendarEvent.deleteMany({ where: { userId: u.userId } });
      await prisma.plan.updateMany({ where: { id: { in: [a.id, b.id] } }, data: { status: 'DRAFT' } });
      const rs = await Promise.all([a, b].map((p) => u.post(`/api/v1/planner/plans/${p.id}/confirm`, { acknowledgeWarnings: true })));
      const ok = rs.filter((r) => r.status === 200 && r.body.status === 'CONFIRMED');
      expect(ok).toHaveLength(1);
      expect(rs.filter((r) => r.status === 409)).toHaveLength(1);
      const outings = await prisma.calendarEvent.count({ where: { userId: u.userId, category: 'OUTING' } });
      expect(outings).toBe(1);
    }
  });

  it('validation et annulation simultanées : jamais d’événement orphelin', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    for (let i = 0; i < 4; i++) {
      const p = (await u.post('/api/v1/planner/plans', { intent: `cinéma dans ${i + 2} jours à 20h` })).body;
      await Promise.all([
        u.post(`/api/v1/planner/plans/${p.id}/confirm`, { acknowledgeWarnings: true }),
        u.post(`/api/v1/planner/plans/${p.id}/cancel`),
      ]);
      const plan = await prisma.plan.findUniqueOrThrow({ where: { id: p.id } });
      const events = await prisma.calendarEvent.count({ where: { planId: p.id } });
      if (plan.status === 'CANCELLED') expect(events).toBe(0);
      else expect([plan.status, events]).toEqual(['CONFIRMED', 3]);
    }
  });

  it('recalcul (alternative) et validation simultanés : le plan validé n’est pas réécrit', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const p = (await u.post('/api/v1/planner/plans', { intent: 'un bar demain soir' })).body;
    const alt = p.content.alternatives[0];
    if (!alt) return;
    const [c, r] = await Promise.all([
      u.post(`/api/v1/planner/plans/${p.id}/confirm`, { acknowledgeWarnings: true }),
      u.post(`/api/v1/planner/plans/${p.id}/replan`, { placeId: alt.placeId }),
    ]);
    const final = await prisma.plan.findUniqueOrThrow({ where: { id: p.id } });
    if (final.status === 'CONFIRMED') {
      const ev = await prisma.calendarEvent.findFirstOrThrow({ where: { planId: p.id, category: 'OUTING' } });
      // Le lieu du planning est celui du contenu final du plan
      expect(ev.location).toContain((final.content as any).place.name);
      expect([200, 409]).toContain(r.status);
    } else {
      expect(c.status).toBe(409);
    }
  });

  it('isolation : un autre compte ne peut ni lire, ni valider, ni cocher, ni annuler', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const p = (await u.post('/api/v1/planner/plans', { intent: 'cinéma demain à 20h' })).body;
    const other = await newUser();
    expect((await other.get(`/api/v1/planner/plans/${p.id}`)).status).toBe(404);
    expect((await other.post(`/api/v1/planner/plans/${p.id}/confirm`, { acknowledgeWarnings: true })).status).toBe(404);
    expect((await other.post(`/api/v1/planner/plans/${p.id}/cancel`)).status).toBe(404);
    expect((await other.put(`/api/v1/planner/plans/${p.id}/checklist/${p.checklist[0].id}`, { done: true })).status).toBe(404);
    expect((await other.get('/api/v1/planner/plans')).body.items).toHaveLength(0);
    expect((await u.get(`/api/v1/planner/plans/${p.id}`)).body.status).toBe('DRAFT');
  });
});
