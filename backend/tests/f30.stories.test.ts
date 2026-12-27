import { randomUUID } from 'node:crypto';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import request from 'supertest';
import { prisma } from '../src/lib/prisma';
import { setTransitSnapshots, transitSnapshot } from '../src/modules/move/transit';
import { adultConsent, app, needsConsent } from './helpers';

/**
 * F30 : trois récits complets, joués de bout en bout par l'API publique, avec des comptes neufs et une horloge contrôlée.
 * Personnes, lieux, prix et messages ENTIÈREMENT FICTIFS. La version à l'écran est dans `mobile/integration_test/stories_test.dart`.
 */
const at = (day: string, hm: string) => `${day}T${hm}:00+01:00`;
async function account(name: string, together = false) {
  const email = `recit-${randomUUID()}@test.invalid`;
  const r = await request(app).post('/api/v1/auth/register').send({ email, password: 'motdepasse123', displayName: name, acceptPrivacy: true, confirmMinAge: 15 });
  let token = r.body.accessToken as string;
  const call = (m: 'get' | 'post' | 'put' | 'patch' | 'delete') => async (url: string, body?: object) => {
    const send = () => { const q = request(app)[m]('/api/v1' + url).set('authorization', `Bearer ${token}`); return m === 'get' ? q : q.send(body ?? {}); };
    let x = await send();
    if (x.status === 401) { token = (await request(app).post('/api/v1/auth/login').send({ email, password: 'motdepasse123' })).body.accessToken; x = await send(); }
    return x;
  };
  const u = { id: r.body.user.id as string, pid: '', get: call('get'), post: call('post'), put: call('put'), patch: call('patch'), del: call('delete') };
  if (together) u.pid = (await u.put('/together/me', { alias: name, interests: [], discoverable: false, ...adultConsent })).body.id;
  return u;
}
beforeEach(() => { vi.useFakeTimers({ toFake: ['Date'] }); setTransitSnapshots([transitSnapshot('stan')!]); });
afterEach(() => { vi.useRealTimers(); });
const clock = (iso: string) => vi.setSystemTime(new Date(iso));

const connect = async (a: any, b: any) => {
  await a.post('/together/invitations', { profileId: b.pid });
  const c = (await b.get('/together')).body.connections.find((x: any) => x.profile.id === a.pid);
  expect((await b.post(`/together/connections/${c.id}/accept`)).status).toBe(204);
  return c.id as string;
};
const good = async (r: Promise<any>, status?: number) => { const x = await r; expect(status ? x.status === status : x.status < 300, `${x.status} ${JSON.stringify(x.body)}`).toBe(true); return x.body; };
const ALL = [1, 2, 3, 4, 5, 6, 7];

