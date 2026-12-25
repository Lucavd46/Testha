import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { zoned } from '../src/lib/tz';
import { app, consentingUser as newUser, grantNeeds } from './helpers';

const at = (h: number) => zoned(2027, 1, 4, h, 0, 'Europe/Paris');

describe('Phase 3 — isolation des comptes', () => {
  it('un autre compte ne voit, ne modifie ni ne révoque rien', async () => {
    const a = await newUser();
    const b = await newUser();
    const routine = (await a.post('/api/v1/life/routines', { title: 'Soin A', category: 'CARE', freq: 'DAILY', startTime: '09:00', durationMinutes: 30, startsOn: '2027-01-01' })).body;
    const helper = (await a.post('/api/v1/life/helpers', { name: 'Aide de A', role: 'HOME_AIDE' })).body;
    await grantNeeds(a);
    await a.put('/api/v1/pass', { identity: { firstName: 'Alice' }, access: { needs: ['elevator'] } });
    const pass = (await a.post('/api/v1/pass/shares', { sections: ['access'] })).body;
    const sched = (await a.post('/api/v1/life/shares', { kind: 'SCHEDULE', categories: ['CARE'] })).body;

    expect((await b.get('/api/v1/life/routines')).body.items).toEqual([]);
    expect((await b.get('/api/v1/life/helpers')).body.items).toEqual([]);
    expect((await b.get('/api/v1/life/shares')).body.items).toEqual([]);
    expect((await b.get('/api/v1/pass/shares')).body.items).toEqual([]);
    expect((await b.get('/api/v1/pass')).body.content.identity.firstName).toBeNull();
    const ag = await b.get(`/api/v1/life/agenda?from=${at(0).toISOString()}&to=${at(23).toISOString()}`);
    expect(ag.body.items).toEqual([]);

    expect((await b.patch(`/api/v1/life/routines/${routine.id}`, { title: 'x' })).status).toBe(404);
    expect((await b.del(`/api/v1/life/routines/${routine.id}?confirm=prescribed`)).status).toBe(404);
    expect((await b.put(`/api/v1/life/routines/${routine.id}/exceptions/2027-01-04`, { kind: 'SKIP' })).status).toBe(404);
    expect((await b.post('/api/v1/life/resolve', { target: { type: 'occurrence', routineId: routine.id, date: '2027-01-04' }, startAt: at(10), endAt: at(11) })).status).toBe(404);
    expect((await b.patch(`/api/v1/life/helpers/${helper.id}`, { name: 'x' })).status).toBe(404);
    expect((await b.post(`/api/v1/life/helpers/${helper.id}/absences`, { startAt: at(1), endAt: at(2) })).status).toBe(404);
    expect((await b.del(`/api/v1/life/helpers/${helper.id}`)).status).toBe(404);
    expect((await b.del(`/api/v1/pass/shares/${pass.id}`)).status).toBe(404);
    expect((await b.del(`/api/v1/life/shares/${sched.id}`)).status).toBe(404);
    // Rattacher l'aide humaine d'un autre compte est refusé.
    const ev = await b.post('/api/v1/calendar', { title: 'x', category: 'HUMAN_AID', startAt: at(10), endAt: at(11), helperId: helper.id });
    expect(ev.status).toBe(400);
    expect(ev.body.error.code).toBe('unknown_helper');
    expect((await b.post('/api/v1/life/routines', { title: 'x', category: 'ROUTINE', freq: 'DAILY', startTime: '09:00', durationMinutes: 30, startsOn: '2027-01-01', helperId: helper.id })).status).toBe(400);
    // Les liens de A fonctionnent toujours, et un jeton n'ouvre que son type de partage.
    const pt = pass.url.split('/p/')[1];
    const st = sched.url.split('/s/')[1];
    expect((await request(app).get(`/api/v1/public/pass/${pt}`)).status).toBe(200);
    expect((await request(app).get(`/api/v1/public/schedule/${pt}`)).status).toBe(404);
    expect((await request(app).get(`/api/v1/public/pass/${st}`)).status).toBe(404);
    expect((await a.get('/api/v1/life/routines')).body.items).toHaveLength(1);
  });

  it('routes authentifiées : 401 sans jeton', async () => {
    for (const p of ['/api/v1/life/agenda', '/api/v1/life/routines', '/api/v1/life/helpers', '/api/v1/pass', '/api/v1/pass/shares', '/api/v1/life/shares']) {
      expect((await request(app).get(p)).status).toBe(401);
    }
  });

  it('suppression du compte : liens publics invalidés, données effacées, export complet avant', async () => {
    const a = await newUser();
    await a.post('/api/v1/life/helpers', { name: 'Nadia', role: 'HOME_AIDE' });
    await grantNeeds(a);
    await a.put('/api/v1/pass', { access: { needs: ['elevator'] } });
    const pass = (await a.post('/api/v1/pass/shares', { sections: ['access'] })).body;
    const exp = await a.get('/api/v1/me/export');
    expect(exp.body.helpers[0].name).toBe('Nadia');
    expect(exp.body.freedomPass.access.needs).toEqual(['elevator']);
    expect(exp.body.shares[0].tokenHash).toBeUndefined();
    expect((await a.del('/api/v1/me', { password: a.password })).status).toBe(204);
    expect((await request(app).get(`/api/v1/public/pass/${pass.url.split('/p/')[1]}`)).status).toBe(404);
  });
});
