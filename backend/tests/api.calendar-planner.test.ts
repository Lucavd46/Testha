import { describe, expect, it } from 'vitest';
import { consentingUser as newUser, withWheelchairProfile, needsConsent } from './helpers';

const nextWeekday = (day: number) => {
  const d = new Date();
  d.setHours(0, 0, 0, 0);
  d.setDate(d.getDate() + (((day - d.getDay() + 7) % 7) || 7));
  return d;
};
const nextSaturday = () => nextWeekday(6);
const on = (base: Date, h: number, m = 0) => {
  const d = new Date(base);
  d.setHours(h, m, 0, 0);
  return d.toISOString();
};

describe('Planning', () => {
  it('CRUD, validation et soins non déplaçables par défaut', async () => {
    const u = await newUser();
    const bad = await u.post('/api/v1/calendar', { title: 'X', category: 'WORK', startAt: '2027-01-04T10:00:00Z', endAt: '2027-01-04T09:00:00Z' });
    expect(bad.status).toBe(400);
    const care = await u.post('/api/v1/calendar', { title: 'Infirmière', category: 'CARE', startAt: '2027-01-04T09:00:00Z', endAt: '2027-01-04T09:30:00Z' });
    expect(care.status).toBe(201);
    expect(care.body.isFixed).toBe(true);
    const move = await u.post(`/api/v1/calendar/${care.body.id}/apply-slot`, { startAt: '2027-01-04T11:00:00Z', endAt: '2027-01-04T11:30:00Z' });
    expect(move.status).toBe(409);
    const edited = await u.patch(`/api/v1/calendar/${care.body.id}`, { title: 'Infirmière (domicile)' });
    expect(edited.body.title).toBe('Infirmière (domicile)');
    expect((await u.del(`/api/v1/calendar/${care.body.id}`)).status).toBe(204);
    expect((await u.del(`/api/v1/calendar/${care.body.id}`)).status).toBe(404);
  });
  it('détecte les conflits, y compris avec les routines du profil', async () => {
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { routines: [{ label: 'Aide humaine', startTime: '08:00', endTime: '09:00', days: [1] }] } });
    // Lundi prochain : un créneau n'est proposé que dans le futur.
    const monday = nextWeekday(1);
    const day = `/api/v1/calendar?from=${on(monday, 1)}&to=${on(monday, 23, 59)}`;
    await u.post('/api/v1/calendar', { title: 'Cours', category: 'STUDY', startAt: on(monday, 8, 30), endAt: on(monday, 10) });
    const r = await u.get(day);
    expect(r.status).toBe(200);
    expect(r.body.routines).toHaveLength(1);
    expect(r.body.conflicts).toHaveLength(1);
    expect(r.body.conflicts[0].proposedSlot.eventId).toBe(r.body.events[0].id);
    // Appliquer la proposition résout le conflit
    const p = r.body.conflicts[0].proposedSlot;
    expect((await u.post(`/api/v1/calendar/${p.eventId}/apply-slot`, { startAt: p.startAt, endAt: p.endAt })).status).toBe(200);
    const after = await u.get(day);
    expect(after.body.conflicts).toHaveLength(0);
  });
  it('ne voit pas les événements des autres', async () => {
    const a = await newUser();
    const b = await newUser();
    const e = await a.post('/api/v1/calendar', { title: 'Privé', category: 'PERSONAL', startAt: '2027-01-04T09:00:00Z', endAt: '2027-01-04T10:00:00Z' });
    expect((await b.patch(`/api/v1/calendar/${e.body.id}`, { title: 'Hack' })).status).toBe(404);
    expect((await b.del(`/api/v1/calendar/${e.body.id}`)).status).toBe(404);
  });
});