describe('F30 — récit 1 : deux heures libres, puis un empêchement', () => {
  it('activité, aide, entrée, widget ; tout ce qui dépend de la sortie disparaît, l’aide reste signalée jusqu’à la décision', async () => {
    clock(at('2027-01-14', '13:30'));
    const city = `Récitville ${randomUUID().slice(0, 6)}`;
    const seen = new Date('2026-12-20');
    const place = await prisma.place.create({ data: { name: 'Musée fictif du Récit', category: 'MUSEUM', address: '1 rue Fictive', city, latitude: 45.77, longitude: 4.86, origin: 'COMMUNITY', openingHours: 'Mo-Su 09:00-20:00', attributes: { create: [{ key: 'ENTRANCE_STEP_FREE', value: 'yes', status: 'VERIFIED', verifiedAt: seen, collectedAt: seen }] } } });
    const s = await account('Sacha', true), h = await account('Noa', true), stranger = await account('Inconnu');
    await good(s.patch('/me/profile', { ...needsConsent, city, mobilityModes: ['electric_wheelchair'], transportPrefs: ['taxi'], sensitive: { accessNeeds: ['step_free_entrance'], maxStepCm: 2 } }));

    // Deux heures : une idée qui tient, retour compris.
    const idea = await good(s.post('/ideas/spontaneous', { startAt: '16:00', minutes: 120, tripMinutes: 20, waitMinutes: 10, tripBackMinutes: 20, marginMinutes: 10, prepMinutes: 10, minStayMinutes: 40 }));
    const o = idea.options.find((x: any) => x.venue === place.name);
    expect([o.leaveHome, o.home]).toEqual([at('2027-01-14', '16:10'), at('2027-01-14', '17:50')]);
    const checked = await good(s.post('/planner/outing-checks', o.check));
    const plan = await good(s.post('/planner/outing-checks/save', { ...o.check, proposalId: checked.proposals.find((x: any) => x.mode === 'taxi').id }));

    // Une aide, demandée à une seule personne, acceptée.
    const link = await connect(s, h);
    const need = await good(s.post('/life/help', { clientId: randomUUID(), mode: 'ASKED', title: 'Enfiler mon manteau (fictif)', note: 'note privée fictive', startsOn: '2027-01-14', windowStart: '15:30', windowEnd: '16:00', durationMinutes: 30, planId: plan.id }));
    const ask = await good(s.post('/together/help/asks', { needId: need.id, connectionId: link }));
    await good(h.post(`/together/help/received/${ask.id}/answer`, { answer: 'ACCEPT' }));

    // L'entrée choisie est celle de la date et de l'heure du plan.
    const A = `/accesses/${place.id}`, q = `?planId=${plan.id}`;
    let v = await good(s.get(A + q));
    const send = async (change: object) => { v = await good(s.post(`${A}/changes${q}`, { version: v.version, change })); };
    await send({ op: 'addStop', label: 'Dépose taxi fictive' });
    await send({ op: 'door', door: { label: 'Entrée du jardin', use: 'both', hours: [{ days: ALL, from: '09:00', to: '20:00' }], steps: 0, source: 'phone' } });
    for (const end of [v.stops[0].id, 'inside']) await send({ op: 'leg', doorId: v.doors[0].id, end, way: 'both', source: 'seen', sections: [{ text: 'Suivre l’allée fictive', minutes: 3, stepFree: 'yes' }] });
    expect([v.out.state, v.out.best.door, v.back.state]).toEqual(['ok', 'Entrée du jardin', 'ok']);

    expect((await s.post(`/planner/plans/${plan.id}/confirm`, {})).body.error.code).toBe('confirmation_required');
    await good(s.post(`/planner/plans/${plan.id}/confirm`, { acknowledgeWarnings: true }));

    const range = 'from=2027-01-14T00:00:00Z&to=2027-01-16T00:00:00Z';
    const views = async () => ({
      widget: (await good(s.get('/life/next-steps'))).items as any[],
      reminders: (await good(s.get(`/life/reminders?${range}`))).reminders as any[],
      home: await good(s.get('/home')),
      agenda: (await good(s.get(`/life/agenda?${range}`))).items as any[],
      calendar: await prisma.calendarEvent.count({ where: { userId: s.id } }),
      received: (await good(h.get('/together/help/received'))).items[0],
    });
    const before = await views();
    expect(before.widget.map((i) => i.title)).toEqual(expect.arrayContaining([expect.stringContaining('Musée fictif du Récit')]));
    expect(before.reminders.map((r) => r.title)).toEqual(['Dans 1 h : Enfiler mon manteau (fictif)', 'Dans 1 h : Trajet aller — Musée fictif du Récit']);
    expect(before.reminders.every((r) => /^Rappel UNLIMITED/.test(r.publicText))).toBe(true);
    expect([before.calendar, before.home.outing.planId, before.agenda.filter((i) => i.planId === plan.id).length]).toEqual([3, plan.id, 3]);
    expect(before.home.toConfirm.some((x: any) => x.kind === 'help_left')).toBe(false);
    // Ce que lit Noa : ni la sortie, ni le lieu, ni la note.
    expect(JSON.stringify(before.received)).not.toMatch(/Musée|note privée|jardin/);

    // Empêchement, une heure plus tard. Une autre personne ne peut pas annuler.
    clock(at('2027-01-14', '14:20'));
    expect((await stranger.post(`/planner/plans/${plan.id}/cancel`)).status).toBe(404);
    const cancelled = await good(s.post(`/planner/plans/${plan.id}/cancel`));
    expect(cancelled.helpLeft).toMatchObject([{ needId: need.id, title: 'Enfiler mon manteau (fictif)', who: 'Noa', waiting: false }]);
    const after = await views();
    expect([after.calendar, after.home.outing, after.home.upcomingPlans, after.agenda.filter((i) => i.planId).length]).toEqual([0, null, [], 0]);
    expect(after.widget.filter((i) => i.title.includes('Musée'))).toEqual([]);
    // L'aide n'est pas annulée à la place de Sacha : quelqu'un s'est organisé. Elle est montrée, et son rappel tient encore.
    expect(after.reminders.map((r) => r.id.split(':')[0])).toEqual(['help']);
    expect(after.home.toConfirm.find((x: any) => x.kind === 'help_left')).toMatchObject({ route: `/life/help/${need.id}`, detail: expect.stringContaining('avec Noa') });
    expect(after.received.cancelled).toBe(false);
    expect((await good(s.get(`/life/help/${need.id}`))).plan.cancelled).toBe(true);
    // Relancer l'annulation ne change rien.
    expect((await good(s.post(`/planner/plans/${plan.id}/cancel`))).helpLeft).toHaveLength(1);

    // Sacha annule l'aide : plus aucun rappel, Noa le lit, sans motif.
    await good(s.put(`/life/help/${need.id}/days/2027-01-14`, { kind: 'SKIP' }));
    const end = await views();
    expect([end.reminders, end.agenda, end.widget, end.home.toConfirm.filter((x: any) => x.kind === 'help_left')]).toEqual([[], [], [], []]);
    expect(end.received).toMatchObject({ cancelled: true });
    expect(JSON.stringify(end.received)).not.toMatch(/Musée|annulée/);
  });
});

