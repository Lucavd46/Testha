// Vague 8 : invitations, âge, accords, mot de passe, export et purges.
import { execFileSync } from 'node:child_process';
import request from 'supertest';
import { afterEach, describe, expect, it } from 'vitest';
import { config } from '../src/config';
import { loggedError } from '../src/lib/errors';
import { prisma } from '../src/lib/prisma';
import { createInvite, revokeInvite } from '../src/modules/auth/invites';
import { PRIVACY_VERSION } from '../src/modules/auth/privacyText';
import { createResetCode, RESET_ATTEMPTS } from '../src/modules/auth/reset';
import { purgeAccounts } from '../src/modules/auth/retention';
import { NEEDS_CONSENT_VERSION } from '../src/modules/profile/consentText';
import { adultConsent, app, grantNeeds, needsConsent, newUser, type TestUser } from './helpers';

const DAY = 86400_000;
const reg = (extra: Record<string, unknown> = {}) => ({
  email: `w8-${Date.now()}${Math.random().toString(36).slice(2, 8)}@test.invalid`, password: 'motdepasse123', displayName: 'Testeur', acceptPrivacy: true, confirmMinAge: 15, ...extra,
});
const register = (body: object) => request(app).post('/api/v1/auth/register').send(body);
const login = (u: { email: string }, password: string) => request(app).post('/api/v1/auth/login').send({ email: u.email, password });
const reset = (body: object) => request(app).post('/api/v1/auth/password-reset').send(body);
const script = (name: string, ...args: string[]) => execFileSync('npx', ['tsx', `src/scripts/${name}.ts`, ...args], { env: { ...process.env }, encoding: 'utf8' });

afterEach(() => {
  config.BETA_INVITE_CODE = undefined;
  config.BETA_INVITE_ONLY = 'false';
  config.BETA_MIN_AGE = 15;
});

