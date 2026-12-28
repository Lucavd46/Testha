import './clock';
import { describe, expect, it } from 'vitest';
import { addLocalDays, atLocalTime, fmtHm, localWeekday, startOfLocalDay, zoned } from '../src/lib/tz';
import { expandRoutines, detectConflicts } from '../src/modules/calendar/conflicts';
import { parseIntent } from '../src/modules/planner/intent';
import { consentingUser as newUser, needsConsent } from './helpers';

describe('Fuseaux horaires — calcul', () => {
  it('heure locale vers instant, dans plusieurs fuseaux', () => {
    expect(zoned(2027, 1, 15, 8, 0, 'Europe/Paris').toISOString()).toBe('2027-01-15T07:00:00.000Z');
    expect(zoned(2027, 7, 15, 8, 0, 'Europe/Paris').toISOString()).toBe('2027-07-15T06:00:00.000Z');
    expect(zoned(2027, 1, 15, 8, 0, 'America/Martinique').toISOString()).toBe('2027-01-15T12:00:00.000Z');
    expect(zoned(2027, 1, 15, 8, 0, 'Pacific/Noumea').toISOString()).toBe('2027-01-14T21:00:00.000Z');
  });
  it('heure inexistante (passage à l’heure d’été) : décalée après le saut', () => {
    // 28 mars 2027, 02:30 n'existe pas à Paris → 03:30 CEST = 01:30 UTC
    expect(zoned(2027, 3, 28, 2, 30, 'Europe/Paris').toISOString()).toBe('2027-03-28T01:30:00.000Z');
  });
  it('heure ambiguë (retour à l’heure d’hiver) : première occurrence', () => {
    // 31 octobre 2027, 02:30 existe deux fois → 02:30 CEST = 00:30 UTC
    expect(zoned(2027, 10, 31, 2, 30, 'Europe/Paris').toISOString()).toBe('2027-10-31T00:30:00.000Z');
  });
  it('jour suivant = jour calendaire (23 h ou 25 h lors d’un changement d’heure)', () => {
    const sat = zoned(2027, 3, 27, 0, 0, 'Europe/Paris');
    const sun = addLocalDays(sat, 1, 'Europe/Paris');
    const mon = addLocalDays(sat, 2, 'Europe/Paris');
    expect((sun.getTime() - sat.getTime()) / 3600_000).toBe(24);
    expect((mon.getTime() - sun.getTime()) / 3600_000).toBe(23);
    expect(fmtHm(mon, 'Europe/Paris')).toBe('00:00');
  });
  it('début de journée et jour de la semaine dans le fuseau de l’utilisateur', () => {
    const t = new Date('2027-01-15T23:30:00Z'); // vendredi 23:30 UTC = samedi 10:30 à Nouméa
    expect(localWeekday(t, 'Pacific/Noumea')).toBe(6);
    expect(startOfLocalDay(t, 'Pacific/Noumea').toISOString()).toBe('2027-01-15T13:00:00.000Z');
    expect(atLocalTime(t, '22:00', 'America/Martinique').toISOString()).toBe('2027-01-16T02:00:00.000Z');
  });
});

describe('Fuseaux horaires — routines et conflits', () => {
  it('une routine du lundi 08:00 en Martinique est le lundi 12:00 UTC', () => {
    const slots = expandRoutines(
      [{ label: 'Aide au lever', startTime: '08:00', endTime: '09:00', days: [1], fixed: true }],
      new Date('2027-01-04T00:00:00Z'),
      new Date('2027-01-06T00:00:00Z'),
      'America/Martinique',
    );
    expect(slots.map((s) => s.startAt.toISOString())).toEqual(['2027-01-04T12:00:00.000Z']);
  });
  it('routine de nuit à Nouméa (pas de changement d’heure) : 22:00 → 06:00', () => {
    const slots = expandRoutines(
      [{ label: 'Veille', startTime: '22:00', endTime: '06:00', days: [5], fixed: true }],
      new Date('2027-01-14T13:00:00Z'),
      new Date('2027-01-16T13:00:00Z'),
      'Pacific/Noumea',
    );
    expect(slots).toHaveLength(1);
    expect((slots[0].endAt.getTime() - slots[0].startAt.getTime()) / 3600_000).toBe(8);
  });
  it('les suggestions de conflit sont rédigées à l’heure de l’utilisateur', () => {
    const a = { id: 'a', title: 'Soin', category: 'CARE' as const, startAt: new Date('2027-01-04T12:00:00Z'), endAt: new Date('2027-01-04T13:00:00Z'), isFixed: true };
    const b = { id: 'b', title: 'Appel', category: 'PERSONAL' as const, startAt: new Date('2027-01-04T12:30:00Z'), endAt: new Date('2027-01-04T13:00:00Z'), isFixed: false };
    const [c] = detectConflicts([a, b], 'America/Martinique');
    expect(c.suggestion).toContain('de 08:30 à');
  });
  it('« demain » se calcule dans le fuseau de l’utilisateur', () => {
    const now = new Date('2027-01-15T23:30:00Z'); // samedi 10:30 à Nouméa, vendredi 19:30 en Martinique
    expect(parseIntent('restaurant demain', now, [], 'Pacific/Noumea').date.toISOString()).toBe('2027-01-16T13:00:00.000Z');
    expect(parseIntent('restaurant demain', now, [], 'America/Martinique').date.toISOString()).toBe('2027-01-16T04:00:00.000Z');
  });
});

