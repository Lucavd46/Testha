import { generateKeyPairSync, randomUUID } from 'node:crypto';
import { createServer, type Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import jwt from 'jsonwebtoken';
import request from 'supertest';
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { parseServiceAccount, pushEnabled, setServiceAccount } from '../src/modules/push/fcm';
import { isQuiet, notifyUser, purgePushDevices, pushIdle } from '../src/modules/push/service';
import { launch } from '../src/modules/together/launch';
import { adultConsent, app, newUser, type TestUser } from './helpers';

/** Google est simulé : aucun appel réseau ne sort de ces tests, et la clé est fabriquée pour l'occasion. */
const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048, privateKeyEncoding: { type: 'pkcs8', format: 'pem' }, publicKeyEncoding: { type: 'spki', format: 'pem' } });
const key = JSON.stringify({ project_id: 'projet-fictif', client_email: 'test@projet-fictif.invalid', private_key: privateKey, token_uri: 'https://oauth2.googleapis.com/token' });

let sent: { url: string; auth: string; message: any }[] = [];
let tokenCalls: string[] = [];
let answer = () => new Response('{"name":"projects/projet-fictif/messages/1"}', { status: 200 });

beforeAll(() => {
  vi.stubGlobal('fetch', async (url: string, init: RequestInit) => {
    if (url === 'https://oauth2.googleapis.com/token') {
      tokenCalls.push(new URLSearchParams(init.body as string).get('assertion')!);
      return new Response('{"access_token":"jeton-fictif","expires_in":3600}', { status: 200 });
    }
    sent.push({ url, auth: (init.headers as Record<string, string>).authorization, message: JSON.parse(init.body as string).message });
    return answer();
  });
});
beforeEach(() => {
  sent = [];
  tokenCalls = [];
  answer = () => new Response('{}', { status: 200 });
  setServiceAccount(key);
});
afterEach(pushIdle);
afterAll(() => {
  setServiceAccount(undefined);
  vi.unstubAllGlobals();
});

const root = '/api/v1/together';
type M = TestUser & { pid: string; fid: string };
async function join(alias: string, push = true): Promise<M> {
  const u = await newUser();
  const r = await u.put(root + '/me', { alias, interests: [], ...adultConsent });
  expect(r.status).toBe(200);
  const fid = `fid-${randomUUID()}`;
  if (push) expect((await u.put('/api/v1/me/push', { fid, acceptGoogle: true })).status).toBe(204);
  return { ...u, pid: r.body.id, fid };
}
async function friends(a: M, b: M) {
  await a.post(root + '/invitations', { profileId: b.pid });
  // L'envoi part après la réponse : sans cette attente, une acceptation immédiate pouvait passer avant lui sur une machine chargée.
  await pushIdle();
  const c = (await b.get(root)).body.connections.find((x: any) => x.profile.id === a.pid);
  await b.post(`${root}/connections/${c.id}/accept`);
  await pushIdle();
  return c.id as string;
}
const write = async (u: M, connection: string, content = 'Rendez-vous chez le kiné à 15 h') => {
  const r = await u.post(`${root}/connections/${connection}/messages`, { clientId: randomUUID(), content });
  expect(r.status).toBe(200);
  await pushIdle();
};
const allPrefs = { messages: true, groupMessages: true, invitations: true, outings: true, polls: true, showDetails: true, quietStart: null, quietEnd: null };

