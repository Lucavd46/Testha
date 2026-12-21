import { readFileSync } from 'node:fs';
import { beforeAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { config } from '../src/config';
import { DEFAULT_EVENTS, importEvents, type EventsSnapshot } from '../src/importers/events';
import { newUser } from './helpers';

const day = (n: number, h = 20) => {
  const d = new Date(Date.now() + n * 86400_000);
  d.setHours(h, 0, 0, 0);
  return d;
};
const tag = `T${Date.now()}`;
let concertId = '';
let pastId = '';
let demoId = '';

beforeAll(async () => {
  const base = { source: 'test', license: 'test', types: ['Concert', 'Musique'], city: 'Nancy', lat: 48.6930, lon: 6.1794, allDay: false };
  concertId = (
    await prisma.cultureEvent.create({
      data: { ...base, sourceId: `${tag}-1`, title: `Concert ${tag} Blues Quartet`, startDate: day(5), endDate: day(5, 22), venueName: 'Salle test', phone: '03 00 00 00 00', website: 'https://example.org' },
    })
  ).id;
  for (let i = 0; i < 4; i++) {
    await prisma.cultureEvent.create({ data: { ...base, sourceId: `${tag}-p${i}`, title: `Pagination ${tag} ${i}`, types: ['Théâtre'], city: 'Vandœuvre-lès-Nancy', startDate: day(10 + i) } });
  }
  pastId = (await prisma.cultureEvent.create({ data: { ...base, sourceId: `${tag}-past`, title: `Passé ${tag}`, startDate: day(-3), endDate: day(-3, 22) } })).id;
  demoId = (await prisma.cultureEvent.create({ data: { ...base, sourceId: `${tag}-demo`, title: `Démo ${tag}`, startDate: day(6), isDemo: true } })).id;
});

describe('Freedom Night — recherche et fiches', () => {
  it('recherche par artiste, ville, genre, dates, avec pagination', async () => {
    const u = await newUser();
    const byArtist = await u.get(`/api/v1/events?q=${encodeURIComponent(`${tag} Blues`)}`);
    expect(byArtist.body.items.map((e: any) => e.id)).toEqual([concertId]);
    const byCityGenre = await u.get(`/api/v1/events?q=${tag}&city=${encodeURIComponent('Vandœuvre-lès-Nancy')}&genre=${encodeURIComponent('Théâtre')}&pageSize=3`);
    expect(byCityGenre.body.total).toBe(4);
    expect(byCityGenre.body.items).toHaveLength(3);
    expect(byCityGenre.body.hasMore).toBe(true);
    const page2 = await u.get(`/api/v1/events?q=${tag}&city=${encodeURIComponent('Vandœuvre-lès-Nancy')}&pageSize=3&page=2`);
    expect(page2.body.items).toHaveLength(1);
    const range = await u.get(`/api/v1/events?q=${tag}&from=${day(9, 0).toISOString()}&to=${day(11, 23).toISOString()}`);
    expect(range.body.items.every((e: any) => e.title.startsWith('Pagination'))).toBe(true);
    expect(range.body.total).toBe(2);
    // Événement passé exclu, y compris en accès direct à la recherche.
    expect((await u.get(`/api/v1/events?q=${encodeURIComponent(`Passé ${tag}`)}`)).body.total).toBe(0);
    void pastId;
  });

  it('fiche : sources, contacts, accessibilité et billets jamais inventés', async () => {
    const u = await newUser();
    const r = await u.get(`/api/v1/events/${concertId}`);
    expect(r.status).toBe(200);
    expect(r.body.bookingUrl).toBeNull();
    expect(r.body.priceText).toBeNull();
    expect(r.body.accessibility.status).toBe('not_published');
    expect(r.body.accessibility.advice).toMatch(/non communiqué/);
    expect(r.body.ticketAvailability.status).toBe('unknown');
    expect(r.body.contacts.phone).toBe('03 00 00 00 00');
    expect(r.body.provenance.source).toBe('test');
  });

  it('données fictives exclues en production', async () => {
    const u = await newUser();
    const prev = config.SHOW_DEMO_DATA;
    (config as { SHOW_DEMO_DATA: boolean }).SHOW_DEMO_DATA = false;
    try {
      expect((await u.get(`/api/v1/events?q=${encodeURIComponent(`Démo ${tag}`)}`)).body.total).toBe(0);
      expect((await u.get(`/api/v1/events/${demoId}`)).status).toBe(404);
      expect((await u.put(`/api/v1/events/${demoId}/favorite`)).status).toBe(404);
      expect((await u.post('/api/v1/planner/plans', { cultureEventId: demoId })).status).toBe(404);
    } finally {
      (config as { SHOW_DEMO_DATA: boolean }).SHOW_DEMO_DATA = prev;
    }
  });

  it('favoris isolés par compte', async () => {
    const a = await newUser();
    const b = await newUser();
    expect((await a.put(`/api/v1/events/${concertId}/favorite`)).status).toBe(204);
    expect((await a.get('/api/v1/events/favorites')).body.items.map((e: any) => e.id)).toContain(concertId);
    expect((await b.get('/api/v1/events/favorites')).body.items).toHaveLength(0);
    expect((await b.get(`/api/v1/events/${concertId}`)).body.favorite).toBe(false);
    expect((await a.del(`/api/v1/events/${concertId}/favorite`)).status).toBe(204);
    expect((await a.get('/api/v1/events/favorites')).body.items).toHaveLength(0);
  });
});

describe('« Organiser ma sortie » → Freedom Planner', () => {
  it('crée un brouillon fidèle à l’événement, validable, sans réservation', async () => {
    const u = await newUser();
    const r = await u.post('/api/v1/planner/plans', { cultureEventId: concertId });
    expect(r.status).toBe(201);
    const c = r.body.content;
    expect(c.cultureEvent.id).toBe(concertId);
    expect(c.place.virtualVenue).toBe(true);
    expect(new Date(c.window.start).getTime()).toBe(day(5).getTime());
    const tickets = c.steps.find((s: any) => s.id === 'tickets');
    expect(tickets.details.join(' ')).toMatch(/Aucun lien de réservation publié/);
    expect(tickets.details.join(' ')).toMatch(/non vérifiée/);
    const access = c.steps.find((s: any) => s.id === 'accessibility');
    expect(access.details.join(' ')).toMatch(/non communiquée/);
    // Le lieu ne peut pas être remplacé dans un plan d'événement.
    const other = await prisma.place.findFirstOrThrow({ where: { isDemo: true } });
    expect((await u.post(`/api/v1/planner/plans/${r.body.id}/replan`, { placeId: other.id })).status).toBe(409);
    const conf = await u.post(`/api/v1/planner/plans/${r.body.id}/confirm`, { acknowledgeWarnings: true });
    expect(conf.status).toBe(200);
    expect(conf.body.status).toBe('CONFIRMED');
    const events = await prisma.calendarEvent.findMany({ where: { planId: r.body.id } });
    expect(events.some((e) => e.category === 'OUTING')).toBe(true);
  });

  it('événement passé ou inconnu : refusé', async () => {
    const u = await newUser();
    expect((await u.post('/api/v1/planner/plans', { cultureEventId: pastId })).status).toBe(404);
    expect((await u.post('/api/v1/planner/plans', { cultureEventId: '00000000-0000-4000-8000-000000000000' })).status).toBe(404);
  });
});

describe('Instantané réel DATAtourisme', () => {
  it('import idempotent, sans lien de réservation ni accessibilité inventés', async () => {
    const snap = JSON.parse(readFileSync(DEFAULT_EVENTS, 'utf8')) as EventsSnapshot;
    expect(snap.meta.license).toMatch(/Licence Ouverte/);
    expect(snap.events.length).toBeGreaterThan(50);
    const first = await importEvents(snap);
    const second = await importEvents(snap);
    expect(second.created).toBe(0);
    expect(second.updated).toBe(first.created + first.updated);
    const rows = await prisma.cultureEvent.findMany({ where: { source: 'datatourisme' } });
    expect(rows.length).toBe(snap.events.length);
    expect(rows.every((e) => e.bookingUrl === null && e.accessibilityText === null && !e.isDemo)).toBe(true);
    // Chaque tarif importé figure tel quel dans l'instantané.
    for (const e of rows.filter((x) => x.priceText)) expect(snap.events.find((s) => s.sourceId === e.sourceId)!.priceText).toBe(e.priceText);
    // Une place publique n'est jamais liée à un établissement homonyme.
    const squares = rows.filter((e) => /^place\s/i.test(e.venueName ?? ''));
    expect(squares.every((e) => e.placeId === null)).toBe(true);
  });
});