describe('F30 — l’aide suit la sortie remplacée', () => {
  it('même jour : elle passe à la nouvelle version ; autre jour : elle est signalée', async () => {
    clock(at('2027-01-14', '10:00'));
    const place = await prisma.place.create({ data: { name: 'Musée fictif du Repli', category: 'MUSEUM', address: '2 rue Fictive', city: `Repliville ${randomUUID().slice(0, 6)}`, latitude: 45.77, longitude: 4.86, origin: 'COMMUNITY', openingHours: 'Mo-Su 09:00-20:00' } });
    const s = await account('Sacha');
    await good(s.patch('/me/profile', { ...needsConsent, city: place.city, transportPrefs: ['taxi'] }));
    const make = async (o: object, replacesId?: string) => {
      const idea = await good(s.post('/ideas/spontaneous', { minutes: 120, tripMinutes: 20, waitMinutes: 10, tripBackMinutes: 20, marginMinutes: 10, prepMinutes: 10, minStayMinutes: 40, ...o }));
      const c = idea.options.find((x: any) => x.venue === place.name).check;
      const p = await good(s.post('/planner/outing-checks/save', { ...c, proposalId: (await good(s.post('/planner/outing-checks', c))).proposals.find((x: any) => x.mode === 'taxi').id }));
      if (replacesId) await prisma.plan.update({ where: { id: p.id }, data: { replacesId } });
      await good(s.post(`/planner/plans/${p.id}/confirm`, { acknowledgeWarnings: true }));
      return p.id as string;
    };
    const first = await make({ startAt: '14:00' });
    const need = await good(s.post('/life/help', { clientId: randomUUID(), mode: 'ASKED', title: 'Aide fictive', startsOn: '2027-01-14', windowStart: '13:00', windowEnd: '13:30', durationMinutes: 30, planId: first }));
    const linked = async () => (await good(s.get(`/life/help/${need.id}`))).plan;
    const second = await make({ startAt: '16:00' }, first);
    expect(await linked()).toMatchObject({ id: second, cancelled: false });
    // Version d'origine placée la veille : la nouvelle n'est plus le même jour.
    await prisma.plan.update({ where: { id: second }, data: { date: new Date(at('2027-01-13', '16:00')) } });
    await make({ startAt: '18:00' }, second);
    expect(await linked()).toMatchObject({ id: second, cancelled: true });
    expect((await good(s.get('/home'))).toConfirm.filter((x: any) => x.kind === 'help_left')).toHaveLength(1);
  });
});

