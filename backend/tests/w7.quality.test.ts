import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { Prisma } from '@prisma/client';
import { prisma } from '../src/lib/prisma';
import { knownCities, searchPlaces } from '../src/modules/places/service';
import { buildIcs, parseIcs } from '../src/modules/life/ics';
import type { AgendaItem } from '../src/modules/life/agenda';
import { isConflict } from '../src/modules/together/core';
import { adultConsent, app, newUser, type TestUser } from './helpers';

// Vague 7 : sauf mention contraire, chaque test ci-dessous échouait avant la correction correspondante (docs/PERFORMANCES_V7.md).

describe('Recherche de lieux dans une grande ville', () => {
  const city = `Grandville ${randomUUID().slice(0, 8)}`;
  const place = (name: string, i: number) => ({ id: randomUUID(), name, city, category: 'RESTAURANT' as const, address: `${i} rue des Essais`, latitude: 10 + i / 1e5, longitude: 10, isDemo: false });
  const needs = { accessNeeds: ['step_free_entrance' as const, 'accessible_toilet' as const], essentialNeeds: null, minDoorWidthCm: null };
  const best = place('Zénith du Test', 2100);

  beforeAll(async () => {
    // 2 100 lieux sans information, puis le seul lieu vérifié, enregistré en dernier.
    await prisma.place.createMany({ data: Array.from({ length: 2100 }, (_, i) => place('Même nom', i)) });
    await prisma.place.create({
      data: {
        ...best,
        attributes: { create: ['ENTRANCE_STEP_FREE', 'ACCESSIBLE_TOILET'].map((key) => ({ key: key as 'ELEVATOR', value: 'yes', status: 'VERIFIED' as const, verifiedAt: new Date() })) },
      },
    });
  });
  afterAll(() => prisma.place.deleteMany({ where: { city } }));

  it('compte tous les lieux et classe le meilleur en premier, au-delà de 2 000 résultats', async () => {
    const r = await searchPlaces({ city, limit: 5 }, needs);
    expect(r.total).toBe(2101);
    expect(r.items[0]).toMatchObject({ id: best.id, compatible: true, accessLevel: 'verified_accessible' });
  });

  it('ne répète ni n’oublie aucun lieu d’une page à l’autre, même à nom égal', async () => {
    const ids: string[] = [];
    for (let offset = 0; offset < 2101; offset += 200) ids.push(...(await searchPlaces({ city, limit: 200, offset }, needs)).items.map((p) => p.id));
    expect(new Set(ids).size).toBe(2101);
  });

  it('cherche « % » et « _ » comme des caractères ordinaires', async () => {
    expect((await searchPlaces({ city, q: '%' })).total).toBe(0);
    expect((await searchPlaces({ city, q: 'zénith' })).total).toBe(1);
  });

  it('propose les noms de ville les plus longs d’abord (« Lyon » ne masque pas « Métropole de Lyon »)', async () => {
    const cities = await knownCities();
    expect(cities).toContain(city);
    expect(cities.map((c) => c.length)).toEqual(cities.map((c) => c.length).sort((a, b) => b - a));
    expect(new Set(cities).size).toBe(cities.length);
  });
});