describe('Accord et appareil', () => {
  it('serveur sans clé : indisponible, aucun enregistrement, aucun appel à Google', async () => {
    const [a, b] = [await join('Sans cle A'), await join('Sans cle B')];
    const c = await friends(a, b);
    sent = [];
    setServiceAccount(undefined);
    expect(pushEnabled()).toBe(false);
    expect((await a.get('/api/v1/me/push')).body.available).toBe(false);
    expect((await a.put('/api/v1/me/push', { fid: 'fid-0123456789', acceptGoogle: true })).status).toBe(409);
    await write(a, c);
    expect(sent).toEqual([]);
  });

  it('exige l’accord explicite et n’enregistre pas l’identifiant en clair', async () => {
    const u = await join('Accord', false);
    expect((await u.put('/api/v1/me/push', { fid: 'fid-0123456789' })).status).toBe(400);
    expect((await u.get('/api/v1/me/push')).body).toEqual({ available: true, active: false });
    const fid = `fid-${randomUUID()}`;
    expect((await u.put('/api/v1/me/push', { fid, acceptGoogle: true })).status).toBe(204);
    expect((await u.get('/api/v1/me/push')).body.active).toBe(true);
    const row = await prisma.pushDevice.findFirstOrThrow({ where: { userId: u.userId } });
    expect(JSON.stringify(row)).not.toContain(fid);
    const exported = (await u.get('/api/v1/me/export')).body.pushDevices;
    expect(exported).toHaveLength(1);
    expect(Object.keys(exported[0]).sort()).toEqual(['createdAt', 'sessionId']);
    expect((await u.del('/api/v1/me/push')).status).toBe(204);
    expect(await prisma.pushDevice.count({ where: { userId: u.userId } })).toBe(0);
  });

  it('la déconnexion et la suppression du compte retirent l’appareil', async () => {
    const [a, b] = [await join('Sortie A'), await join('Sortie B')];
    await request(app).post('/api/v1/auth/logout').send({ refreshToken: a.refreshToken });
    expect(await prisma.pushDevice.count({ where: { userId: a.userId } })).toBe(0);
    expect((await b.del('/api/v1/me', { password: b.password })).status).toBe(204);
    expect(await prisma.pushDevice.count({ where: { userId: b.userId } })).toBe(0);
  });

  it('un téléphone change de compte : l’ancien compte n’y envoie plus rien', async () => {
    const [a, b, other] = [await join('Telephone A'), await join('Telephone B', false), await join('Ami du tel', false)];
    const c = await friends(other, a);
    await b.put('/api/v1/me/push', { fid: a.fid, acceptGoogle: true });
    sent = [];
    await write(other, c);
    expect(sent).toEqual([]);
  });

  it('une session révoquée ailleurs ne reçoit plus rien, puis l’appareil est oublié', async () => {
    const [a, b] = [await join('Revoque A'), await join('Revoque B')];
    const c = await friends(a, b);
    await prisma.refreshToken.updateMany({ where: { userId: b.userId }, data: { revokedAt: new Date(), revokeReason: 'password_changed' } });
    sent = [];
    await write(a, c);
    expect(sent).toEqual([]);
    await purgePushDevices();
    expect(await prisma.pushDevice.count({ where: { userId: b.userId } })).toBe(0);
    expect(await prisma.pushDevice.count({ where: { userId: a.userId } })).toBe(1);
  });
});