describe('F30 — récit 2 : un week-end à trois', () => {
  it('chambre, assistance, réponse partielle, accès fermé, plan modifié, frais ; rien de privé ne traverse', async () => {
    clock(at('2027-01-11', '10:00'));
    const D = '2027-01-15', B = '2027-01-17';
    const place = await prisma.place.create({ data: { name: `Salle fictive ${randomUUID().slice(0, 6)}`, category: 'CONCERT_VENUE', address: '1 rue Fictive', city: 'Fictiville', latitude: 45.7, longitude: 4.8, origin: 'COMMUNITY' } });
    const [a, b, c] = [await account('Alba', true), await account('Bilal', true), await account('Cléo', true)];
    for (const x of [a, b, c]) await good(x.patch('/me/profile', { ...needsConsent, mobilityModes: ['electric_wheelchair'], sensitive: { minDoorWidthCm: 80, maxStepCm: 2 } }));
    const g = `/together/groups/${(await good(a.post('/together/groups', { clientId: randomUUID(), name: 'Week-end fictif' }))).id}`;
    for (const m of [b, c]) { await connect(a, m); await good(a.post(`${g}/invitations`, { profileId: m.pid }), 204); await good(m.post(`${g}/accept`), 204); }

    // Alba prépare son voyage, sa chambre et son assistance : tout cela est à elle.
    let trip = await good(a.post('/trips', { clientId: randomUUID(), title: 'Week-end privé fictif', startsOn: D, endsOn: B }));
    trip = (await good(a.post(`/trips/${trip.id}/changes`, { version: trip.version, apply: true, acknowledge: true, change: { op: 'add', item: { kind: 'stay', title: 'Hôtel Fictif', date: D, endDate: B } } }))).trip;
    const room = await good(a.post('/lodgings', { clientId: randomUUID(), name: 'Hôtel Fictif', tripId: trip.id, itemId: trip.items[0].id }));
    let help = await good(a.post('/requests', { clientId: randomUUID(), title: 'Train fictif', kind: 'train', provider: 'Service fictif', date: D, backDate: B }));
    const text = 'Bonjour,\nVotre aller est confirmé, retour sur liste d’attente. Référence : ZZ99FICTIF.\nCordialement';
    const read = await good(a.post(`/requests/${help.id}/read`, { text }));
    const state = (r: any) => Object.fromEntries(r.segments.map((x: any) => [x.key, x.state]));
    expect(state(await good(a.get(`/requests/${help.id}`)))).toMatchObject({ out: 'draft', back: 'draft' });
    const imported = { op: 'import', text, source: 'email', ref: read.ref, accepted: read.proposals.filter((p: any) => p.preselect).map((p: any) => ({ segmentId: p.segmentId, key: p.key, state: p.state, detail: p.detail, quote: p.quote })) };
    help = await good(a.post(`/requests/${help.id}/changes`, { version: help.version, change: imported }));
    expect([state(help), help.state]).toEqual([expect.objectContaining({ out: 'confirmed', back: 'waiting' }), 'partial']);
    // Même message, collé deux fois : une seule réponse.
    expect((await good(a.post(`/requests/${help.id}/changes`, { version: help.version, change: imported }))).replies).toHaveLength(1);

    // Le groupe choisit son créneau : Cléo ne répond pas, son silence n'est pas un oui.
    const meet = `${g}/meets/${(await good(a.post(`${g}/meets`, { clientId: randomUUID(), title: 'Concert fictif', options: [{ startAt: at('2027-01-16', '19:00'), endAt: at('2027-01-16', '22:30'), placeId: place.id }, { startAt: at('2027-01-16', '15:00'), endAt: at('2027-01-16', '17:00'), placeId: place.id }] }))).id}`;
    const options = (await good(a.get(meet))).options.map((x: any) => x.id);
    for (const m of [a, b]) expect((await m.put(`${meet}/answer`, { choices: options.map((optionId: string) => ({ optionId, ok: true })) })).status).toBeLessThan(300);
    const early = await a.post(`${meet}/choose`, { optionId: options[0] });
    expect(early.status, JSON.stringify(early.body)).toBe(409);
    const outing = `${g}/outings/${(await good(a.post(`${meet}/choose`, { optionId: options[0], withoutAnswers: true }))).outingId}`;
    await good(b.put(`${outing}/rsvp`, { decision: 'GOING' }), 204);

    // La porte sans marche ferme avant la fin : le retour n'est plus confirmé, pour Alba seulement.
    const A = `/accesses/${place.id}`;
    const look = (out: string, back: string) => a.get(`${A}?date=2027-01-16&out=${out}&back=${back}`).then((r) => r.body);
    let v = await look('19:00', '22:30');
    const send = async (change: object) => { v = await good(a.post(`${A}/changes?date=2027-01-16&out=19:00&back=22:30`, { version: v.version, change })); };
    await send({ op: 'addStop', label: 'Arrêt Fictif' });
    const door = { label: 'Porte secrète d’Alba', use: 'both', steps: 0, widthCm: 95, source: 'phone' };
    await send({ op: 'door', door: { ...door, hours: [] } });
    const doorId = v.doors[0].id;
    for (const end of [v.stops[0].id, 'inside']) await send({ op: 'leg', doorId, end, way: 'both', source: 'seen', sections: [{ text: 'Trottoir fictif', minutes: 4, stepFree: 'yes' }] });
    expect([v.out.state, v.back.state]).toEqual(['ok', 'ok']);
    await send({ op: 'door', door: { ...door, id: doorId, hours: [{ days: ALL, from: '10:00', to: '21:00' }] } });
    expect([v.out.state, v.back.best]).toEqual(['ok', null]);
    // L'autre créneau, l'après-midi, passe par la même porte encore ouverte.
    const day = await look('15:00', '17:00');
    expect([day.out.state, day.back.state]).toEqual(['ok', 'ok']);

    // Le groupe passe à l'après-midi. Un oui donné pour le soir ne vaut pas pour l'après-midi.
    expect((await b.put(outing, { startAt: at('2027-01-16', '15:00') })).status).toBe(404);
    expect(await good(a.put(outing, { startAt: at('2027-01-16', '15:00') }))).toEqual({ important: true, askedAgain: 1 });

    // Frais : 25,00 € à trois, au centime près ; plafond et frais personnels restent à Cléo.
    const costs = `${outing}/costs`;
    const members = (await good(a.get(costs))).members;
    const ledger = await good(a.post(`${costs}/changes`, { change: { op: 'start', memberIds: members.map((m: any) => m.id) } }));
    const p = Object.fromEntries(ledger.people.map((x: any) => [x.name, x.id]));
    const expense = { op: 'expense', id: randomUUID(), expense: { kind: 'actual', label: 'Chambre partagée fictive', cents: 2500, currency: 'EUR', payerId: p.Alba, mode: 'equal', shares: Object.values(p).map((personId) => ({ personId })) } };
    await good(a.post(`${costs}/changes`, { change: expense }));
    const done = await good(a.post(`${costs}/changes`, { change: expense }));
    expect([done.expenses.length, done.expenses[0].current.shares.map((x: any) => x.text), done.people.reduce((n: number, x: any) => n + x.balances.reduce((m: number, y: any) => m + y.cents, 0), 0)]).toEqual([1, ['8,34 €', '8,33 €', '8,33 €'], 0]);
    await good(c.put(`${costs}/private`, { capCents: 700, items: [{ id: randomUUID(), label: 'Taxi privé de Cléo', cents: 1234, currency: 'EUR' }] }));

    // Tout ce que les deux autres peuvent lire, d'un seul coup.
    const secrets = /Week-end privé|Hôtel Fictif|ZZ99FICTIF|liste d’attente|Porte secrète|electric_wheelchair|minDoorWidthCm|maxStepCm/;
    for (const m of [b, c]) {
      const all = [g, meet, outing, costs, `${g}/messages`, '/together', '/home', '/me/export', `${A}?date=2027-01-16&out=15:00&back=17:00`, '/trips', '/lodgings', '/requests'];
      for (const url of all) {
        const body = JSON.stringify((await m.get(url)).body);
        // Leurs propres besoins sont dans leur export : seul ce qui vient d'Alba est cherché là.
        expect(body, url).not.toMatch(url === '/me/export' || url.startsWith('/accesses') ? /Week-end privé|Hôtel Fictif|ZZ99FICTIF|Porte secrète/ : secrets);
        if (m === b) expect(body, url).not.toMatch(/Taxi privé|1234|12,34/);
      }
      for (const url of [`/trips/${trip.id}`, `/trips/${trip.id}/dossier`, `/lodgings/${room.id}`, `/requests/${help.id}`]) expect((await m.get(url)).status, url).toBe(404);
    }
    expect(JSON.stringify((await a.get(costs)).body)).not.toMatch(/Taxi privé|1234|12,34/);
    // La réponse partielle n'a pas bougé : le retour attend toujours.
    expect(state(await good(a.get(`/requests/${help.id}`)))).toMatchObject({ out: 'confirmed', back: 'waiting' });
  });
});

