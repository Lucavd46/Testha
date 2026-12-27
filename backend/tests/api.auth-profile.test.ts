import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { app, newUser, needsConsent } from './helpers';
import { prisma } from '../src/lib/prisma';
import { sha256 } from '../src/lib/crypto';

describe('Authentification', () => {
  it('interdit la mise en cache des réponses de session et des requêtes privées', async () => {
    const auth = await request(app).post('/api/v1/auth/register').send({});
    expect(auth.headers['cache-control']).toContain('no-store');
    const me = await request(app).get('/api/v1/home').set('Authorization', 'Bearer invalid');
    expect(me.headers['cache-control']).toContain('no-store');
    expect(me.headers.vary).toContain('Authorization');
  });
  it('refuse les routes protégées sans jeton', async () => {
    const r = await request(app).get('/api/v1/home');
    expect(r.status).toBe(401);
    expect(r.body.error.code).toBe('unauthenticated');
  });
  it('exige le consentement et un mot de passe robuste', async () => {
    const r = await request(app).post('/api/v1/auth/register').send({ email: 'x@test.invalid', password: 'court', displayName: 'X', acceptPrivacy: false });
    expect(r.status).toBe(400);
    const paths = r.body.error.fields.map((f: any) => f.path);
    expect(paths).toEqual(expect.arrayContaining(['password', 'acceptPrivacy']));
  });
  it('inscription, connexion, e-mail en double', async () => {
    const u = await newUser();
    const dup = await request(app).post('/api/v1/auth/register').send({ email: u.email, password: 'motdepasse123', displayName: 'Y', acceptPrivacy: true, confirmMinAge: 15 });
    expect(dup.status).toBe(409);
    const bad = await request(app).post('/api/v1/auth/login').send({ email: u.email, password: 'mauvais12345' });
    expect(bad.status).toBe(401);
    const ok = await request(app).post('/api/v1/auth/login').send({ email: u.email.toUpperCase(), password: u.password });
    expect(ok.status).toBe(200);
    expect(ok.body.user).not.toHaveProperty('passwordHash');
  });
  it('rotation du refresh token et détection de réutilisation', async () => {
    const u = await newUser();
    const r1 = await request(app).post('/api/v1/auth/refresh').send({ refreshToken: u.refreshToken });
    expect(r1.status).toBe(200);
    expect(r1.body.refreshToken).not.toBe(u.refreshToken);
    // Hors de la fenêtre de course : réutiliser l'ancien jeton révoque toute la session.
    await prisma.refreshToken.updateMany({ where: { tokenHash: sha256(u.refreshToken) }, data: { revokedAt: new Date(Date.now() - 60_000) } });
    const reuse = await request(app).post('/api/v1/auth/refresh').send({ refreshToken: u.refreshToken });
    expect(reuse.status).toBe(401);
    const r2 = await request(app).post('/api/v1/auth/refresh').send({ refreshToken: r1.body.refreshToken });
    expect(r2.status).toBe(401);
  });
  it('déconnexion révoque le refresh token', async () => {
    const u = await newUser();
    expect((await request(app).post('/api/v1/auth/logout').send({ refreshToken: u.refreshToken })).status).toBe(204);
    expect((await request(app).post('/api/v1/auth/refresh').send({ refreshToken: u.refreshToken })).status).toBe(401);
  });
});

describe('Profil fonctionnel', () => {
  it('chiffre les besoins sensibles en base', async () => {
    const u = await newUser();
    const r = await u.patch('/api/v1/me/profile', { ...needsConsent,
      sensitive: { accessNeeds: ['accessible_toilet'], companionNotes: 'note-tres-privee', routines: [{ label: 'Aide matin', startTime: '08:00', endTime: '09:00', days: [1, 2] }] },
      interests: ['concerts'],
    });
    expect(r.status).toBe(200);
    expect(r.body.sensitive.accessNeeds).toEqual(['accessible_toilet']);
    expect(r.body.sensitive.routines[0].fixed).toBe(true);
    const raw = await prisma.profile.findUniqueOrThrow({ where: { userId: u.userId } });
    expect(raw.sensitiveEnc).toMatch(/^v1\./);
    expect(raw.sensitiveEnc).not.toContain('note-tres-privee');
    expect(raw.sensitiveEnc).not.toContain('accessible_toilet');
  });
  it('mise à jour partielle et effacement ciblé', async () => {
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { accessNeeds: ['elevator'], prepTimeMinutes: 40 } });
    const r = await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { needsCompanion: true } });
    expect(r.body.sensitive).toMatchObject({ accessNeeds: ['elevator'], prepTimeMinutes: 40, needsCompanion: true });
    const cleared = await u.del('/api/v1/me/profile/sensitive');
    expect(cleared.body.sensitive).toMatchObject({ accessNeeds: [], prepTimeMinutes: null, needsCompanion: false, routines: [] });
  });
  it('rejette les valeurs inconnues', async () => {
    const u = await newUser();
    const r = await u.patch('/api/v1/me/profile', { sensitive: { accessNeeds: ['diagnostic_x'] } });
    expect(r.status).toBe(400);
  });
  it('export RGPD puis suppression du compte', async () => {
    const u = await newUser();
    await u.post('/api/v1/calendar', { title: 'Cours', category: 'STUDY', startAt: '2027-01-04T09:00:00Z', endAt: '2027-01-04T10:00:00Z' });
    const exp = await u.get('/api/v1/me/export');
    expect(exp.status).toBe(200);
    expect(exp.body.user.email).toBe(u.email);
    expect(exp.body.events).toHaveLength(1);
    expect(JSON.stringify(exp.body)).not.toContain('passwordHash');
    expect((await u.del('/api/v1/me', { password: 'faux' })).status).toBe(403);
    expect((await u.del('/api/v1/me', { password: u.password })).status).toBe(204);
    expect(await prisma.user.findUnique({ where: { id: u.userId } })).toBeNull();
    expect(await prisma.calendarEvent.count({ where: { userId: u.userId } })).toBe(0);
  });
});