describe('Invitations personnelles', () => {
  it('BETA_INVITE_ONLY exige un code ; un usage, puis refus ; seule l’empreinte est gardée', async () => {
    config.BETA_INVITE_ONLY = 'true';
    expect((await request(app).get('/api/v1/auth/config')).body.inviteRequired).toBe(true);
    expect((await register(reg())).body.error.code).toBe('invite_required');
    const { code, row } = await createInvite({ label: 'groupe 1', maxUses: 1, days: 1 });
    expect(JSON.stringify(await prisma.invitation.findUniqueOrThrow({ where: { id: row.id } }))).not.toContain(code);
    // Saisie à la main : minuscules, espaces et tirets oubliés.
    expect((await register(reg({ inviteCode: ` ${code.toLowerCase().replaceAll('-', ' ')} ` }))).status).toBe(201);
    const again = await register(reg({ inviteCode: code }));
    expect([again.status, again.body.error.code]).toEqual([403, 'invite_invalid']);
  });

  it('deux inscriptions simultanées sur un code à usage unique : une seule passe, aucun compte en trop', async () => {
    config.BETA_INVITE_ONLY = 'true';
    for (let i = 0; i < 3; i++) {
      const { code, row } = await createInvite({ maxUses: 1, days: 1 });
      const bodies = Array.from({ length: 4 }, () => reg({ inviteCode: code }));
      const statuses = (await Promise.all(bodies.map(register))).map((r) => r.status).sort();
      expect(statuses).toEqual([201, 403, 403, 403]);
      expect(await prisma.user.count({ where: { email: { in: bodies.map((b) => b.email) } } })).toBe(1);
      expect((await prisma.invitation.findUniqueOrThrow({ where: { id: row.id } })).uses).toBe(1);
    }
  });

  it('une inscription qui échoue ne consomme pas l’invitation', async () => {
    const taken = await newUser();
    config.BETA_INVITE_ONLY = 'true';
    const { code, row } = await createInvite({ maxUses: 1, days: 1 });
    expect((await register(reg({ inviteCode: code, email: taken.email }))).status).toBe(409);
    expect((await register(reg({ inviteCode: code, confirmMinAge: 10 }))).status).toBe(403);
    const same = reg({ inviteCode: code });
    // Double appui : même adresse, même code. Un compte, un usage.
    const r = await Promise.all([register(same), register(same)]);
    expect(r.filter((x) => x.status === 201)).toHaveLength(1);
    expect((await prisma.invitation.findUniqueOrThrow({ where: { id: row.id } })).uses).toBe(1);
  });

  it('révoquée ou expirée : même refus qu’un code inconnu ; le code commun marche toujours', async () => {
    config.BETA_INVITE_ONLY = 'true';
    config.BETA_INVITE_CODE = 'code-commun-de-la-beta';
    const [a, b] = [await createInvite({ maxUses: 5, days: 1 }), await createInvite({ maxUses: 5, days: 1 })];
    expect(await revokeInvite(a.row.id)).toBe(true);
    await prisma.invitation.update({ where: { id: b.row.id }, data: { expiresAt: new Date(Date.now() - 1000) } });
    const bodies = [];
    for (const inviteCode of [a.code, b.code, 'AAAA-BBBB-CCCC-DDDD']) bodies.push((await register(reg({ inviteCode }))).body);
    expect(new Set(bodies.map((x) => JSON.stringify(x))).size).toBe(1);
    expect((await register(reg({ inviteCode: 'code-commun-de-la-beta' }))).status).toBe(201);
  });

  it('script : créer, lister, révoquer ; le code n’est montré qu’une fois', async () => {
    const made = script('invite', 'creer', '--usages', '2', '--jours', '3', '--etiquette', 'essai script');
    const code = made.match(/Code d'invitation : (\S+)/)![1]!;
    const id = made.match(/[0-9a-f-]{36}/)![0];
    const list = script('invite', 'lister');
    expect(list).toContain('essai script');
    expect(list).not.toContain(code);
    expect(script('invite', 'revoquer', id)).toContain('révoquée');
    config.BETA_INVITE_ONLY = 'true';
    expect((await register(reg({ inviteCode: code }))).status).toBe(403);
    expect(() => script('invite', 'creer', '--etiquette', 'jean@exemple.fr')).toThrow();
  });
});

describe('Information et âge', () => {
  it('texte lisible sans compte, présenté comme provisoire, champs manquants dits', async () => {
    const r = await request(app).get('/api/v1/auth/privacy');
    expect(r.status).toBe(200);
    expect(r.body).toMatchObject({ version: PRIVACY_VERSION, notice: expect.stringContaining('pas encore relu par un juriste') });
    expect(r.body.missing.length).toBeGreaterThan(0);
    for (const m of r.body.missing) expect(m.value).toMatch(/À compléter/);
    expect(JSON.stringify(r.body)).not.toMatch(/conforme|validé/i);
  });

  it('âge déclaré obligatoire, au seuil du serveur ; version, date et seuil gardés, rien d’autre', async () => {
    expect((await register(reg({ confirmMinAge: undefined }))).body.error.fields.map((f: any) => f.path)).toEqual(['confirmMinAge']);
    config.BETA_MIN_AGE = 18;
    expect((await request(app).get('/api/v1/auth/config')).body.minAge).toBe(18);
    expect((await request(app).get('/api/v1/auth/privacy')).body.sections.at(-1).points[0]).toContain('18 ans');
    const no = await register(reg());
    expect([no.status, no.body.error.code]).toEqual([403, 'min_age_required']);
    const ok = await register(reg({ confirmMinAge: 18 }));
    expect(ok.status).toBe(201);
    const u = await prisma.user.findUniqueOrThrow({ where: { id: ok.body.user.id } });
    expect(u).toMatchObject({ ageThreshold: 18, privacyVersion: PRIVACY_VERSION });
    expect(u.ageDeclaredAt).toBeInstanceOf(Date);
  });

  it('texte changé pendant la lecture : à relire avant d’accepter', async () => {
    expect((await register(reg({ privacyVersion: '2020-01-01' }))).body.error.code).toBe('privacy_changed');
    expect((await register(reg({ privacyVersion: PRIVACY_VERSION }))).status).toBe(201);
  });
});

describe('Historique des accords', () => {
  const history = async (u: TestUser) => (await u.get('/api/v1/me/consents/history')).body.items.map((i: any) => [i.type, i.granted, i.version]).reverse();

  it('donné, retiré, redonné : chaque étape reste ; exporté, propre au compte, effacé avec lui', async () => {
    const [u, other] = [await newUser(), await newUser()];
    await grantNeeds(u);
    await grantNeeds(u); // répéter n'ajoute rien
    await u.patch('/api/v1/me/profile', { aiExternalConsent: true });
    await u.patch('/api/v1/me/profile', { aiExternalConsent: true });
    await u.del('/api/v1/me/consents/needs');
    await u.del('/api/v1/me/consents/needs');
    await u.patch('/api/v1/me/profile', { aiExternalConsent: false });
    await grantNeeds(u);
    const h = await history(u);
    expect(h.map(([t, g]: [string, boolean]) => `${t}:${g}`)).toEqual(['PRIVACY:true', 'NEEDS:true', 'AI_EXTERNAL:true', 'NEEDS:false', 'AI_EXTERNAL:false', 'NEEDS:true']);
    expect(h[3][2]).toBe(NEEDS_CONSENT_VERSION);
    expect((await u.get('/api/v1/me/export')).body.consents).toHaveLength(6);
    expect(await history(other)).toHaveLength(1);
    await u.put('/api/v1/together/me', { alias: 'Historique', interests: [], discoverable: false, ...adultConsent });
    expect((await history(u)).at(-1)[0]).toBe('TOGETHER_RULES');
    await u.del('/api/v1/me', { password: u.password });
    expect(await prisma.consentRecord.count({ where: { userId: u.userId } })).toBe(0);
  });

  it('double appui : une seule ligne', async () => {
    const u = await newUser();
    await Promise.all([1, 2, 3].map(() => u.patch('/api/v1/me/profile', needsConsent)));
    expect(await prisma.consentRecord.count({ where: { userId: u.userId, type: 'NEEDS' } })).toBe(1);
  });
});

describe('Mot de passe', () => {
  const other = 'nouveaumotdepasse7';

  it('changer : ancien exigé, autres sessions coupées, session en cours gardée', async () => {
    const u = await newUser();
    const second = (await login(u, u.password)).body.accessToken as string;
    expect((await u.post('/api/v1/me/password', { currentPassword: 'faux', newPassword: other })).status).toBe(403);
    expect((await u.post('/api/v1/me/password', { currentPassword: u.password, newPassword: 'court' })).status).toBe(400);
    expect((await u.post('/api/v1/me/password', { currentPassword: u.password, newPassword: u.password })).body.error.code).toBe('same_password');
    expect((await u.post('/api/v1/me/password', { currentPassword: u.password, newPassword: other })).status).toBe(204);
    expect((await u.get('/api/v1/me/profile')).status).toBe(200);
    expect((await request(app).get('/api/v1/me/profile').set('authorization', `Bearer ${second}`)).status).toBe(401);
    expect((await login(u, u.password)).status).toBe(401);
    expect((await login(u, other)).status).toBe(200);
  });

  it('oublié : code du script, toutes les sessions coupées, un seul usage', async () => {
    const u = await newUser();
    const out = script('resetCode', u.email.toUpperCase());
    const code = out.match(/Code : (\S+)/)![1]!;
    expect(out).not.toContain(u.email);
    expect(JSON.stringify(await prisma.passwordResetCode.findMany({ where: { userId: u.userId } }))).not.toContain(code);
    expect((await reset({ email: u.email, code: code.toLowerCase(), newPassword: other })).status).toBe(204);
    expect((await u.get('/api/v1/me/profile')).status).toBe(401);
    expect((await request(app).post('/api/v1/auth/refresh').send({ refreshToken: u.refreshToken })).status).toBe(401);
    expect((await login(u, other)).status).toBe(200);
    expect((await reset({ email: u.email, code, newPassword: 'encoreunautre8' })).status).toBe(400);
    expect((await login(u, other)).status).toBe(200);
  });

  it('même réponse : compte inconnu, sans code, mauvais code, code périmé', async () => {
    const [none, wrong, expired] = [await newUser(), await newUser(), await newUser()];
    await createResetCode(wrong.userId);
    const { code } = await createResetCode(expired.userId);
    await prisma.passwordResetCode.updateMany({ where: { userId: expired.userId }, data: { expiresAt: new Date(Date.now() - 1) } });
    const answers = [];
    for (const b of [{ email: 'personne@test.invalid', code }, { email: none.email, code }, { email: wrong.email, code }, { email: expired.email, code }]) {
      const r = await reset({ ...b, newPassword: other });
      answers.push(JSON.stringify([r.status, r.body]));
    }
    expect(new Set(answers).size).toBe(1);
    expect(answers[0]).toContain('reset_invalid');
  });

  it('essais limités même en parallèle, puis le bon code est refusé ; deux envois du bon code : un seul passe', async () => {
    const u = await newUser();
    const { code } = await createResetCode(u.userId);
    await Promise.all(Array.from({ length: RESET_ATTEMPTS + 2 }, (_, i) => reset({ email: u.email, code: `FAUX-${i}`, newPassword: other })));
    expect((await prisma.passwordResetCode.findFirstOrThrow({ where: { userId: u.userId } })).attempts).toBe(RESET_ATTEMPTS);
    expect((await reset({ email: u.email, code, newPassword: other })).status).toBe(400);
    const v = await newUser();
    const good = (await createResetCode(v.userId)).code;
    const r = await Promise.all([reset({ email: v.email, code: good, newPassword: other }), reset({ email: v.email, code: good, newPassword: other })]);
    expect(r.map((x) => x.status).sort()).toEqual([204, 400]);
  });

  it('trop de demandes pour une même adresse : 429, que le compte existe ou non', async () => {
    const email = `inconnu-${Date.now()}@test.invalid`;
    const statuses = [];
    for (let i = 0; i < 11; i++) statuses.push((await reset({ email, code: 'x', newPassword: 'court' })).status);
    expect(statuses.at(-1)).toBe(429);
  });
});

describe('Export, purges et journaux', () => {
  it('export : ni modérateur, ni identifiant interne d’une autre personne', async () => {
    const [a, b, moderator] = [await newUser(), await newUser(), await newUser()];
    const place = await prisma.place.findFirstOrThrow();
    await a.post(`/api/v1/places/${place.id}/reports`, { type: 'OTHER', description: 'Porte lourde' });
    await prisma.report.updateMany({ where: { userId: a.userId }, data: { moderatorId: moderator.userId, status: 'RESOLVED' } });
    await prisma.obstacleReport.create({ data: { userId: a.userId, kind: 'OTHER', lat: 48, lon: 6, expiresAt: new Date(Date.now() + DAY), moderatorId: moderator.userId } });
    const id = async (u: TestUser, alias: string) => (await u.put('/api/v1/together/me', { alias, interests: [], discoverable: true, ...adultConsent })).body.id as string;
    const [idA, idB] = [await id(a, 'Export A'), await id(b, 'Export B')];
    await b.post('/api/v1/together/invitations', { profileId: idA });
    const link = (await a.get('/api/v1/together')).body.connections[0].id;
    await a.post(`/api/v1/together/connections/${link}/accept`);
    const group = (await a.post('/api/v1/together/groups', { clientId: '59850872-a7ec-42d2-b83c-89456791f5cb', name: 'Groupe export' })).body.id;
    await a.post(`/api/v1/together/groups/${group}/invitations`, { profileId: idB });
    await b.post(`/api/v1/together/groups/${group}/accept`);
    const body = (await a.get('/api/v1/me/export')).body;
    const text = JSON.stringify(body);
    expect(text).toContain('Porte lourde');
    expect(text).toContain('Export B');
    for (const hidden of [moderator.userId, b.userId, idB, 'moderatorId']) expect(text).not.toContain(hidden);
    expect(body.togetherGroups[0].members).toHaveLength(2);
  });

  it('purge : seulement ce qui est terminé depuis plus de 30 jours', async () => {
    const u = await newUser();
    const old = new Date(Date.now() - 31 * DAY), recent = new Date(Date.now() - 5 * DAY), future = new Date(Date.now() + DAY);
    const token = (n: string, data: object) => prisma.refreshToken.create({ data: { userId: u.userId, familyId: u.userId, tokenHash: `${u.userId}-${n}`, expiresAt: future, ...data } });
    await token('expirée', { expiresAt: old });
    await token('révoquée', { revokedAt: old });
    await token('récente', { revokedAt: recent });
    const share = (n: string, data: object) => prisma.shareLink.create({ data: { userId: u.userId, kind: 'PASS', tokenHash: `${u.userId}-${n}`, expiresAt: future, ...data } });
    await share('expiré', { expiresAt: old });
    await share('révoqué', { revokedAt: old });
    await share('actif', {});
    const { row } = await createInvite({ maxUses: 1, days: 1 });
    await prisma.invitation.update({ where: { id: row.id }, data: { expiresAt: old } });
    await createResetCode(u.userId);
    await prisma.passwordResetCode.updateMany({ where: { userId: u.userId }, data: { expiresAt: new Date(Date.now() - 2 * DAY) } });
    await purgeAccounts();
    expect((await prisma.refreshToken.findMany({ where: { userId: u.userId }, orderBy: { createdAt: 'asc' } })).map((t) => t.revokedAt !== null)).toEqual([false, true]);
    expect((await prisma.shareLink.findMany({ where: { userId: u.userId } })).map((s) => s.tokenHash)).toEqual([`${u.userId}-actif`]);
    expect(await prisma.invitation.count({ where: { id: row.id } })).toBe(0);
    expect(await prisma.passwordResetCode.count({ where: { userId: u.userId } })).toBe(0);
    expect((await u.get('/api/v1/me/profile')).status).toBe(200);
  });

  it('une erreur de la base n’écrit jamais les valeurs envoyées dans les journaux', async () => {
    const err = await prisma.user.create({ data: { email: 'secret@test.invalid', displayName: 1 } as never }).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(Error);
    expect(JSON.stringify(loggedError(err))).not.toContain('secret@test.invalid');
    expect(loggedError(err)).toMatchObject({ name: 'PrismaClientValidationError' });
    expect(loggedError(new Error('panne'))).toMatchObject({ name: 'Error', message: 'panne' });
  });
});
