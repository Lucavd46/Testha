import { randomUUID } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { evaluate, hopsOf, type Item, type TripContent } from '../src/modules/trips/calc';
import { relink } from '../src/modules/trips/service';
import { newUser, needsConsent, type TestUser } from './helpers';

/**
 * F19 « Préparer un week-end dans une autre ville » : recette Nancy–Lyon du fichier de vagues.
 * Trains, hôtel, adresses, numéros et références ENTIÈREMENT FICTIFS. Vendredi 15 au dimanche 17 janvier 2027.
 */
const TZ = 'Europe/Paris';
const FRI = '2027-01-15', SAT = '2027-01-16', SUN = '2027-01-17';
const base = { address: null, lat: null, lon: null, contact: null, note: null, travelMinutes: 20, fixed: false, booking: null };
const train = { ...base, kind: 'leg' as const, title: 'Train Nancy–Lyon', date: FRI, direction: 'out' as const, from: 'Gare fictive de Nancy', to: 'Gare fictive de Lyon', mode: 'TRAIN' as const, start: '14:00', endDate: FRI, end: '19:05', travelMinutes: 30, booking: { state: 'booked' as const, ref: 'ABCD42' } };
const hotel = { ...base, kind: 'stay' as const, title: 'Hôtel Fictif', date: FRI, start: '15:00', until: '22:00', endDate: SUN, end: '11:00', address: '1 rue Fictive', contact: { name: 'Accueil fictif', phone: '+33 4 00 00 00 00' }, booking: { state: 'booked' as const, ref: 'HOTEL-9917' } };
const museum = { ...base, kind: 'activity' as const, title: 'Musée Fictif', date: SAT, start: '14:00', end: '16:00' };
const back = { ...base, kind: 'leg' as const, title: 'Train Lyon–Nancy', date: SUN, direction: 'back' as const, from: 'Gare fictive de Lyon', to: 'Gare fictive de Nancy', mode: 'TRAIN' as const, start: '15:00', endDate: SUN, end: '20:10', booking: { state: 'booked' as const, ref: 'RETOUR7' } };

const make = (items: object[], o: Partial<TripContent> = {}): TripContent => {
  const c: TripContent = { startsOn: FRI, endsOn: SUN, homeMinutes: 25, marginMinutes: 15, inCalendar: false, items: items.map((i) => ({ id: randomUUID(), ...i })) as Item[], links: [], ...o };
  return relink(c, TZ, (h) => ({ minutes: h.said, basis: h.said == null ? 'unknown' : 'declared', text: null })).content;
};
const codes = (c: TripContent) => evaluate(c, TZ).issues.map((i) => i.code);
const steps = (c: TripContent) => evaluate(c, TZ).days.map((d) => d.steps.map((s) => [s.kind, s.startAt && new Date(s.startAt).toISOString().slice(11, 16)]));

