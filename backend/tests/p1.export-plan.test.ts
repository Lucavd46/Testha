import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { newUser, withWheelchairProfile } from './helpers';

describe('Export RGPD complet', () => {
  it('inclut contributions, sessions et usage IA, sans aucun jeton', async () => {
    const u = await newUser();
    const id = (await u.get('/api/v1/places?q=Repaire')).body.items[0].id;
    await u.post(`/api/v1/places/${id}/contributions`, { key: 'PMR_PARKING', value: 'yes' });
    const r = await u.get('/api/v1/me/export');
    expect(r.status).toBe(200);
    expect(r.body.contributions).toHaveLength(1);
    expect(r.body.sessions.length).toBeGreaterThanOrEqual(1);
    expect(Array.isArray(r.body.aiUsage)).toBe(true);
    const raw = JSON.stringify(r.body);
    expect(raw).not.toContain('tokenHash');
    expect(raw).not.toContain(u.refreshToken);
    expect(raw).not.toContain('passwordHash');
    await prisma.contribution.deleteMany({ where: { userId: u.userId } });
  });
});

describe('Validation d’un plan dont l’horaire est passé', () => {
  it('refusée (409 plan_expired), rien n’est ajouté', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'cinéma demain à 20h' })).body;
    const c = plan.content;
    const past = new Date(Date.now() - 3600_000).toISOString();
    await prisma.plan.update({ where: { id: plan.id }, data: { content: { ...c, window: { ...c.window, start: past } } } });
    const r = await u.post(`/api/v1/planner/plans/${plan.id}/confirm`, { acknowledgeWarnings: true });
    expect(r.status).toBe(409);
    expect(r.body.error.code).toBe('plan_expired');
    expect(await prisma.calendarEvent.count({ where: { planId: plan.id } })).toBe(0);
  });
});