describe('Envoi', () => {
  it('prévient l’autre personne, jamais l’auteur, sans rien de personnel, même avec les détails activés', async () => {
    const [a, b] = [await join('Pseudo secret'), await join('Destinataire')];
    const c = await friends(a, b);
    await b.put(root + '/notifications', allPrefs);
    sent = [];
    await write(a, c);
    expect(sent).toHaveLength(1);
    expect(sent[0].url).toBe('https://fcm.googleapis.com/v1/projects/projet-fictif/messages:send');
    expect(sent[0].auth).toBe('Bearer jeton-fictif');
    // Contenu complet : toute donnée ajoutée plus tard fera échouer ce test.
    expect(sent[0].message).toEqual({
      fid: b.fid,
      notification: { title: 'UNLIMITED', body: 'Du nouveau dans Together' },
      data: { 'unlimited_route': '/together' },
      android: { priority: 'HIGH', ttl: '86400s', collapse_key: 'together', notification: { channel_id: 'together', tag: 'together', visibility: 'PRIVATE' } },
    });
  });

  it('signe la demande de jeton et le réutilise', async () => {
    const [a, b] = [await join('Jeton A'), await join('Jeton B')];
    setServiceAccount(key);
    tokenCalls = [];
    const c = await friends(a, b);
    await write(a, c);
    expect(tokenCalls).toHaveLength(1);
    const claims = jwt.verify(tokenCalls[0], publicKey, { algorithms: ['RS256'], audience: 'https://oauth2.googleapis.com/token' }) as jwt.JwtPayload;
    expect(claims).toMatchObject({ iss: 'test@projet-fictif.invalid', scope: 'https://www.googleapis.com/auth/firebase.messaging' });
  });

  it('invitation, groupe, sondage et sortie ; un groupe coupé reste silencieux', async () => {
    const [a, b] = [await join('Groupe A'), await join('Groupe B')];
    await friends(a, b);
    expect(sent.map((s) => s.message.fid)).toEqual([b.fid]); // l'invitation
    const g = (await a.post(root + '/groups', { clientId: randomUUID(), name: 'Sorties du jeudi' })).body.id;
    sent = [];
    await a.post(`${root}/groups/${g}/invitations`, { profileId: b.pid });
    await pushIdle();
    expect(sent).toHaveLength(1);
    await b.post(`${root}/groups/${g}/accept`);
    const actions = [
      () => a.post(`${root}/groups/${g}/messages`, { clientId: randomUUID(), content: 'Bonjour' }),
      () => a.post(`${root}/groups/${g}/polls`, { clientId: randomUUID(), kind: 'ACTIVITY', title: 'On fait quoi ?', multiple: false, options: [{ label: 'Cinéma' }, { label: 'Musée' }] }),
      () => a.post(`${root}/groups/${g}/outings`, { clientId: randomUUID(), title: 'Cinéma', location: 'Centre', startAt: new Date(Date.now() + 86400_000).toISOString() }),
    ];
    for (const act of actions) {
      sent = [];
      expect((await act()).status).toBe(200);
      await pushIdle();
      expect(sent.map((s) => s.message.fid)).toEqual([b.fid]);
    }
    await b.put(`${root}/groups/${g}/preferences`, { muted: true });
    sent = [];
    await actions[2]();
    await pushIdle();
    expect(sent).toEqual([]);
  });

  it('respecte les préférences, les heures calmes et les blocages', async () => {
    const [a, b] = [await join('Calme A'), await join('Calme B')];
    const c = await friends(a, b);
    sent = [];
    await b.put(root + '/notifications', { ...allPrefs, messages: false });
    await write(a, c);
    // Toute la journée sauf une minute lointaine : calme, quelle que soit l'heure du test.
    const far = new Date(Date.now() - 12 * 3600_000).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit', timeZone: 'Europe/Paris' });
    const next = new Date(Date.now() - 12 * 3600_000 + 60_000).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit', timeZone: 'Europe/Paris' });
    await b.put(root + '/notifications', { ...allPrefs, quietStart: next, quietEnd: far });
    await write(a, c);
    expect(sent).toEqual([]);
    await b.put(root + '/notifications', allPrefs);
    await prisma.pushDevice.updateMany({ where: { userId: b.userId }, data: { notifiedAt: new Date(Date.now() - 120_000) } });
    await write(a, c);
    expect(sent).toHaveLength(1);
    // Groupe commun, puis blocage : plus aucune notification entre ces deux personnes.
    const g = (await a.post(root + '/groups', { clientId: randomUUID(), name: 'Avant blocage' })).body.id;
    await a.post(`${root}/groups/${g}/invitations`, { profileId: b.pid });
    await b.post(`${root}/groups/${g}/accept`);
    await pushIdle();
    sent = [];
    expect((await b.put(root + '/blocks', { profileId: a.pid })).status).toBe(204);
    await a.post(`${root}/groups/${g}/messages`, { clientId: randomUUID(), content: 'Tu es là ?' });
    await a.post(`${root}/connections/${c}/messages`, { clientId: randomUUID(), content: 'Réponds' });
    await pushIdle();
    expect(sent).toEqual([]);
  });

  it('accès suspendu, ou âge et règles à confirmer : rien n’est envoyé', async () => {
    const [a, b] = [await join('Suspendu A'), await join('Suspendu B')];
    const c = await friends(a, b);
    const suspension = await prisma.togetherSanction.create({ data: { userId: b.userId, kind: 'SUSPENSION', reason: 'SPAM', endsAt: new Date(Date.now() + 86400_000) } });
    sent = [];
    await write(a, c);
    expect(sent).toEqual([]);
    await prisma.togetherSanction.delete({ where: { id: suspension.id } });
    await prisma.togetherEligibility.delete({ where: { userId: b.userId } }); // âge et règles à confirmer
    await write(a, c);
    expect(sent).toEqual([]);
  });

  it('une rafale non lue ne sonne qu’une fois, une réponse lue puis suivie d’un message sonne de nouveau', async () => {
    const [a, b] = [await join('Rafale A'), await join('Rafale B')];
    const c = await friends(a, b);
    sent = [];
    for (let i = 0; i < 4; i++) await write(a, c, `Message ${i}`);
    expect(sent).toHaveLength(1);
    const thread = (await b.get(`${root}/connections/${c}/thread`)).body;
    await b.post(`${root}/connections/${c}/read`, { messageId: thread.messages[0].id });
    await write(a, c, 'Encore un');
    expect(sent).toHaveLength(2);
  });

  it('oublie un appareil disparu, garde un appareil si Google est en panne et réessaie ensuite', async () => {
    const [a, b] = [await join('Panne A'), await join('Panne B')];
    const c = await friends(a, b);
    answer = () => new Response('{}', { status: 503 });
    await write(a, c);
    expect(await prisma.pushDevice.count({ where: { userId: b.userId } })).toBe(1);
    // Projet mal réglé : 404 sans code « UNREGISTERED », l'appareil est conservé.
    answer = () => new Response('{"error":{"status":"NOT_FOUND"}}', { status: 404 });
    await prisma.pushDevice.updateMany({ where: { userId: b.userId }, data: { notifiedAt: new Date(Date.now() - 120_000) } });
    await write(a, c);
    expect(await prisma.pushDevice.count({ where: { userId: b.userId } })).toBe(1);
    answer = () => new Response('{"error":{"status":"NOT_FOUND","details":[{"errorCode":"UNREGISTERED"}]}}', { status: 404 });
    await write(a, c);
    expect(await prisma.pushDevice.count({ where: { userId: b.userId } })).toBe(0);
  });
});

