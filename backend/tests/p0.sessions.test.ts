import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { app, newUser } from './helpers';
import { prisma } from '../src/lib/prisma';
import { sha256 } from '../src/lib/crypto';

const refresh = (t: string) => request(app).post('/api/v1/auth/refresh').send({ refreshToken: t });

describe('P0 — sessions et refresh tokens', () => {
  it('rafraîchissements concurrents : un seul gagnant, aucune révocation abusive', async () => {
    const u = await newUser();
    const results = await Promise.all(Array.from({ length: 6 }, () => refresh(u.refreshToken)));
    const ok = results.filter((r) => r.status === 200);
    const race = results.filter((r) => r.status === 409);
    expect(ok).toHaveLength(1);
    expect(race.length + ok.length).toBe(6);
    expect(race.every((r) => r.body.error.code === 'refresh_in_progress')).toBe(true);
    // Un seul nouveau jeton créé, et la session reste valide
    const family = await prisma.refreshToken.findUniqueOrThrow({ where: { tokenHash: sha256(u.refreshToken) } });
    expect(await prisma.refreshToken.count({ where: { familyId: family.familyId } })).toBe(2);
    expect((await refresh(ok[0].body.refreshToken)).status).toBe(200);
  });

  it('déconnexion : le jeton d’accès est refusé immédiatement', async () => {
    const u = await newUser();
    expect((await u.get('/api/v1/home')).status).toBe(200);
    await request(app).post('/api/v1/auth/logout').send({ refreshToken: u.refreshToken });
    const r = await u.get('/api/v1/home');
    expect(r.status).toBe(401);
    expect(r.body.error.code).toBe('session_revoked');
  });

  it('liste et révocation des autres sessions', async () => {
    const u = await newUser();
    const other = await request(app).post('/api/v1/auth/login').set('user-agent', 'Mozilla/5.0 (Linux; Android 15)').send({ email: u.email, password: u.password });
    const list = await u.get('/api/v1/me/sessions');
    expect(list.body.items).toHaveLength(2);
    expect(list.body.items.filter((s: any) => s.current)).toHaveLength(1);
    await u.post('/api/v1/me/sessions/revoke-others');
    const otherCall = await request(app).get('/api/v1/home').set('authorization', `Bearer ${other.body.accessToken}`);
    expect(otherCall.status).toBe(401);
    expect((await u.get('/api/v1/home')).status).toBe(200);
  });

  it('révoquer une session d’un autre compte est impossible', async () => {
    const a = await newUser();
    const b = await newUser();
    const bSession = (await b.get('/api/v1/me/sessions')).body.items[0].id;
    expect((await a.del(`/api/v1/me/sessions/${bSession}`)).status).toBe(404);
    expect((await b.get('/api/v1/home')).status).toBe(200);
  });

  it('changement de mot de passe : autres sessions révoquées, session courante conservée', async () => {
    const u = await newUser();
    const other = await request(app).post('/api/v1/auth/login').send({ email: u.email, password: u.password });
    expect((await u.post('/api/v1/me/password', { currentPassword: 'faux', newPassword: 'nouveau12345' })).status).toBe(403);
    expect((await u.post('/api/v1/me/password', { currentPassword: u.password, newPassword: 'nouveau12345' })).status).toBe(204);
    expect((await refresh(other.body.refreshToken)).status).toBe(401);
    expect((await u.get('/api/v1/home')).status).toBe(200);
    expect((await request(app).post('/api/v1/auth/login').send({ email: u.email, password: 'nouveau12345' })).status).toBe(200);
  });
});