describe('F19 — calcul', () => {
  it('vendredi, samedi, dimanche : clés à l’arrivée, retour à l’hôtel, retour final chez soi', () => {
    const c = make([train, hotel, museum, back]);
    expect(codes(c)).toEqual([]);
    // Heures universelles : Paris moins une heure.
    expect(steps(c)).toEqual([
      [['leave_home', '12:15'], ['item', '13:00'], ['check_in', '18:25']],
      [['item', '13:00'], ['to_stay', '15:00']],
      [['check_out', null], ['item', '14:00'], ['home', '19:35']],
    ]);
  });
  it('ce qui manque est dit : nuit, trajet, retour, durée ; rien n’est compté à zéro', () => {
    expect(codes(make([train, back]))).toEqual(['no_stay', 'no_stay']);
    expect(codes(make([train, hotel]))).toEqual(['no_return']);
    expect(codes(make([hotel, back]))).toContain('no_outbound');
    const unknown = make([train, { ...hotel, travelMinutes: null, until: null }, museum, back], { homeMinutes: null });
    expect(codes(unknown)).toEqual(expect.arrayContaining(['travel_unknown', 'keys_unknown', 'home_unknown']));
    expect(evaluate(unknown, TZ).home).toBeNull();
    expect(codes(make([{ ...train, start: '22:00', endDate: SAT, end: '07:00' }, { ...hotel, date: SAT }, back]))).not.toContain('no_stay');
  });
  it('clés : après l’heure limite, y compris quand elle est après minuit', () => {
    const late = make([{ ...train, start: '17:00', end: '22:10' }, hotel, back]);
    expect(evaluate(late, TZ).issues[0]).toMatchObject({ code: 'keys_late', level: 'blocking', text: 'Arrivée à « Hôtel Fictif » vers 22 h 30, après la dernière heure pour les clés (22 h 00).' });
    expect(codes(make([{ ...train, start: '17:00', end: '22:10' }, { ...hotel, until: '00:30' }, back]))).toEqual([]);
    // Trajet inconnu mais train arrivé trop tard : c'est sûr quand même.
    expect(codes(make([{ ...train, start: '17:00', end: '22:10' }, { ...hotel, travelMinutes: null }, back]))).toContain('keys_late');
  });
  it('plusieurs lieux de nuit : on quitte l’un et on prend les clés de l’autre', () => {
    const c = make([train, { ...hotel, endDate: SAT }, museum, { ...hotel, title: 'Auberge Fictive', date: SAT }, back]);
    expect(codes(c)).toEqual([]);
    expect(evaluate(c, TZ).days[1].steps.map((s) => [s.kind, s.title])).toEqual([['check_out', 'Quitter : Hôtel Fictif'], ['item', 'Musée Fictif'], ['check_in', 'Clés : Auberge Fictive']]);
    expect(codes(make([train, hotel, { ...hotel, title: 'Auberge Fictive', date: SAT }, back]))).toContain('two_stays');
  });
  it('étapes trop serrées ou qui se chevauchent', () => {
    const next = (start: string) => make([train, hotel, museum, { ...museum, title: 'Dîner Fictif', start, end: '21:00', travelMinutes: 30 }, back]);
    expect(evaluate(next('16:10'), TZ).issues[0]).toMatchObject({ code: 'late', text: 'Il manque 20 min pour rejoindre « Dîner Fictif » à 16 h 10.' });
    expect(codes(next('16:40'))).toEqual(['tight']);
    expect(codes(next('15:30'))).toEqual(['overlap']);
    expect(codes(next('16:45'))).toEqual([]);
  });
  it('seuls les trajets touchés sont recalculés', () => {
    const c = make([train, hotel, museum, back]);
    const seen: string[] = [];
    const moved = { ...c, items: c.items.map((i) => (i.kind === 'activity' ? { ...i, title: 'Musée renommé', start: '15:00', end: '17:00' } : i)) as Item[] };
    const r = relink(moved, TZ, (h) => { seen.push(h.to.title); return { minutes: h.said, basis: 'declared', text: null }; });
    // De l'hôtel au musée, puis du musée à l'hôtel : ni le train, ni les clés, ni dimanche.
    expect(seen).toEqual(['Musée renommé', 'Hôtel Fictif']);
    expect(r.kept).toBe(hopsOf(c, TZ).length - 2);
    expect(relink(c, TZ, () => { throw new Error('inutile'); }).touched).toEqual([]);
  });
  it('un soin déjà prévu est signalé, jamais déplacé', () => {
    const r = evaluate(make([train, hotel, back]), TZ, [{ title: 'Soin fictif', startAt: new Date('2027-01-16T08:00:00Z'), endAt: new Date('2027-01-16T09:00:00Z') }]);
    expect(r.issues).toMatchObject([{ code: 'engagement', level: 'warning' }]);
  });
});

let u: TestUser, other: TestUser;
beforeAll(async () => {
  [u, other] = [await newUser(), await newUser()];
});
afterAll(async () => {
  await prisma.trip.deleteMany({ where: { userId: { in: [u.userId, other.userId] } } });
});
const start = async (who = u) => (await who.post('/api/v1/trips', { clientId: randomUUID(), title: 'Week-end fictif', startsOn: FRI, endsOn: SUN })).body;
async function change(t: { id: string; version: number }, op: object, o: { apply?: boolean; acknowledge?: boolean } = {}, who = u) {
  return who.post(`/api/v1/trips/${t.id}/changes`, { version: t.version, change: op, ...o });
}
async function filled() {
  let t = await start();
  for (const item of [train, hotel, museum, back]) {
    const r = await change(t, { op: 'add', item }, { apply: true, acknowledge: true });
    expect(r.status, JSON.stringify(r.body)).toBe(200);
    t = r.body.trip;
  }
  t = (await change(t, { op: 'settings', homeMinutes: 25 }, { apply: true })).body.trip;
  return t;
}
const itemOf = (t: any, title: string) => t.items.find((i: any) => i.title === title);
const form = ({ id: _i, booking, ...i }: any) => ({ ...i, booking: booking && { state: booking.state, keepRef: true } });

