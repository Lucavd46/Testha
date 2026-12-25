import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { expandRoutines } from '../src/modules/calendar/conflicts';
import { checkNeeds, hasEssentialUnmet } from '../src/modules/places/accessibility';
import { consentingUser as newUser, withWheelchairProfile, needsConsent } from './helpers';

const nextSaturday = () => {
  const d = new Date();
  d.setHours(0, 0, 0, 0);
  d.setDate(d.getDate() + (((6 - d.getDay() + 7) % 7) || 7));
  return d;
};
const on = (base: Date, h: number, m = 0) => {
  const d = new Date(base);
  d.setHours(h, m, 0, 0);
  return d.toISOString();
};
const planEvents = (planId: string) => prisma.calendarEvent.count({ where: { planId } });

describe('P0 — validation des plans', () => {
  it('validations concurrentes : un seul jeu d’événements, toutes les réponses cohérentes', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'cinéma samedi prochain à 20h' })).body;
    const rs = await Promise.all(Array.from({ length: 6 }, () => u.post(`/api/v1/planner/plans/${plan.id}/confirm`, { acknowledgeWarnings: true })));
    expect(rs.map((r) => r.status)).toEqual([200, 200, 200, 200, 200, 200]);
    expect(rs.every((r) => r.body.status === 'CONFIRMED')).toBe(true);
    expect(await planEvents(plan.id)).toBe(3);
  });

  it('plan « à confirmer » : refusé tant que l’utilisateur n’a pas pris connaissance des points ouverts', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'cinéma samedi prochain à 20h' })).body;
    expect(plan.content.feasibility).toBe('needs_confirmation');
    const r = await u.post(`/api/v1/planner/plans/${plan.id}/confirm`);
    expect(r.status).toBe(409);
    expect(r.body.error.code).toBe('confirmation_required');
    expect(r.body.error.details.reasons.length).toBeGreaterThan(0);
    expect(await planEvents(plan.id)).toBe(0);
  });

  it('recalcul avant validation : un soin ajouté entre-temps → 409 plan_changed, rien n’est ajouté', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'cinéma samedi prochain à 20h' })).body;
    const sat = new Date(plan.content.intent.date);
    await u.post('/api/v1/calendar', { title: 'Soins du soir', category: 'CARE', startAt: on(sat, 19), endAt: on(sat, 19, 30) });
    const r = await u.post(`/api/v1/planner/plans/${plan.id}/confirm`, { acknowledgeWarnings: true });
    expect(r.status).toBe(409);
    expect(r.body.error.code).toBe('plan_changed');
    const timing = r.body.error.details.plan.content.steps.find((s: any) => s.id === 'timing');
    expect(timing.details.join(' ')).toContain('Soins du soir');
    expect(await planEvents(plan.id)).toBe(0);
    // Après relecture, la validation passe et le soin n'a pas bougé.
    const ok = await u.post(`/api/v1/planner/plans/${plan.id}/confirm`, { acknowledgeWarnings: true });
    expect(ok.status).toBe(200);
    const care = await prisma.calendarEvent.findFirstOrThrow({ where: { userId: u.userId, category: 'CARE' } });
    expect(care.startAt.toISOString()).toBe(on(sat, 19));
  });

  it('un lieu qui contredit un besoin indispensable rend le plan bloqué et non validable', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'concert samedi prochain soir' })).body;
    const caveau = (await u.get('/api/v1/places?q=Caveau')).body.items[0];
    const r = await u.post(`/api/v1/planner/plans/${plan.id}/replan`, { placeId: caveau.id });
    expect(r.body.content.place.placeId).toBe(caveau.id);
    expect(r.body.content.feasibility).toBe('blocked');
    expect(r.body.content.feasibilityReasons.join(' ')).toMatch(/indispensable/);
    expect(r.body.content.window).toBeNull();
    // Les alternatives restent compatibles avec les besoins indispensables.
    expect(r.body.content.alternatives.every((a: any) => a.compatible)).toBe(true);
    expect((await u.post(`/api/v1/planner/plans/${plan.id}/confirm`, { acknowledgeWarnings: true })).status).toBe(422);
    expect(await planEvents(plan.id)).toBe(0);
  });

  it('ne change jamais de ville en silence', async () => {
    const u = await newUser();
    await withWheelchairProfile(u);
    await u.patch('/api/v1/me/profile', { city: 'Nancy' });
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'restaurant samedi prochain à 20h' })).body;
    expect(plan.content.place).toBeNull();
    expect(plan.content.feasibility).toBe('blocked');
    const reasons = plan.content.feasibilityReasons.join(' ');
    expect(reasons).toContain('à Nancy');
    expect(reasons).toMatch(/précisez la ville/);
  });

  it('besoins indispensables vs secondaires : seul un indispensable non satisfait rend incompatible', () => {
    const attrs = [
      { key: 'ENTRANCE_STEP_FREE', value: 'yes', status: 'VERIFIED', verifiedAt: new Date(), source: 't', collectedAt: null, contested: false, updatedAt: new Date() },
      { key: 'ACCESSIBLE_TOILET', value: 'no', status: 'VERIFIED', verifiedAt: new Date(), source: 't', collectedAt: null, contested: false, updatedAt: new Date() },
    ] as any;
    const all = checkNeeds(attrs, { accessNeeds: ['step_free_entrance', 'accessible_toilet'], minDoorWidthCm: null });
    expect(hasEssentialUnmet(all)).toBe(true); // par défaut tous les besoins sont indispensables
    const subset = checkNeeds(attrs, { accessNeeds: ['step_free_entrance', 'accessible_toilet'], minDoorWidthCm: null, essentialNeeds: ['step_free_entrance'] });
    expect(hasEssentialUnmet(subset)).toBe(false);
    expect(subset.find((n) => n.need === 'accessible_toilet')).toMatchObject({ result: 'unmet', essential: false });
  });
});