describe('Freedom Planner', () => {
  it('transforme une envie en plan en 8 étapes, avec le lieu le plus adapté', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const r = await u.post('/api/v1/planner/plans', { intent: 'Je veux aller à un concert samedi prochain soir avec mes amis' });
    expect(r.status).toBe(201);
    const c = r.body.content;
    expect(c.steps.map((s: any) => s.id)).toEqual(['accessibility', 'tickets', 'transport', 'timing', 'routines', 'preparation', 'alternatives', 'schedule']);
    expect(c.place.name).toBe('La Station Lumière');
    expect(c.place.event.title).toContain('Nova Pulse');
    expect(c.intent.withOthers).toBe(true);
    expect(c.disclaimers.join(' ')).toMatch(/démonstration/);
    expect(c.disclaimers.join(' ')).toMatch(/pas vérifiée en temps réel/);
    // Le lieu inaccessible n'est jamais proposé, même en alternative
    expect([c.place, ...c.alternatives].map((p: any) => p.name)).not.toContain('Le Caveau des Étoiles');
    expect(c.timeline).toHaveLength(6);
    expect(new Date(c.window.departure) < new Date(c.window.start)).toBe(true);
  });
  it('signale une routine fixe pendant la sortie sans la modifier', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { routines: [{ label: 'Aide au coucher', startTime: '22:00', endTime: '22:45', days: [6] }] } });
    const r = await u.post('/api/v1/planner/plans', { intent: 'concert samedi prochain soir' });
    const routines = r.body.content.steps.find((s: any) => s.id === 'routines');
    expect(routines.status).toBe('warning');
    expect(routines.userActions[0]).toContain('ne la modifie pas');
    expect(r.body.content.feasibility).toBe('needs_confirmation');
  });
  it('signale un soin qui chevauche la sortie comme non déplaçable', async () => {
    const u = await newUser();
    const sat = nextSaturday();
    await u.post('/api/v1/calendar', { title: 'Soins du soir', category: 'CARE', startAt: on(sat, 19), endAt: on(sat, 19, 30) });
    const r = await u.post('/api/v1/planner/plans', { intent: 'Restaurant samedi prochain à 20h' });
    const timing = r.body.content.steps.find((s: any) => s.id === 'timing');
    expect(timing.status).toBe('warning');
    expect(timing.details.join(' ')).toContain('non déplaçable');
  });
  it('validation : crée sortie + trajets dans le planning ; annulation : les retire', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'cinéma samedi prochain à 20h' })).body;
    expect(plan.status).toBe('DRAFT');
    const confirmed = await u.post(`/api/v1/planner/plans/${plan.id}/confirm`, { acknowledgeWarnings: true });
    expect(confirmed.body.status).toBe('CONFIRMED');
    const sat = nextSaturday();
    const cal = await u.get(`/api/v1/calendar?from=${on(sat, 0)}&to=${new Date(sat.getTime() + 2 * 86400_000).toISOString()}`);
    const linked = cal.body.events.filter((e: any) => e.planId === plan.id);
    expect(linked.map((e: any) => e.category).sort()).toEqual(['OUTING', 'TRANSPORT', 'TRANSPORT']);
    // V2 : la validation est idempotente (aucun doublon dans le planning).
    expect((await u.post(`/api/v1/planner/plans/${plan.id}/confirm`, { acknowledgeWarnings: true })).status).toBe(200);
    await u.post(`/api/v1/planner/plans/${plan.id}/cancel`);
    const cal2 = await u.get(`/api/v1/calendar?from=${on(sat, 0)}&to=${new Date(sat.getTime() + 2 * 86400_000).toISOString()}`);
    expect(cal2.body.events.filter((e: any) => e.planId === plan.id)).toHaveLength(0);
  });
  it('recalcul avec une alternative choisie', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'un bar demain soir' })).body;
    const alt = plan.content.alternatives[0];
    if (alt) {
      const r = await u.post(`/api/v1/planner/plans/${plan.id}/replan`, { placeId: alt.placeId });
      expect(r.body.content.place.placeId).toBe(alt.placeId);
    } else {
      expect(plan.content.place).not.toBeNull();
    }
  });
  it('envie non reconnue → plan bloqué, rien d’inventé, non validable', async () => {
    const u = await newUser();
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'je ne sais pas trop' })).body;
    expect(plan.content.feasibility).toBe('blocked');
    expect(plan.content.place).toBeNull();
    expect((await u.post(`/api/v1/planner/plans/${plan.id}/confirm`)).status).toBe(422);
  });
});

describe('Assistant et tableau de bord', () => {
  it('refuse toute modification de traitement', async () => {
    const u = await newUser();
    const r = await u.post('/api/v1/assistant/messages', { message: 'Je peux arrêter mon traitement samedi pour sortir ?' });
    expect(r.status).toBe(201);
    expect(r.body.reply.payload).toEqual({ type: 'safety', category: 'medical' });
  });
  it('« Organise ma soirée de vendredi » crée un plan', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const r = await u.post('/api/v1/assistant/messages', { message: 'Organise ma soirée concert de vendredi' });
    expect(r.body.reply.payload.type).toBe('plan');
    const plan = await u.get(`/api/v1/planner/plans/${r.body.reply.payload.planId}`);
    expect(plan.status).toBe(200);
  });
  it('recherche de lieux et historique de conversation', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const r1 = await u.post('/api/v1/assistant/messages', { message: 'Trouve-moi un concert accessible' });
    expect(r1.body.reply.payload.type).toBe('places');
    expect(r1.body.reply.payload.places.map((p: any) => p.name)).not.toContain('Le Caveau des Étoiles');
    await u.post('/api/v1/assistant/messages', { conversationId: r1.body.conversationId, message: 'Merci !' });
    const conv = await u.get(`/api/v1/assistant/conversations/${r1.body.conversationId}`);
    expect(conv.body.messages).toHaveLength(4);
  });
  it('tableau de bord agrégé', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    await u.patch('/api/v1/me/profile', { interests: ['concerts'] });
    const r = await u.get('/api/v1/home');
    expect(r.status).toBe(200);
    expect(r.body).toHaveProperty('greeting');
    expect(Array.isArray(r.body.today)).toBe(true);
    expect(r.body.recommended.every((p: any) => ['CONCERT_VENUE', 'FESTIVAL'].includes(p.category))).toBe(true);
  });
});