describe('Fuseaux horaires — API', () => {
  it('fuseau du profil validé et appliqué au planning', async () => {
    const u = await newUser();
    expect((await u.patch('/api/v1/me/profile', { ...needsConsent, timeZone: 'Mars/Olympus' })).status).toBe(400);
    const ok = await u.patch('/api/v1/me/profile', { ...needsConsent,
      timeZone: 'America/Martinique',
      sensitive: { routines: [{ label: 'Aide au lever', startTime: '08:00', endTime: '09:00', days: [1], fixed: true }] },
    });
    expect(ok.body.timeZone).toBe('America/Martinique');
    const r = await u.get('/api/v1/calendar?from=2027-01-04T00:00:00Z&to=2027-01-05T00:00:00Z');
    expect(r.body.timeZone).toBe('America/Martinique');
    expect(r.body.routines[0].startAt).toBe('2027-01-04T12:00:00.000Z');
  });
  it('les heures du plan sont celles du fuseau de l’utilisateur', async () => {
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { city: 'Paris', timeZone: 'America/Martinique' });
    const plan = (await u.post('/api/v1/planner/plans', { intent: 'restaurant demain à 20h' })).body;
    expect(plan.content.timeZone).toBe('America/Martinique');
    expect(fmtHm(new Date(plan.content.window.start), 'America/Martinique')).toBe('20:00');
  });
});

describe('Disponibilité des créneaux', () => {
  it('ne propose jamais un créneau déjà passé', () => {
    const now = new Date('2027-01-04T14:05:00Z'); // 15:05 à Paris
    const care = { id: 'c', title: 'Soin', category: 'CARE' as const, startAt: new Date('2027-01-04T15:00:00Z'), endAt: new Date('2027-01-04T16:00:00Z'), isFixed: true };
    const call = { id: 'a', title: 'Appel', category: 'PERSONAL' as const, startAt: new Date('2027-01-04T15:00:00Z'), endAt: new Date('2027-01-04T15:30:00Z'), isFixed: false };
    const [c] = detectConflicts([care, call], 'Europe/Paris', now);
    expect(c.proposedSlot!.startAt.getTime()).toBeGreaterThanOrEqual(now.getTime());
  });
  it('les propositions tiennent compte des événements hors de l’intervalle affiché', async () => {
    const u = await newUser();
    // Lundi 4 janvier 2027 (Paris) : soin 9:00–10:00, appel 9:30–10:00, rendez-vous 10:00–11:00
    await u.post('/api/v1/calendar', { title: 'Soin', category: 'CARE', startAt: '2027-01-04T08:00:00Z', endAt: '2027-01-04T09:00:00Z' });
    await u.post('/api/v1/calendar', { title: 'Appel', category: 'PERSONAL', startAt: '2027-01-04T08:30:00Z', endAt: '2027-01-04T09:00:00Z' });
    await u.post('/api/v1/calendar', { title: 'Rendez-vous', category: 'WORK', startAt: '2027-01-04T09:00:00Z', endAt: '2027-01-04T10:00:00Z' });
    // On n'affiche que 8:00–9:30 UTC : le rendez-vous de 10:00 (heure de Paris) est hors intervalle mais doit être évité.
    const r = await u.get('/api/v1/calendar?from=2027-01-04T07:00:00Z&to=2027-01-04T09:00:00Z');
    const c = r.body.conflicts.find((x: any) => x.proposedSlot);
    const p = c.proposedSlot;
    const clash = new Date(p.startAt) < new Date('2027-01-04T10:00:00Z') && new Date(p.endAt) > new Date('2027-01-04T09:00:00Z');
    expect(clash).toBe(false);
  });
});