describe('P0 — planning', () => {
  it('soins et aide humaine restent non déplaçables même si le client envoie isFixed=false', async () => {
    const u = await newUser();
    const care = await u.post('/api/v1/calendar', { title: 'Kiné', category: 'CARE', startAt: '2027-01-05T09:00:00Z', endAt: '2027-01-05T10:00:00Z', isFixed: false });
    expect(care.body.isFixed).toBe(true);
    const aid = await u.post('/api/v1/calendar', { title: 'Auxiliaire', category: 'HUMAN_AID', startAt: '2027-01-05T11:00:00Z', endAt: '2027-01-05T12:00:00Z' });
    const patched = await u.patch(`/api/v1/calendar/${aid.body.id}`, { isFixed: false });
    expect(patched.body.isFixed).toBe(true);
  });

  it('apply-slot : intervalle valide, 24 h max, et pas de chevauchement', async () => {
    const u = await newUser();
    const e = await u.post('/api/v1/calendar', { title: 'Courses', category: 'PERSONAL', startAt: '2027-01-06T09:00:00Z', endAt: '2027-01-06T10:00:00Z' });
    await u.post('/api/v1/calendar', { title: 'Rendez-vous', category: 'WORK', startAt: '2027-01-06T14:00:00Z', endAt: '2027-01-06T15:00:00Z' });
    const apply = (startAt: string, endAt: string) => u.post(`/api/v1/calendar/${e.body.id}/apply-slot`, { startAt, endAt });
    expect((await apply('2027-01-06T12:00:00Z', '2027-01-06T11:00:00Z')).status).toBe(400);
    expect((await apply('2027-01-06T12:00:00Z', '2027-01-07T13:00:00Z')).status).toBe(400);
    const clash = await apply('2027-01-06T14:30:00Z', '2027-01-06T15:30:00Z');
    expect(clash.status).toBe(409);
    expect(clash.body.error.code).toBe('slot_conflict');
    expect((await apply('2027-01-06T16:00:00Z', '2027-01-06T17:00:00Z')).status).toBe(200);
  });

  it('apply-slot refuse un créneau qui tombe sur une routine du profil', async () => {
    const u = await newUser();
    // Mercredi 6 janvier 2027
    await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { routines: [{ label: 'Repas aidé', startTime: '12:00', endTime: '13:00', days: [3], fixed: true }] } });
    const e = await u.post('/api/v1/calendar', { title: 'Appel', category: 'PERSONAL', startAt: '2027-01-06T08:00:00Z', endAt: '2027-01-06T08:30:00Z' });
    const r = await u.post(`/api/v1/calendar/${e.body.id}/apply-slot`, { startAt: '2027-01-06T11:15:00Z', endAt: '2027-01-06T11:45:00Z' });
    expect(r.status).toBe(409);
  });

  it('une routine de nuit commencée la veille apparaît le lendemain matin', async () => {
    const u = await newUser();
    // Samedi 9 janvier 2027, 23:00 → dimanche 07:00 (heure de Paris)
    await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { routines: [{ label: 'Veille de nuit', startTime: '23:00', endTime: '07:00', days: [6], fixed: true }] } });
    const r = await u.get('/api/v1/calendar?from=2027-01-10T00:00:00%2B01:00&to=2027-01-10T12:00:00%2B01:00');
    expect(r.body.routines).toHaveLength(1);
    expect(new Date(r.body.routines[0].endAt).toISOString()).toBe('2027-01-10T06:00:00.000Z');
  });

  it('changement d’heure : une routine 22:00 → 06:00 finit bien à 06:00 heure locale', () => {
    // Nuit du 27 au 28 mars 2027 : passage à l'heure d'été à Paris (TZ Europe/Paris en test).
    const slots = expandRoutines(
      [{ label: 'Nuit', startTime: '22:00', endTime: '06:00', days: [6], fixed: true }],
      new Date('2027-03-27T00:00:00+01:00'),
      new Date('2027-03-29T00:00:00+02:00'),
    );
    expect(slots).toHaveLength(1);
    expect(slots[0].startAt.toISOString()).toBe('2027-03-27T21:00:00.000Z'); // 22:00 CET
    expect(slots[0].endAt.toISOString()).toBe('2027-03-28T04:00:00.000Z'); // 06:00 CEST (7 h de durée réelle)
  });
});