describe('F30 — récit 3 : visiter un appartement, puis reprendre la main', () => {
  it('visite notée hors ligne et rejouée, pièce remplacée, questions, délégation retirée', async () => {
    clock(at('2027-01-12', '09:00'));
    const u = await account('Mika'), other = await account('Inconnu');
    for (const x of [u, other]) await good(x.patch('/me/profile', { ...needsConsent, sensitive: { minDoorWidthCm: 80, maxStepCm: 2, accessNeeds: ['step_free_entrance', 'elevator'] } }));
    const home = await good(u.post('/homes', { clientId: randomUUID(), name: 'Rue fictive des Lilas', info: { rentCents: 64000, chargesCents: null, depositCents: null, availableFrom: null, floor: 2, area: null } }));

    // Notée sans réseau à 11 h, envoyée à 14 h après l'arrêt de l'application, puis envoyée une seconde fois.
    clock(at('2027-01-12', '14:00'));
    const visit = { visitId: randomUUID(), on: '2027-01-12', answers: [{ key: 'entrance_width', label: 'entrance_width', value: { value: 84, unit: 'cm' }, note: 'Note privée fictive : gardien pressé' }, { key: 'lift', label: 'lift', value: 'yes', note: null }] };
    const one = await good(u.post(`/homes/${home.id}/visits`, visit));
    const two = await good(u.post(`/homes/${home.id}/visits`, visit));
    expect([one.visits.length, two.visits.length, two.facts.length]).toEqual([1, 1, one.facts.length]);
    expect(two.rows.find((r: any) => r.key === 'entrance_width').cell.text).toBe('84 cm');

    // Les questions ne portent que sur ce qui manque, sans dire pourquoi.
    expect(two.questions.map((q: any) => q.key)).toEqual(expect.arrayContaining(['charges', 'lift_depth']));
    expect(two.questions.map((q: any) => q.key)).not.toContain('entrance_width');
    expect(two.message).not.toMatch(/privée|pressé|fauteuil|handicap|\b80\b/);

    // Pièce remplacée : le dossier déjà remis garde l'ancienne version.
    const file = (name: string) => ({ name, mime: 'application/pdf', size: 1234 });
    const dossier = await good(u.post('/admin/cases', { kind: 'MDPH', title: 'Dossier fictif' }));
    const v1 = randomUUID(), v2 = randomUUID();
    const piece = await good(u.post('/admin/pieces', { name: 'Carte fictive', category: 'identity', version: { id: v1, issuedOn: null, validUntil: '2028-01-01', file: file('carte-1.pdf') }, use: { caseId: dossier.id, slot: 'id' } }));
    await good(u.post(`/admin/cases/${dossier.id}/deposits`, { id: randomUUID(), on: '2027-01-12', how: 'mail', reference: null, proofId: null }));
    await good(u.post(`/admin/pieces/${piece.id}/versions`, { id: v2, validUntil: '2035-01-01', file: file('carte-2.pdf') }));
    const after = await good(u.get(`/admin/cases/${dossier.id}`));
    expect(after.deposits[0].pieces[0]).toMatchObject({ versionId: v1, file: 'carte-1.pdf' });
    expect(after.checklist.find((i: any) => i.key === 'id').piece.version).toMatchObject({ id: v2, number: 2 });

    // Accès donné à une personne de confiance, puis retiré : la page, l'API et l'abonnement répondent « retiré ».
    await good(u.post('/calendar', { title: 'Visite fictive', category: 'PERSONAL', startAt: at('2027-01-14', '10:00'), endAt: at('2027-01-14', '11:00') }));
    const share = await good(u.post('/life/shares', { kind: 'SCHEDULE', categories: ['PERSONAL'], detail: 'titles', days: 7, label: 'Pour une personne de confiance' }));
    const token = share.url.split('/s/')[1];
    const seen = await request(app).get(`/api/v1/public/schedule/${token}`);
    expect([seen.status, seen.body.items.length, seen.headers['cache-control']]).toEqual([200, 1, 'no-store']);
    expect((await other.del(`/life/shares/${share.id}`)).status).toBe(404);
    await good(u.del(`/life/shares/${share.id}`), 204);
    for (const url of [`/api/v1/public/schedule/${token}`, `/s/${token}`]) {
      const gone = await request(app).get(url);
      expect([gone.status, /Visite fictive/.test(gone.text)]).toEqual([410, false]);
    }
    // Rien de tout cela n'est lisible par un autre compte.
    for (const url of [`/homes/${home.id}`, `/admin/cases/${dossier.id}`]) expect((await other.get(url)).status).toBe(404);
  });
});