/**
 * Fournisseur simulé sur un vrai serveur HTTP local : les deux adresses de Google y sont redirigées, avec le vrai `fetch`
 * (délais, coupures et corps de réponse réels). Aucun appel ne sort de la machine.
 */
describe('Fournisseur simulé par un serveur HTTP local', () => {
  type Reply = { status: number; body?: string; delay?: number; cut?: boolean };
  let server: Server;
  let received: { path: string; fid?: string }[] = [];
  let onToken: () => Promise<Reply> | Reply;
  let onSend: () => Promise<Reply> | Reply;
  let stubbed: typeof fetch;
  const good = { status: 200, body: '{"name":"projects/projet-fictif/messages/1"}' };
  const goodToken = { status: 200, body: '{"access_token":"jeton-local","expires_in":3600}' };
  const sends = () => received.filter((r) => r.path.endsWith('messages:send'));

  beforeAll(async () => {
    server = createServer((req, res) => {
      let raw = '';
      req.on('data', (d) => { raw += d; });
      req.on('end', async () => {
        const isToken = req.url === '/token';
        received.push({ path: req.url!, ...(isToken ? {} : { fid: JSON.parse(raw).message.fid }) });
        const r = await (isToken ? onToken() : onSend());
        if (r.cut) return void req.socket.destroy();
        setTimeout(() => { res.writeHead(r.status, { 'content-type': 'application/json' }); res.end(r.body ?? '{}'); }, r.delay ?? 0);
      });
    });
    await new Promise<void>((r) => server.listen(0, '127.0.0.1', r));
    const local = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
    stubbed = globalThis.fetch;
    vi.unstubAllGlobals();
    const real = globalThis.fetch;
    vi.stubGlobal('fetch', (url: string, init: RequestInit) => {
      const u = new URL(url);
      if (!['oauth2.googleapis.com', 'fcm.googleapis.com'].includes(u.host)) throw new Error(`adresse imprévue : ${u.host}`);
      return real(local + u.pathname, init);
    });
  });
  beforeEach(() => { received = []; onToken = () => goodToken; onSend = () => good; });
  afterAll(async () => {
    vi.stubGlobal('fetch', stubbed);
    server.closeAllConnections();
    await new Promise((r) => server.close(r));
  });
  const device = (u: M) => prisma.pushDevice.findFirst({ where: { userId: u.userId } });
  /** Deux contacts, prêts à recevoir une nouvelle notification, jeton d'accès oublié. */
  async function ready(name: string, delay?: number) {
    const [a, b] = [await join(`${name} A`, false), await join(`${name} B`)];
    const c = await friends(a, b);
    // Dernière annonce il y a deux minutes : la règle « une par minute en rafale » ne masque pas les reprises.
    await prisma.pushDevice.updateMany({ where: { userId: b.userId }, data: { notifiedAt: new Date(Date.now() - 120_000) } });
    received = [];
    setServiceAccount(key, delay);
    return { a, b, c };
  }

  it('succès : un jeton, un envoi, au bon appareil', async () => {
    const { a, b, c } = await ready('Local');
    await write(a, c);
    expect(received).toEqual([{ path: '/token' }, { path: '/v1/projects/projet-fictif/messages:send', fid: b.fid }]);
  });

  it('jeton d’appareil périmé : oublié, et le message reste bien envoyé dans l’application', async () => {
    const { a, b, c } = await ready('Perime');
    onSend = () => ({ status: 404, body: '{"error":{"details":[{"errorCode":"UNREGISTERED"}]}}' });
    await write(a, c);
    expect(await device(b)).toBeNull();
    expect((await b.get(`${root}/connections/${c}/thread`)).body.messages).toHaveLength(1);
  });

  it('clé refusée, puis accès expiré : appareil gardé, nouvelle demande de jeton, reprise ensuite', async () => {
    const { a, b, c } = await ready('Cle');
    const before = (await device(b))!.notifiedAt;
    onToken = () => ({ status: 400, body: '{"error":"invalid_grant"}' });
    await write(a, c, 'Un');
    expect(sends()).toEqual([]);
    onToken = () => goodToken;
    onSend = () => ({ status: 401 });
    await write(a, c, 'Deux');
    expect((await device(b))!.notifiedAt).toEqual(before);
    onSend = () => good;
    received = [];
    await write(a, c, 'Trois');
    expect(received.map((r) => r.path)).toEqual(['/token', '/v1/projects/projet-fictif/messages:send']);
  });

  it('panne et coupure : l’action de la personne réussit, la nouveauté suivante est annoncée', async () => {
    const { a, b, c } = await ready('Coupure');
    const before = (await device(b))!.notifiedAt;
    for (const r of [{ status: 500 }, { status: 503 }, { status: 200, cut: true }]) {
      onSend = () => r;
      await write(a, c);
      expect((await device(b))!.notifiedAt).toEqual(before);
    }
    expect(sends()).toHaveLength(3);
    onSend = () => good;
    received = [];
    await write(a, c);
    expect(sends()).toHaveLength(1);
  });

  it('lenteur : la réponse à la personne n’attend pas Google, et l’envoi est abandonné après le délai', async () => {
    const { a, b, c } = await ready('Lenteur', 300);
    const before = (await device(b))!.notifiedAt;
    let release!: () => void;
    const held = new Promise<void>((r) => { release = r; });
    onSend = async () => { await held; return good; };
    // Google ne répond jamais avant `release` : cette réponse prouve que l'action ne l'attend pas.
    expect((await a.post(`${root}/connections/${c}/messages`, { clientId: randomUUID(), content: 'Bonjour' })).status).toBe(200);
    await pushIdle();
    release();
    expect(sends()).toHaveLength(1);
    expect((await device(b))!.notifiedAt).toEqual(before);
  });

  it('doublon : le même message renvoyé (réseau instable) n’annonce rien de plus', async () => {
    const { a, c } = await ready('Doublon');
    const body = { clientId: randomUUID(), content: 'Une seule fois' };
    await Promise.all([1, 2, 3].map(() => a.post(`${root}/connections/${c}/messages`, body)));
    await pushIdle();
    expect((await a.post(`${root}/connections/${c}/messages`, body)).status).toBe(200);
    await pushIdle();
    expect(sends()).toHaveLength(1);
  });

  it.each([
    ['blocage', async (b: M, a: M) => { expect((await b.put(root + '/blocks', { profileId: a.pid })).status).toBe(204); }],
    ['déconnexion', async (b: M) => { await request(app).post('/api/v1/auth/logout').send({ refreshToken: b.refreshToken }); }],
    ['suspension', async (b: M) => { await prisma.togetherSanction.create({ data: { userId: b.userId, kind: 'SUSPENSION', reason: 'SPAM', endsAt: new Date(Date.now() + 86400_000) } }); }],
  ])('%s pendant la préparation de l’envoi : rien ne part', async (_name, act) => {
    const { a, b, c } = await ready('File');
    // Google répond au jeton seulement après l'action : la notification est alors déjà en file.
    onToken = async () => { await act(b, a); return goodToken; };
    await write(a, c);
    expect(received.map((r) => r.path)).toEqual(['/token']);
  });

  it('interrupteur fermé : rien ne part', async () => {
    const { a, b, c } = await ready('Interrupteur');
    await prisma.togetherMessage.create({ data: { connectionId: c, senderId: a.pid, clientId: randomUUID(), content: 'En attente' } });
    launch.enabled = false;
    try { await notifyUser(b.userId); } finally { launch.enabled = true; }
    expect(received).toEqual([]);
    await notifyUser(b.userId);
    expect(sends()).toHaveLength(1);
  });
});

describe('Réglages', () => {
  it('heures calmes : passe minuit et suit le fuseau de la personne', () => {
    const q = { quietStart: '22:00', quietEnd: '08:00' };
    expect(isQuiet(q, new Date('2026-12-25T22:30:00Z'), 'Europe/Paris')).toBe(true);
    expect(isQuiet(q, new Date('2026-12-25T07:30:00Z'), 'Europe/Paris')).toBe(false);
    expect(isQuiet(q, new Date('2026-12-25T07:30:00Z'), 'America/Martinique')).toBe(true);
    expect(isQuiet({ quietStart: null, quietEnd: null }, new Date(), 'Europe/Paris')).toBe(false);
  });

  it('clé : JSON ou base64 ; illisible ou détournée = désactivée', () => {
    expect(parseServiceAccount(Buffer.from(key).toString('base64'))?.project_id).toBe('projet-fictif');
    expect(parseServiceAccount('')).toBeNull();
    expect(parseServiceAccount('pas une clé')).toBeNull();
    expect(parseServiceAccount(key.replace('oauth2.googleapis.com', 'ailleurs.invalid'))).toBeNull();
  });
});