describe('Erreurs et réponses', () => {
  it('importe un calendrier de plus de 100 ko, comme la route l’annonce', async () => {
    const u = await newUser();
    const events = Array.from({ length: 900 }, (_, i) => `BEGIN:VEVENT\r\nUID:gros-${i}\r\nDTSTART:20270105T090000Z\r\nDTEND:20270105T100000Z\r\nSUMMARY:Rendez-vous numéro ${i} ${'x'.repeat(40)}\r\nEND:VEVENT`);
    const ics = `BEGIN:VCALENDAR\r\n${events.join('\r\n')}\r\nEND:VCALENDAR`;
    expect(ics.length).toBeGreaterThan(110_000);
    const r = await u.post('/api/v1/life/import/ics', { ics, dryRun: true });
    expect(r.status).toBe(200);
    expect(r.body.toImport).toBe(500);
  });

  it('répond 413 ou 400, et non 500, à une demande trop volumineuse ou mal formée', async () => {
    const u = await newUser();
    const big = await u.post('/api/v1/calendar', { notes: 'x'.repeat(150_000) });
    expect([big.status, big.body.error.code]).toEqual([413, 'too_large']);
    const bad = await u.get('/api/v1/places/%E0%A4%A');
    expect([bad.status, bad.body.error.code]).toEqual([400, 'bad_request']);
  });

  it('un double appui sur « Créer mon compte » donne un compte et une réponse claire', async () => {
    const email = `double${Date.now()}@test.invalid`;
    const outcomes = await Promise.all([1, 2, 3].map(() => newUser({ email }).then(() => 'créé', (e: Error) => e.message)));
    expect(outcomes.filter((o) => o === 'créé')).toHaveLength(1);
    for (const o of outcomes.filter((o) => o !== 'créé')) expect(o).toMatch(/409.*email_taken/);
  });

  it('compresse les grandes réponses JSON si le téléphone l’accepte, sans en changer le contenu', async () => {
    const u = await newUser();
    const server = http.createServer(app).listen(0);
    const read = (encoding: string) => new Promise<{ bytes: number; headers: http.IncomingHttpHeaders }>((resolve, reject) => {
      http.get({ port: (server.address() as AddressInfo).port, path: '/api/v1/admin/guide', headers: { authorization: `Bearer ${u.token}`, 'accept-encoding': encoding } }, (res) => {
        let bytes = 0;
        res.on('data', (c: Buffer) => (bytes += c.length)).on('end', () => resolve({ bytes, headers: res.headers }));
      }).on('error', reject);
    });
    try {
      const [plain, small] = [await read('identity'), await read('gzip')];
      expect(plain.headers['content-encoding']).toBeUndefined();
      expect(small.headers).toMatchObject({ 'content-encoding': 'gzip', 'content-type': 'application/json; charset=utf-8' });
      expect(small.headers.vary).toContain('Accept-Encoding');
      expect(small.bytes).toBeLessThan(plain.bytes / 2);
    } finally {
      server.close();
    }
    expect((await u.get('/api/v1/admin/guide')).body.items.length).toBeGreaterThan(0);
  });
});

describe('Calendriers iCalendar', () => {
  const parse = (...lines: string[]) => parseIcs(['BEGIN:VCALENDAR', 'BEGIN:VEVENT', 'UID:vrai', 'DTSTART:20270105T090000Z', ...lines, 'END:VEVENT', 'END:VCALENDAR'].join('\r\n'), (d) => d).events[0];

  it('lit la durée quand la fin n’est pas donnée', () => {
    expect(parse('DURATION:PT2H30M', 'SUMMARY:Kiné').endAt.toISOString()).toBe('2027-01-05T11:30:00.000Z');
    expect(parse('SUMMARY:Sans durée').endAt.toISOString()).toBe('2027-01-05T10:00:00.000Z');
  });

  it('ne prend pas le titre ni l’identifiant d’une alarme pour ceux du rendez-vous', () => {
    const e = parse('SUMMARY:Dentiste', 'BEGIN:VALARM', 'ACTION:EMAIL', 'UID:alarme', 'SUMMARY:Alarm notification', 'DURATION:PT5M', 'END:VALARM', 'LOCATION:Lyon');
    expect(e).toMatchObject({ title: 'Dentiste', uid: 'vrai', location: 'Lyon' });
    expect(e.endAt.toISOString()).toBe('2027-01-05T10:00:00.000Z');
  });

  it('garde les barres obliques et les emojis après un aller-retour', () => {
    for (const title of ['Dossier C:\\notes', ...Array.from({ length: 6 }, (_, i) => `${'a'.repeat(60 + i)}🎉🎉🎉`)]) {
      const item = { id: 'x', kind: 'event', title, startAt: new Date('2027-01-05T09:00:00Z'), endAt: new Date('2027-01-05T10:00:00Z') } as AgendaItem;
      expect(parseIcs(buildIcs([item], { name: 'n', detail: 'titles' }), (d) => d).events[0].title).toBe(title);
    }
  });
});

