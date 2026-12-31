import request from 'supertest';
import { afterEach, describe, expect, it } from 'vitest';
import { assertProductionConfig, config, databaseUsesTls, registrationAge } from '../src/config';
import { app } from './helpers';

it('SEUIL impose 18 ans en production même avec une ancienne configuration', () => {
  for (const age of [15, 16, 17, 18]) {
    expect(registrationAge('production', age)).toBe(18);
    expect(registrationAge('test', age)).toBe(age);
  }
});

const CODE = 'beta-unlimited-2027-code';
const body = (extra: Record<string, unknown> = {}) => ({
  email: `beta${Date.now()}${Math.random().toString(36).slice(2, 6)}@test.invalid`,
  password: 'motdepasse123',
  displayName: 'Testeur bêta',
  acceptPrivacy: true, confirmMinAge: 15,
  ...extra,
});

describe('Déploiement bêta — code d’invitation', () => {
  afterEach(() => {
    config.BETA_INVITE_CODE = undefined;
  });

  it('sans code configuré : inscription libre, /auth/config l’indique', async () => {
    expect((await request(app).get('/api/v1/auth/config')).body).toEqual({ inviteRequired: false, minAge: 15 });
    expect((await request(app).post('/api/v1/auth/register').send(body())).status).toBe(201);
  });

  it('avec code : refuse sans code ou avec un mauvais code, accepte le bon', async () => {
    config.BETA_INVITE_CODE = CODE;
    expect((await request(app).get('/api/v1/auth/config')).body).toEqual({ inviteRequired: true, minAge: 15 });
    const none = await request(app).post('/api/v1/auth/register').send(body());
    expect(none.status).toBe(403);
    expect(none.body.error.code).toBe('invite_required');
    const bad = await request(app).post('/api/v1/auth/register').send(body({ inviteCode: 'mauvais-code-123' }));
    expect(bad.status).toBe(403);
    expect(bad.body.error.code).toBe('invite_invalid');
    const b = body({ inviteCode: `  ${CODE} ` });
    const ok = await request(app).post('/api/v1/auth/register').send(b);
    expect(ok.status).toBe(201);
    // La connexion ne demande jamais le code.
    const login = await request(app).post('/api/v1/auth/login').send({ email: b.email, password: b.password });
    expect(login.status).toBe(200);
    expect(login.body.accessToken).toBeTruthy();
  });
});

describe('Déploiement bêta — base de données chiffrée en production', () => {
  it.each([
    ['postgresql://u:p@db.exemple.fr:5432/x?sslmode=require', true],
    ['postgresql://u:p@db.exemple.fr:5432/x?sslmode=verify-full', true],
    ['postgresql://u:p@localhost:5432/x', true],
    ['postgresql://u:p@db.exemple.fr:5432/x', false],
    ['postgresql://u:p@db.exemple.fr:5432/x?sslmode=disable', false],
  ])('%s → %s', (url, expected) => {
    expect(databaseUsesTls(url)).toBe(expected);
  });

  const prod = {
    ...config,
    NODE_ENV: 'production' as const,
    JWT_ACCESS_SECRET: 'a'.repeat(20) + 'x1',
    JWT_REFRESH_SECRET: 'b'.repeat(20) + 'y2',
    FIELD_ENCRYPTION_KEY: '3f'.repeat(32).replace(/^3f/, 'a1'),
    CORS_ORIGINS: 'https://api.exemple.fr',
  };
  it('refuse une base distante sans TLS, sauf réseau privé déclaré', () => {
    const remote = { ...prod, DATABASE_URL: 'postgresql://u:p@db.exemple.fr:5432/x' };
    expect(() => assertProductionConfig(remote)).toThrow(/DATABASE_URL/);
    expect(() => assertProductionConfig({ ...remote, DATABASE_TLS_OPTIONAL: 'true' as const })).not.toThrow();
    expect(() => assertProductionConfig({ ...remote, DATABASE_URL: remote.DATABASE_URL + '?sslmode=require' })).not.toThrow();
  });
});