describe('F19 — recette Nancy–Lyon par l’API', () => {
  it('arrivée décalée : conflit montré avant, billet initial gardé, brouillon proposé, rien d’enregistré sans accord', async () => {
    const t = await filled();
    expect(t.issues).toEqual([]);
    const leg = itemOf(t, 'Train Nancy–Lyon');
    const op = { op: 'edit', id: leg.id, item: { ...form(leg), start: '17:00', end: '22:10' } };
    const preview = await change(t, op);
    expect(preview.status, JSON.stringify(preview.body)).toBe(200);
    expect(preview.body.applied).toBe(false);
    expect(preview.body.change.added.map((i: any) => i.code)).toEqual(['keys_late', 'ticket_differs']);
    expect(preview.body.change.notes[0]).toContain('ni échangé ni annulé');
    expect((await u.get(`/api/v1/trips/${t.id}`)).body.version).toBe(t.version);
    // Sans avoir vu le problème, l'enregistrement est refusé.
    const refused = await change(t, op, { apply: true });
    expect([refused.status, refused.body.error.code]).toEqual([409, 'conflicts']);
    const saved = (await change(t, op, { apply: true, acknowledge: true })).body.trip;
    expect(itemOf(saved, 'Train Nancy–Lyon').booking).toMatchObject({ state: 'booked', original: { date: FRI, start: '14:00', end: '19:05' }, refMasked: '•••• 42' });
    expect((await u.get(`/api/v1/trips/${t.id}/dossier`)).body.items.find((i: any) => i.id === leg.id).booking.ref).toBe('ABCD42');

    const draft = (await u.get(`/api/v1/trips/${t.id}/late-arrival/${itemOf(saved, 'Hôtel Fictif').id}`)).body;
    expect(draft.text).toContain('arriver vers 22 h 30, après l’heure limite de 22 h 00');
    expect(draft.text).not.toMatch(/HOTEL-9917|fauteuil|handicap/i);
    expect(draft.contact.phone).toBe('+33 4 00 00 00 00');
    // Revenir aux heures du billet efface l'écart.
    const again = (await change(saved, { op: 'edit', id: leg.id, item: form(leg) }, { apply: true })).body;
    expect(again.change.solved.map((i: any) => i.code)).toEqual(['keys_late', 'ticket_differs']);
    expect(itemOf(again.trip, 'Train Nancy–Lyon').booking.original).toBeNull();
  });
  it('dupliquer, déplacer, étape fixe, version dépassée', async () => {
    let t = await filled();
    const copy = await change(t, { op: 'duplicateDay', from: SAT, to: SUN });
    // 14 h à 16 h dimanche chevauche le train de 15 h.
    expect(copy.body.change.added.map((i: any) => i.code)).toContain('overlap');
    expect((await change(t, { op: 'duplicateDay', from: FRI, to: SUN })).body.error.code).toBe('empty_day');
    const museumId = itemOf(t, 'Musée Fictif').id;
    t = (await change(t, { op: 'move', id: museumId, date: SUN }, { apply: true, acknowledge: true })).body.trip;
    expect(itemOf(t, 'Musée Fictif').date).toBe(SUN);
    t = (await change(t, { op: 'edit', id: museumId, item: { ...form(itemOf(t, 'Musée Fictif')), date: SAT, fixed: true } }, { apply: true })).body.trip;
    expect((await change(t, { op: 'move', id: museumId, date: FRI })).body.error.code).toBe('fixed');
    expect((await change({ ...t, version: 1 }, { op: 'remove', id: museumId })).body.error.code).toBe('trip_changed');
    expect((await change(t, { op: 'move', id: museumId, date: '2027-02-01' })).status).toBe(409);
    expect((await change(t, { op: 'settings', endsOn: SAT })).body.error.code).toBe('items_outside');
  });
  it('planning : seulement si choisi, suivi à chaque changement, retiré avec le voyage', async () => {
    let t = await filled();
    const count = () => prisma.calendarEvent.count({ where: { userId: u.userId, externalUid: { startsWith: `trip:${t.id}` } } });
    expect(await count()).toBe(0);
    t = (await change(t, { op: 'settings', inCalendar: true }, { apply: true })).body.trip;
    expect(await count()).toBe(3);
    // Ses propres étapes ne se gênent pas elles-mêmes.
    expect(t.issues).toEqual([]);
    await change(t, { op: 'remove', id: itemOf(t, 'Musée Fictif').id }, { apply: true });
    expect(await count()).toBe(2);
    expect((await u.del(`/api/v1/trips/${t.id}`)).status).toBe(204);
    expect(await count()).toBe(0);
  });
  it('résumé à partager : ni référence, ni note, ni pièce ; adresse et contact seulement si demandés', async () => {
    const t = await filled();
    const s = (await u.get(`/api/v1/trips/${t.id}/summary`)).body;
    expect(s.text).toContain('Vendredi 15 janvier');
    expect(s.text).toContain('- Nuit : Hôtel Fictif');
    expect(s.text).not.toMatch(/ABCD42|HOTEL-9917|rue Fictive|\+33/);
    expect(s.left).toEqual(['Références de réservation', 'Notes', 'Billets et pièces', 'Adresses', 'Contacts']);
    expect((await u.get(`/api/v1/trips/${t.id}/summary?address=1&contact=1`)).body.text).toMatch(/rue Fictive[\s\S]*\+33/);
  });
  it('billets : vrai type vérifié, taille limitée, chiffrés, retirables, invisibles pour un autre compte', async () => {
    const t = await filled();
    const url = `/api/v1/trips/${t.id}/documents`;
    const pdf = Buffer.from('%PDF-1.4 billet fictif').toString('base64');
    const d = await u.post(url, { name: 'Billet fictif.pdf', data: pdf, itemId: itemOf(t, 'Train Nancy–Lyon').id });
    expect(d.status, JSON.stringify(d.body)).toBe(201);
    expect(d.body).toMatchObject({ mime: 'application/pdf', name: 'Billet fictif.pdf' });
    expect((await u.post(url, { name: 'x.pdf', data: Buffer.from('<html>script</html>').toString('base64') })).body.error.code).toBe('bad_type');
    const big = await u.post(url, { name: 'gros.png', data: Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(1_900_000)]).toString('base64') });
    expect(big.status).toBe(201);
    expect((await u.post(url, { name: 'trop.png', data: 'A'.repeat(2_900_000) })).status).toBe(400);
    const raw = await prisma.$queryRaw<{ data: string; name: string }[]>`SELECT data, name FROM "TripDocument" WHERE id = ${d.body.id}`;
    expect(raw[0].data.startsWith('v1.') && raw[0].name.startsWith('v1.')).toBe(true);
    expect((await u.get(`${url}/${d.body.id}`)).body.data).toBe(pdf);
    for (const r of [await other.get(`${url}/${d.body.id}`), await other.get(`/api/v1/trips/${t.id}`), await other.del(`${url}/${d.body.id}`), await other.get(`/api/v1/trips/${t.id}/dossier`)]) expect(r.status).toBe(404);
    expect((await change(t, { op: 'settings', title: 'Volé' }, { apply: true }, other)).status).toBe(404);
    // Retirer l'étape garde la pièce ; l'export dit ce qui est gardé, sans la copie du fichier.
    await change(t, { op: 'remove', id: itemOf(t, 'Train Nancy–Lyon').id }, { apply: true, acknowledge: true });
    expect((await u.get(`/api/v1/trips/${t.id}`)).body.documents[0].itemId).toBeNull();
    const mine = (await u.get('/api/v1/me/export')).body.trips.find((x: any) => x.id === t.id);
    expect(mine.documents).toHaveLength(2);
    expect(mine.documents[0].data).toBeUndefined();
    expect((await u.del(`${url}/${d.body.id}`)).status).toBe(204);
    expect((await u.get(`/api/v1/trips/${t.id}`)).body.documents).toHaveLength(1);
  });
  it('une aide pendant le voyage demande l’accord, et part avec son retrait', async () => {
    let t = await start(other);
    const item = { ...base, kind: 'assist', title: 'Assistance en gare fictive', date: FRI, start: '13:30', end: '13:50', who: null };
    expect((await change(t, { op: 'add', item }, { apply: true }, other)).body.error.code).toBe('needs_consent_required');
    await other.patch('/api/v1/me/profile', { ...needsConsent, city: 'Nancy' });
    t = (await change(t, { op: 'add', item }, { apply: true, acknowledge: true }, other)).body.trip;
    t = (await change(t, { op: 'add', item: train }, { apply: true, acknowledge: true }, other)).body.trip;
    expect((await other.get(`/api/v1/trips/${t.id}/summary`)).body.text).not.toContain('Assistance');
    expect((await other.del('/api/v1/me/consents/needs')).status).toBeLessThan(300);
    expect((await other.get(`/api/v1/trips/${t.id}`)).body.items.map((i: any) => i.title)).toEqual(['Train Nancy–Lyon']);
  });
  it('création rejouable ; depuis un plan d’hôtel', async () => {
    const b = { clientId: randomUUID(), title: 'Deux appuis', startsOn: FRI, endsOn: SUN };
    expect((await u.post('/api/v1/trips', b)).body.id).toBe((await u.post('/api/v1/trips', b)).body.id);
    expect((await u.post('/api/v1/trips', { ...b, clientId: randomUUID(), endsOn: '2027-01-01' })).status).toBe(400);
    const place = await prisma.place.create({ data: { name: 'Hôtel du plan', category: 'HOTEL', address: '2 rue Fictive', city: 'Lyonfictif', latitude: 45.76, longitude: 4.85, origin: 'COMMUNITY' } });
    const plan = await prisma.plan.create({ data: { userId: u.userId, intent: 'x', title: 'Séjour', date: new Date(`${FRI}T14:00:00Z`), content: { place: { placeId: place.id, name: place.name }, intent: { nights: 2 }, window: { start: `${FRI}T14:00:00.000Z`, end: `${SUN}T10:00:00.000Z` } } } });
    const t = (await u.post('/api/v1/trips', { ...b, clientId: randomUUID(), planId: plan.id })).body;
    expect(t.items).toMatchObject([{ kind: 'stay', title: 'Hôtel du plan', date: FRI, endDate: SUN, start: '15:00', end: '11:00', address: '2 rue Fictive' }]);
    await prisma.place.delete({ where: { id: place.id } });
  });
  it.runIf(process.env.FIXTURES === '1')('écrit la fixture de l’application', async () => {
    const t = await filled();
    const leg = itemOf(t, 'Train Nancy–Lyon');
    const op = { op: 'edit', id: leg.id, item: { ...form(leg), start: '17:00', end: '22:10' } };
    const preview = (await change(t, op)).body;
    await u.post(`/api/v1/trips/${t.id}/documents`, { name: 'Billet fictif.pdf', data: Buffer.from('%PDF-1.4 billet fictif').toString('base64'), itemId: leg.id });
    const late = (await change(t, op, { apply: true, acknowledge: true })).body.trip;
    const stay = itemOf(late, 'Hôtel Fictif').id;
    const full = (await u.get(`/api/v1/trips/${t.id}`)).body;
    // Identifiants lisibles et stables pour les tests de l'application.
    const names = [[t.id, 't'], [leg.id, 'aller'], [stay, 'h'], [itemOf(t, 'Musée Fictif').id, 'musee'], [itemOf(t, 'Train Lyon–Nancy').id, 'retour'], [full.documents[0].id, 'billet']];
    const out = JSON.stringify({
      list: { items: [{ id: t.id, title: t.title, startsOn: FRI, endsOn: SUN }] }, ok: t, preview, late: full, dossier: (await u.get(`/api/v1/trips/${t.id}/dossier`)).body,
      summary: (await u.get(`/api/v1/trips/${t.id}/summary`)).body, draft: (await u.get(`/api/v1/trips/${t.id}/late-arrival/${stay}`)).body, empty: await start(),
    }, null, 1);
    writeFileSync('../mobile/test/fixtures/trips.json', names.reduce((s, [a, b]) => s.replaceAll(a, b), out));
  });
});
