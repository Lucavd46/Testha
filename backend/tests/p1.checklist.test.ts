import { describe, expect, it } from 'vitest';
import { newUser, withWheelchairProfile } from './helpers';

describe('Checklist persistante du plan', () => {
  it('lignes dérivées du plan, cochage persistant, concurrent et isolé', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'cinéma demain à 20h' })).body;
    expect(plan.checklist.length).toBeGreaterThan(3);
    expect(plan.checklist.every((i: any) => i.done === false)).toBe(true);
    const [a, b, c] = plan.checklist;
    // Trois cases cochées en même temps : aucune perdue
    await Promise.all([a, b, c].map((i: any) => u.put(`/api/v1/planner/plans/${plan.id}/checklist/${i.id}`, { done: true })));
    const after = (await u.get(`/api/v1/planner/plans/${plan.id}`)).body;
    expect(after.checklist.filter((i: any) => i.done).map((i: any) => i.id).sort()).toEqual([a.id, b.id, c.id].sort());
    // Décocher
    const un = await u.put(`/api/v1/planner/plans/${plan.id}/checklist/${a.id}`, { done: false });
    expect(un.body.checklist.find((i: any) => i.id === a.id).done).toBe(false);
    // Ligne inconnue, autre utilisateur
    expect((await u.put(`/api/v1/planner/plans/${plan.id}/checklist/000000000000`, { done: true })).status).toBe(404);
    const other = await newUser();
    expect((await other.put(`/api/v1/planner/plans/${plan.id}/checklist/${b.id}`, { done: false })).status).toBe(404);
  });
  it('les cases cochées survivent à un recalcul (même ligne = même identifiant)', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'un bar demain soir' })).body;
    const prep = plan.checklist.find((i: any) => i.kind === 'prepare' && /Téléphone chargé/.test(i.label));
    await u.put(`/api/v1/planner/plans/${plan.id}/checklist/${prep.id}`, { done: true });
    const alt = plan.content.alternatives[0];
    if (!alt) return;
    const r = await u.post(`/api/v1/planner/plans/${plan.id}/replan`, { placeId: alt.placeId });
    expect(r.body.checklist.find((i: any) => i.id === prep.id).done).toBe(true);
  });
});