describe('Together, actions simultanées', () => {
  async function befriend(a: TestUser, b: TestUser) {
    await a.put('/api/v1/together/me', { alias: 'Essai A', ...adultConsent });
    const { body } = await b.put('/api/v1/together/me', { alias: 'Essai B', ...adultConsent });
    await a.post('/api/v1/together/invitations', { profileId: body.id });
    const id = (await b.get('/api/v1/together')).body.connections[0].id as string;
    await b.post(`/api/v1/together/connections/${id}/accept`);
    return id;
  }

  it('un message envoyé pendant un blocage ne survit jamais au blocage (contrôle : réussissait déjà avant)', async () => {
    for (let i = 0; i < 5; i++) {
      const [a, b] = [await newUser(), await newUser()];
      const link = await befriend(a, b);
      const profileId = (await a.get('/api/v1/together')).body.me.id;
      const send = () => a.post(`/api/v1/together/connections/${link}/messages`, { clientId: randomUUID(), content: 'Bonjour' });
      const [, block, ...sent] = await Promise.all([send(), b.put('/api/v1/together/blocks', { profileId }), send(), send()]);
      expect(block.status).toBe(204);
      for (const r of sent) expect([200, 404]).toContain(r.status);
      expect((await send()).status).toBe(404);
      expect(await prisma.togetherMessage.count({ where: { connectionId: link } })).toBe(0);
    }
  }, 60_000);

  it('deux envois simultanés du même message n’en créent qu’un (contrôle : réussissait déjà avant)', async () => {
    const [a, b] = [await newUser(), await newUser()];
    const link = await befriend(a, b);
    const body = { clientId: randomUUID(), content: 'Bonjour' };
    const r = await Promise.all([1, 2, 3].map(() => a.post(`/api/v1/together/connections/${link}/messages`, body)));
    expect(r.map((x) => x.status)).toEqual([200, 200, 200]);
    expect(new Set(r.map((x) => x.body.id)).size).toBe(1);
  });

  it('reconnaît un conflit signalé par une requête SQL directe (rendu en erreur 500 auparavant)', async () => {
    const u = await newUser();
    const bump = (hold: Promise<unknown>, read: () => void) => prisma.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT "id" FROM "User" WHERE "id" = ${u.userId}`;
      read();
      await hold;
      await tx.$queryRaw`UPDATE "User" SET "displayName" = "displayName" WHERE "id" = ${u.userId} RETURNING "id"`;
    }, { isolationLevel: Prisma.TransactionIsolationLevel.Serializable });
    let readB = () => {};
    const bRead = new Promise<void>((r) => (readB = r));
    const a = bump(bRead, () => {});
    const b = bump(a, readB);
    await a;
    const error = await b.catch((e: unknown) => e);
    expect(error).toMatchObject({ code: 'P2010' });
    expect(isConflict(error)).toBe(true);
  });

  it('des conversations sans rapport ne se bloquent pas entre elles', async () => {
    const pairs: [TestUser, TestUser][] = [];
    const links: string[] = [];
    for (let i = 0; i < 12; i++) {
      const [a, b] = [await newUser(), await newUser()];
      pairs.push([a, b]);
      links.push(await befriend(a, b));
    }
    const statuses = await Promise.all(pairs.flatMap((pair, i) => pair.map(async (u) => {
      const out: number[] = [];
      for (let k = 0; k < 6; k++) {
        out.push((await u.post(`/api/v1/together/connections/${links[i]}/messages`, { clientId: randomUUID(), content: 'Bonjour' })).status);
        out.push((await u.get('/api/v1/together')).status);
      }
      return out;
    })));
    expect(statuses.flat().filter((s) => s !== 200)).toEqual([]);
  }, 60_000);

  it('la liste des groupes, lue en une fois, garde ses informations (contrôle : réussissait déjà avant)', async () => {
    const u = await newUser();
    await u.put('/api/v1/together/me', { alias: 'Essai groupes', ...adultConsent });
    const add = async (name: string) => (await u.post('/api/v1/together/groups', { clientId: randomUUID(), name })).body.id as string;
    const first = await add('Premier');
    await add('Second');
    const at = (d: number) => new Date(Date.now() + d * 86400_000).toISOString();
    for (const [title, d] of [['Plus tard', 9], ['Bientôt', 3]] as const) await u.post(`/api/v1/together/groups/${first}/outings`, { clientId: randomUUID(), title, location: 'Parc', startAt: at(d) });
    await u.post(`/api/v1/together/groups/${first}/polls`, { clientId: randomUUID(), kind: 'ACTIVITY', title: 'Que faire ?', multiple: true, options: [{ label: 'Cinéma' }, { label: 'Musée' }] });
    const items = (await u.get('/api/v1/together/groups')).body.items as { name: string; openPolls: number; nextOuting: { title: string } | null; memberCount: number }[];
    expect(items.map((g) => [g.name, g.nextOuting?.title ?? null, g.openPolls, g.memberCount])).toEqual([['Second', null, 0, 1], ['Premier', 'Bientôt', 1, 1]]);
  });
});
