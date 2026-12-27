import './clock';
import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { prisma } from '../src/lib/prisma';
import { zoned } from '../src/lib/tz';
import { app, consentingUser as newUser, type TestUser } from './helpers';

const TZ = 'Europe/Paris';
// Lundi 4 janvier 2027 (dans le futur par rapport aux tests) : toutes les heures sont celles de Paris.
const at = (h: number, m = 0, day = 4) => zoned(2027, 1, day, h, m, TZ);
const agenda = async (u: TestUser, day = 4) => {
  const r = await u.get(`/api/v1/life/agenda?from=${at(0, 0, day).toISOString()}&to=${at(0, 0, day + 1).toISOString()}`);
  expect(r.status).toBe(200);
  return r.body;
};
const careRoutine = { title: 'Kiné', category: 'CARE', prescribed: true, freq: 'WEEKLY', byWeekday: [1], startTime: '09:00', durationMinutes: 60, startsOn: '2027-01-01' };

describe('Freedom Life — routines et soins prescrits', () => {
  it('une routine prescrite apparaît dans l’agenda, non déplaçable, et ne se modifie qu’avec confirmation', async () => {
    const u = await newUser();
    const c = await u.post('/api/v1/life/routines', careRoutine);
    expect(c.status).toBe(201);
    expect(c.body.isFixed).toBe(true);
    expect(c.body.recurrenceLabel).toBe('chaque lundi');
    expect(c.body.reminderMinutes).toEqual([60]); // rappel par défaut des réglages
    const a = await agenda(u);
    const occ = a.items.find((i: any) => i.kind === 'occurrence');
    expect(occ.title).toBe('Kiné');
    expect(occ.prescribed).toBe(true);
    expect(new Date(occ.startAt).toISOString()).toBe(at(9).toISOString());
    // Ni résolution automatique, ni modification d'horaire sans confirmation.
    const res = await u.post('/api/v1/life/resolve', { target: { type: 'occurrence', routineId: c.body.id, date: '2027-01-04' }, startAt: at(15), endAt: at(16) });
    expect(res.status).toBe(409);
    expect(res.body.error.code).toBe('immovable');
    const p = await u.patch(`/api/v1/life/routines/${c.body.id}`, { startTime: '10:00' });
    expect(p.status).toBe(409);
    expect(p.body.error.code).toBe('prescribed_confirmation_required');
    const p2 = await u.patch(`/api/v1/life/routines/${c.body.id}?confirm=prescribed`, { startTime: '10:00' });
    expect(p2.status).toBe(200);
    expect(p2.body.startTime).toBe('10:00');
    // Le titre est chiffré en base.
    const raw = await prisma.$queryRaw<{ title: string }[]>`SELECT title FROM "LifeRoutine" WHERE id = ${c.body.id}`;
    expect(raw[0].title).not.toContain('Kiné');
    expect((await u.del(`/api/v1/life/routines/${c.body.id}`)).status).toBe(409);
    expect((await u.del(`/api/v1/life/routines/${c.body.id}?confirm=prescribed`)).status).toBe(204);
  });

  it('exceptions : annuler une occurrence (soin prescrit : confirmation) et la rétablir', async () => {
    const u = await newUser();
    const r = (await u.post('/api/v1/life/routines', { ...careRoutine, prescribed: false, category: 'ROUTINE', title: 'Courses' })).body;
    expect((await u.put(`/api/v1/life/routines/${r.id}/exceptions/2027-01-05`, { kind: 'SKIP' })).status).toBe(400); // mardi : pas d'occurrence
    expect((await u.put(`/api/v1/life/routines/${r.id}/exceptions/2027-01-04`, { kind: 'SKIP' })).status).toBe(200);
    expect((await agenda(u)).items.filter((i: any) => i.kind === 'occurrence')).toHaveLength(0);
    expect((await u.del(`/api/v1/life/routines/${r.id}/exceptions/2027-01-04`)).status).toBe(204);
    expect((await agenda(u)).items.filter((i: any) => i.kind === 'occurrence')).toHaveLength(1);
  });

  it('un événement en conflit avec un soin : proposition hors du soin, appliquée sur choix explicite', async () => {
    const u = await newUser();
    await u.post('/api/v1/life/routines', careRoutine);
    const e = (await u.post('/api/v1/calendar', { title: 'Café avec Sam', category: 'PERSONAL', startAt: at(9, 30), endAt: at(10, 30) })).body;
    const a = await agenda(u);
    expect(a.conflicts).toHaveLength(1);
    const c = a.conflicts[0];
    expect(c.kind).toBe('overlap');
    expect(c.resolution.target).toEqual({ type: 'event', id: e.id });
    const start = new Date(c.resolution.startAt);
    expect(start >= at(10) || new Date(c.resolution.endAt) <= at(9)).toBe(true);
    expect(start >= at(8)).toBe(true); // heures choisies par défaut : 08:00–22:00
    const ok = await u.post('/api/v1/life/resolve', { target: c.resolution.target, startAt: c.resolution.startAt, endAt: c.resolution.endAt });
    expect(ok.status).toBe(200);
    expect((await agenda(u)).conflicts).toHaveLength(0);
    // Créneau devenu indisponible : refus au moment d'appliquer.
    const clash = await u.post('/api/v1/life/resolve', { target: { type: 'event', id: e.id }, startAt: at(9, 15), endAt: at(9, 45) });
    expect(clash.status).toBe(409);
    expect(clash.body.error.code).toBe('slot_conflict');
  });

  it('le temps de préparation qui empiète sur un autre élément est un conflit', async () => {
    const u = await newUser();
    await u.post('/api/v1/calendar', { title: 'Appel', category: 'WORK', startAt: at(10, 30), endAt: at(10, 50), isFixed: true });
    await u.post('/api/v1/calendar', { title: 'Cinéma', category: 'OUTING', startAt: at(11), endAt: at(13), prepMinutes: 45 });
    const a = await agenda(u);
    expect(a.items.some((i: any) => i.kind === 'prep' && i.title === 'Préparation : Cinéma')).toBe(true);
    const c = a.conflicts.find((x: any) => x.kind === 'prep');
    expect(c).toBeTruthy();
    expect(c.message).toMatch(/préparation pour « Cinéma » \(45 min/);
    // L'appel est fixe : c'est la sortie (déplaçable) qui est proposée ailleurs, préparation comprise.
    expect(c.resolution.title).toBe('Cinéma');
    const s = new Date(c.resolution.startAt).getTime();
    expect(s - 45 * 60_000 >= at(10, 50).getTime() || new Date(c.resolution.endAt) <= at(10, 30)).toBe(true);
  });

  it('aides humaines : disponibilités déclarées, absence et double réservation', async () => {
    const u = await newUser();
    const h = await u.post('/api/v1/life/helpers', { name: 'Nadia', role: 'HOME_AIDE', availabilities: [{ weekday: 1, startTime: '08:00', endTime: '12:00' }] });
    expect(h.status).toBe(201);
    const hid = h.body.id;
    await u.post('/api/v1/calendar', { title: 'Aide au lever', category: 'HUMAN_AID', startAt: at(8), endAt: at(9), helperId: hid });
    await u.post('/api/v1/calendar', { title: 'Aide repas', category: 'HUMAN_AID', startAt: at(14), endAt: at(15), helperId: hid });
    await u.post('/api/v1/calendar', { title: 'Courses accompagnées', category: 'OUTING', startAt: at(8, 30), endAt: at(9, 30), helperId: hid });
    let a = await agenda(u);
    expect(a.issues.map((i: any) => i.kind)).toContain('helper_unavailable');
    expect(a.issues.find((i: any) => i.kind === 'helper_unavailable').message).toMatch(/Aide repas.*Nadia/);
    const dbl = a.conflicts.find((c: any) => c.kind === 'helper_double_booked');
    expect(dbl.message).toMatch(/Nadia est prévu\(e\) au même moment/);
    // L'aide humaine n'est jamais proposée au déplacement : seule la sortie l'est.
    expect(dbl.resolution?.title ?? 'Courses accompagnées').toBe('Courses accompagnées');
    expect(a.items.find((i: any) => i.title === 'Aide au lever').helperName).toBe('Nadia');
    const ab = await u.post(`/api/v1/life/helpers/${hid}/absences`, { startAt: at(0), endAt: at(23, 59), note: 'Congés' });
    expect(ab.status).toBe(201);
    a = await agenda(u);
    expect(a.issues.filter((i: any) => i.kind === 'helper_absent').length).toBeGreaterThanOrEqual(2);
    // Personne sans disponibilité déclarée : rien n'est supposé (ni disponible, ni indisponible).
    const h2 = (await u.post('/api/v1/life/helpers', { name: 'Léo', role: 'RELATIVE' })).body;
    await u.post('/api/v1/calendar', { title: 'Promenade', category: 'OUTING', startAt: at(16), endAt: at(17), helperId: h2.id });
    a = await agenda(u);
    expect(a.issues.some((i: any) => i.message.includes('Léo'))).toBe(false);
    expect(a.helpers.find((x: any) => x.name === 'Léo').availabilityDeclared).toBe(false);
    // Modification des disponibilités : remplacées en bloc.
    const p = await u.patch(`/api/v1/life/helpers/${hid}`, { availabilities: [{ weekday: 1, startTime: '13:00', endTime: '18:00' }] });
    expect(p.body.availabilities).toHaveLength(1);
    expect(p.body.name).toBe('Nadia');
    const raw = await prisma.$queryRaw<{ name: string }[]>`SELECT name FROM "Helper" WHERE id = ${hid}`;
    expect(raw[0].name).not.toBe('Nadia');
  });

  it('contraintes horaires : heures choisies, pause minimale, journée trop chargée', async () => {
    const u = await newUser();
    const pr = await u.patch('/api/v1/me/profile', { sensitive: { life: { dayEnd: '21:00', minBreakMinutes: 30, maxActivitiesPerDay: 1 } } });
    expect(pr.status).toBe(200);
    expect(pr.body.sensitive.life.dayStart).toBe('08:00'); // les autres réglages sont conservés
    await u.post('/api/v1/calendar', { title: 'Expo', category: 'OUTING', startAt: at(15), endAt: at(16) });
    await u.post('/api/v1/calendar', { title: 'Concert', category: 'OUTING', startAt: at(16, 10), endAt: at(21, 30) });
    const kinds = (await agenda(u)).issues.map((i: any) => i.kind);
    expect(kinds).toEqual(expect.arrayContaining(['outside_hours', 'short_break', 'too_many_activities']));
  });
});

describe('Freedom Life — rappels et résumé', () => {
  it('rappels : minutes choisies, réglage par défaut, écran verrouillé discret, soins jamais silencieux', async () => {
    const u = await newUser();
    await u.post('/api/v1/calendar', { title: 'Dentiste', category: 'APPOINTMENT', startAt: at(14), endAt: at(15), reminderMinutes: [60, 15], prepMinutes: 30 });
    await u.post('/api/v1/calendar', { title: 'Soin du matin', category: 'CARE', startAt: at(7), endAt: at(7, 30) }); // rappel par défaut : 60 min → 06:00, en heures calmes
    const r = await u.get(`/api/v1/life/reminders?from=${at(0).toISOString()}&to=${at(0, 0, 5).toISOString()}`);
    expect(r.status).toBe(200);
    expect(r.body.lockScreenDetails).toBe(false);
    const den = r.body.reminders.filter((x: any) => x.kind === 'start' && x.title.includes('Dentiste'));
    expect(den.map((x: any) => new Date(x.at).toISOString())).toEqual([at(13).toISOString(), at(13, 45).toISOString()]);
    expect(den[0].publicText).toBe('Rappel UNLIMITED à 14:00');
    expect(r.body.reminders.some((x: any) => x.kind === 'prep' && new Date(x.at).getTime() === at(13, 30).getTime())).toBe(true);
    const soin = r.body.reminders.find((x: any) => x.title.includes('Soin du matin'));
    expect(new Date(soin.at).toISOString()).toBe(at(6).toISOString());
    expect(soin.important).toBe(true);
    expect(soin.quiet).toBe(false);
    expect((await u.get(`/api/v1/life/reminders?from=${at(0).toISOString()}&to=${at(0, 0, 25).toISOString()}`)).status).toBe(400);
  });

  it('résumé de la journée : soins, passages, préparation, moments libres', async () => {
    const u = await newUser();
    const h = (await u.post('/api/v1/life/helpers', { name: 'Nadia', role: 'HOME_AIDE' })).body;
    await u.post('/api/v1/life/routines', careRoutine);
    await u.post('/api/v1/calendar', { title: 'Aide repas', category: 'HUMAN_AID', startAt: at(12), endAt: at(13), helperId: h.id });
    await u.post('/api/v1/calendar', { title: 'Cinéma', category: 'OUTING', startAt: at(18), endAt: at(20), prepMinutes: 30 });
    const r = await u.get('/api/v1/life/day?date=2027-01-04');
    expect(r.status).toBe(200);
    expect(r.body.counts).toMatchObject({ items: 3, care: 1, helperVisits: 1 });
    const text = r.body.lines.join('\n');
    expect(text).toMatch(/Premier : « Kiné » à 09:00/);
    expect(text).toMatch(/jamais déplacés/);
    expect(text).toMatch(/Nadia à 12:00/);
    expect(text).toMatch(/30 min/);
    expect(text).toMatch(/Plus long moment libre : 13:00–17:30/);
    expect((await u.get('/api/v1/life/day?date=2027-13-01')).status).toBe(400);
  });
});

describe('Freedom Life — synchronisation et partage sélectif', () => {
  it('export iCalendar (détail ou « occupé ») et import avec aperçu, sans doublon', async () => {
    const u = await newUser();
    await u.post('/api/v1/calendar', { title: 'Réunion, projet; suivi', category: 'WORK', startAt: at(10), endAt: at(11), location: 'Salle A' });
    const ex = await u.get(`/api/v1/life/export.ics?from=${at(0).toISOString()}&days=2`);
    expect(ex.status).toBe(200);
    expect(ex.headers['content-type']).toMatch(/text\/calendar/);
    expect(ex.text).toContain('SUMMARY:Réunion\\, projet\\; suivi');
    expect(ex.text).toContain(`DTSTART:${at(10).toISOString().replace(/[-:]/g, '').replace('.000', '')}`);
    const busy = await u.get(`/api/v1/life/export.ics?from=${at(0).toISOString()}&days=2&detail=busy`);
    expect(busy.text).toContain('SUMMARY:Occupé');
    expect(busy.text).not.toContain('Réunion');
    const ics = [
      'BEGIN:VCALENDAR', 'VERSION:2.0',
      'BEGIN:VEVENT', 'UID:abc-1@ext', 'DTSTART;TZID=Europe/Paris:20270105T143000', 'DTEND;TZID=Europe/Paris:20270105T153000', 'SUMMARY:Ortho\\, bilan', 'END:VEVENT',
      'BEGIN:VEVENT', 'UID:abc-2@ext', 'DTSTART:20270106T090000Z', 'DTEND:20270106T100000Z', 'SUMMARY:Atelier', 'LOCATION:Médiathèque', 'END:VEVENT',
      'BEGIN:VEVENT', 'UID:abc-3@ext', 'DTSTART:20270107T090000Z', 'RRULE:FREQ=WEEKLY', 'SUMMARY:Récurrent', 'END:VEVENT',
      'END:VCALENDAR',
    ].join('\r\n');
    const dry = await u.post('/api/v1/life/import/ics', { ics });
    expect(dry.body).toMatchObject({ dryRun: true, toImport: 2, skippedRecurring: 1, alreadyImported: 0 });
    expect(new Date(dry.body.preview[0].startAt).toISOString()).toBe(zoned(2027, 1, 5, 14, 30, TZ).toISOString());
    expect(dry.body.preview[0].title).toBe('Ortho, bilan');
    expect(await prisma.calendarEvent.count({ where: { userId: u.userId, source: 'ics_import' } })).toBe(0);
    const real = await u.post('/api/v1/life/import/ics', { ics, dryRun: false });
    expect(real.body.toImport).toBe(2);
    const again = await u.post('/api/v1/life/import/ics', { ics, dryRun: false });
    expect(again.body).toMatchObject({ toImport: 0, alreadyImported: 2 });
    expect(await prisma.calendarEvent.count({ where: { userId: u.userId, source: 'ics_import' } })).toBe(2);
    expect((await u.post('/api/v1/life/import/ics', { ics: 'pas un calendrier du tout' })).status).toBe(400);
  });

  it('partage de planning : catégories choisies seulement, « occupé », révocation et expiration immédiates', async () => {
    const u = await newUser();
    const now = new Date();
    const soon = (h: number) => new Date(now.getTime() + h * 3600_000);
    await u.post('/api/v1/calendar', { title: 'Soin confidentiel', category: 'CARE', startAt: soon(26), endAt: soon(27), notes: 'note privée' });
    await u.post('/api/v1/calendar', { title: 'Sortie théâtre', category: 'OUTING', startAt: soon(28), endAt: soon(30), location: '12 rue X' });
    expect((await u.post('/api/v1/life/shares', { kind: 'SCHEDULE', categories: [] })).status).toBe(400);
    const s = await u.post('/api/v1/life/shares', { kind: 'SCHEDULE', categories: ['OUTING'], detail: 'busy', days: 3, label: 'Pour maman' });
    expect(s.status).toBe(201);
    const token = s.body.url.split('/s/')[1];
    expect(token.length).toBeGreaterThan(40);
    const pub = await request(app).get(`/api/v1/public/schedule/${token}`);
    expect(pub.status).toBe(200);
    expect(pub.headers['cache-control']).toBe('no-store');
    expect(pub.body.items).toHaveLength(1);
    expect(pub.body.items[0].title).toBe('Occupé');
    expect(JSON.stringify(pub.body)).not.toMatch(/Soin|théâtre|note privée|12 rue X/);
    const html = await request(app).get(`/s/${token}`);
    expect(html.status).toBe(200);
    expect(html.text).toContain('Pour maman');
    expect(html.headers['x-robots-tag']).toMatch(/noindex/);
    // Le jeton n'est stocké que sous forme d'empreinte.
    const row = await prisma.shareLink.findUniqueOrThrow({ where: { id: s.body.id } });
    expect(row.tokenHash).not.toContain(token);
    const list = await u.get('/api/v1/life/shares');
    expect(list.body.items[0]).toMatchObject({ id: s.body.id, state: 'active', accessCount: 2 });
    expect(JSON.stringify(list.body)).not.toContain(token);
    expect((await u.del(`/api/v1/life/shares/${s.body.id}`)).status).toBe(204);
    const gone = await request(app).get(`/api/v1/public/schedule/${token}`);
    expect(gone.status).toBe(410);
    expect(gone.body.error.code).toBe('share_revoked');
    // Expiration.
    const s2 = await u.post('/api/v1/life/shares', { kind: 'SCHEDULE', categories: ['OUTING'], detail: 'titles', includeLocation: true });
    const t2 = s2.body.url.split('/s/')[1];
    const shown = await request(app).get(`/api/v1/public/schedule/${t2}`);
    expect(shown.body.items[0]).toMatchObject({ title: 'Sortie théâtre', location: '12 rue X' });
    await prisma.shareLink.update({ where: { id: s2.body.id }, data: { expiresAt: new Date(Date.now() - 1000) } });
    expect((await request(app).get(`/api/v1/public/schedule/${t2}`)).status).toBe(410);
    expect((await request(app).get(`/s/${t2}`)).status).toBe(410);
    expect((await request(app).get('/api/v1/public/schedule/inconnu-inconnu-inconnu-inconnu')).status).toBe(404);
  });

  it('abonnement iCalendar filtré par catégories', async () => {
    const u = await newUser();
    const t = new Date(Date.now() + 30 * 3600_000);
    await u.post('/api/v1/calendar', { title: 'Soin', category: 'CARE', startAt: t, endAt: new Date(t.getTime() + 3600_000) });
    await u.post('/api/v1/calendar', { title: 'Match', category: 'OUTING', startAt: new Date(t.getTime() + 7200_000), endAt: new Date(t.getTime() + 10800_000) });
    const s = await u.post('/api/v1/life/shares', { kind: 'ICS_FEED', categories: ['OUTING'], detail: 'titles' });
    expect(s.status).toBe(201);
    expect(s.body.url).toMatch(/\/api\/v1\/public\/ics\/[\w-]+\.ics$/);
    const feed = await request(app).get(new URL(s.body.url).pathname);
    expect(feed.status).toBe(200);
    expect(feed.text).toContain('SUMMARY:Match');
    expect(feed.text).not.toContain('Soin');
  });
});
