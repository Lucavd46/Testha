import { randomUUID } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { beforeAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { adultConsent, app, newUser, needsConsent, type TestUser } from './helpers';
import request from 'supertest';

/**
 * F11 « Organiser une sortie à plusieurs » : recette du fichier de vagues.
 * Trois comptes fictifs, un seul horaire commun, un désistement, deux votes simultanés ; seuils privés jamais lisibles.
 */
const root = '/api/v1/together';
type M = TestUser & { pid: string };
async function join(alias: string, birth = adultConsent.birth): Promise<M> {
  const u = await newUser();
  const r = await u.put(root + '/me', { alias, interests: ['concerts'], ...adultConsent, birth });
  expect(r.status).toBe(200);
  return { ...u, pid: r.body.id };
}
async function friends(a: M, b: M) {
  await a.post(root + '/invitations', { profileId: b.pid });
  const c = (await b.get(root)).body.connections.find((x: any) => x.profile.id === a.pid);
  expect((await b.post(`${root}/connections/${c.id}/accept`)).status).toBe(204);
}
async function makeGroup(owner: M, ...members: M[]) {
  const g = await owner.post(root + '/groups', { clientId: randomUUID(), name: 'Sorties du samedi' });
  const path = `${root}/groups/${g.body.id}`;
  for (const m of members) {
    await friends(owner, m);
    expect((await owner.post(path + '/invitations', { profileId: m.pid })).status).toBe(204);
    expect((await m.post(path + '/accept')).status).toBe(204);
  }
  return path;
}
/** Soir fictif, à 19 h (Paris), dans `days` jours. */
const evening = (days: number, h = 18) => { const d = new Date(Date.now() + days * 86400_000); d.setUTCHours(h, 0, 0, 0); return d.toISOString(); };
const HOUR = 3600_000;
const after = (iso: string, h: number) => new Date(new Date(iso).getTime() + h * HOUR).toISOString();
let place: { id: string; name: string };
const slots = () => [
  { startAt: evening(10), endAt: after(evening(10), 2), placeId: place.id },
  { startAt: evening(11), endAt: after(evening(11), 2), placeId: place.id },
];
async function propose(u: M, path: string, extra: object = {}) {
  const r = await u.post(path + '/meets', { clientId: randomUUID(), title: 'Concert ensemble', options: slots(), ...extra });
  expect(r.status, JSON.stringify(r.body)).toBe(201);
  return `${path}/meets/${r.body.id}`;
}
const answer = (u: M, meet: string, choices: Record<string, boolean>, extra: object = {}) =>
  u.put(meet + '/answer', { choices: Object.entries(choices).map(([optionId, ok]) => ({ optionId, ok })), ...extra });
const read = async (u: M, url: string) => (await u.get(url)).body;

beforeAll(async () => {
  place = await prisma.place.create({ data: {
    name: 'Salle fictive ' + randomUUID().slice(0, 6), category: 'CONCERT_VENUE', address: '1 rue du Test', city: 'Testville', latitude: 48, longitude: 6, isDemo: false,
    attributes: { create: [{ key: 'ENTRANCE_STEP_FREE', value: 'yes', status: 'VERIFIED' }, { key: 'DOOR_WIDTH_CM', value: '79', status: 'VERIFIED' }] },
  } });
});

describe('F11 — recette : trois comptes, un seul créneau commun', () => {
  it('conflit, silence, deux votes simultanés, choix, confirmation et désistement avec tâche à réattribuer', async () => {
    const [alice, bob, chloe] = [await join('Alice'), await join('Bob'), await join('Chloe')];
    const path = await makeGroup(alice, bob, chloe);
    const plan = await prisma.plan.create({ data: { userId: alice.userId, intent: 'Concert', title: 'Mon plan', date: new Date(evening(10)), content: { secret: 'plan-prive' } } });
    const meet = await propose(alice, path, { planId: plan.id });
    const [o1, o2] = (await read(alice, meet)).options.map((o: any) => o.id);

    // Le plan maître reste à son autrice : ni identifiant, ni lecture, ni modification.
    expect((await read(alice, meet)).planId).toBe(plan.id);
    expect(JSON.stringify(await read(bob, meet))).not.toContain(plan.id);
    expect((await bob.get(`/api/v1/planner/plans/${plan.id}`)).status).toBe(404);
    expect((await bob.post(meet + '/choose', { optionId: o1 })).status).toBe(404);
    expect((await bob.post(meet + '/cancel')).status).toBe(404);
    expect((await bob.del(meet)).status).toBe(404);
    expect((await bob.post(path + '/meets', { clientId: randomUUID(), title: 'Le mien', options: slots(), planId: plan.id })).status).toBe(404);

    // Alice et Bob d'accord sur le premier, Chloé non : une majorité ne suffit pas.
    expect((await answer(alice, meet, { [o1]: true, [o2]: true })).status).toBe(204);
    expect((await alice.post(meet + '/choose', { optionId: o1 })).body.error.code).toBe('answers_missing');
    const both = await Promise.all([answer(bob, meet, { [o1]: true, [o2]: true }), answer(chloe, meet, { [o1]: false, [o2]: true })]);
    expect(both.map((r) => r.status)).toEqual([204, 204]);
    const seen = await read(alice, meet);
    expect(seen.options.map((o: any) => [o.yes, o.waiting, o.state])).toEqual([[2, 0, 'CONFLICT'], [3, 0, 'COMMON']]);
    expect((await alice.post(meet + '/choose', { optionId: o1, withoutAnswers: true })).body.error.code).toBe('not_common');

    // Un seul créneau commun ; deux appuis ne créent qu'une sortie.
    const chosen = await Promise.all([alice.post(meet + '/choose', { optionId: o2, meetingPoint: 'Devant la gare' }), alice.post(meet + '/choose', { optionId: o2, meetingPoint: 'Devant la gare' })]);
    expect(chosen.map((r) => r.status).sort()).toEqual([200, 201]);
    expect(new Set(chosen.map((r) => r.body.outingId)).size).toBe(1);
    expect((await answer(bob, meet, {})).body.error.code).toBe('meet_closed');
    const outing = `${path}/outings/${chosen[0].body.outingId}`;
    // Disponible n'est pas engagé : personne n'est inscrit d'office.
    expect(await read(bob, outing)).toMatchObject({ going: 0, myDecision: null, meetingPoint: 'Devant la gare', location: place.name });
    for (const u of [alice, bob, chloe]) expect((await u.put(outing + '/rsvp', { decision: 'GOING' })).status).toBe(204);
    const task = (await alice.post(outing + '/tasks', { clientId: randomUUID(), label: 'Appeler la salle' })).body.id;
    expect((await chloe.put(`${outing}/tasks/${task}`, { action: 'claim' })).status).toBe(204);
    expect((await read(bob, outing)).tasks[0]).toMatchObject({ assignee: 'Chloe', toReassign: false });

    // Désistement : la tâche redevient libre et se signale.
    expect((await chloe.put(outing + '/rsvp', { decision: 'NOT_GOING' })).status).toBe(204);
    expect((await read(bob, outing)).tasks[0]).toMatchObject({ assignee: null, toReassign: true });

    // Changement important : Bob doit redire oui, Chloé n'est pas relancée, Alice décide pour elle.
    const change = await alice.put(outing, { startAt: after(slots()[1].startAt, 1) });
    expect(change.body).toEqual({ important: true, askedAgain: 1 });
    expect(await read(bob, outing)).toMatchObject({ myDecision: null, reconfirm: true, going: 1 });
    expect((await bob.get(root + '/activity')).body.items.some((i: any) => i.kind === 'OUTING')).toBe(true);
    expect((await bob.put(outing, { title: 'Pris par Bob' })).status).toBe(404);
    expect((await alice.put(outing, { title: 'Concert à trois' })).body).toEqual({ important: false, askedAgain: 0 });
    await bob.put(outing + '/rsvp', { decision: 'GOING' });
    expect(await read(bob, outing)).toMatchObject({ myDecision: 'GOING', reconfirm: false, going: 2, title: 'Concert à trois' });
    expect(await prisma.plan.findUniqueOrThrow({ where: { id: plan.id } })).toMatchObject({ title: 'Mon plan', status: 'DRAFT', content: { secret: 'plan-prive' } });
  });

  it('« sans moi » libère le groupe, sans décider à la place de la personne', async () => {
    const [a, b, c] = [await join('Alix'), await join('Basile'), await join('Camille')];
    const path = await makeGroup(a, b, c);
    const meet = await propose(a, path);
    const [o1] = (await read(a, meet)).options.map((o: any) => o.id);
    await answer(a, meet, { [o1]: true });
    await answer(b, meet, { [o1]: false });
    await b.put(meet + '/meeting-point', { text: 'Près de la mairie' });
    expect((await read(a, meet)).meetingPoints).toEqual([{ text: 'Près de la mairie', alias: 'Basile', mine: false }]);
    expect((await answer(b, meet, { [o1]: true }, { declined: true })).status).toBe(400);
    expect((await answer(b, meet, {}, { declined: true })).status).toBe(204);
    const seen = await read(a, meet);
    expect(seen).toMatchObject({ people: 2, declined: 1, meetingPoints: [] });
    expect(seen.options[0]).toMatchObject({ yes: 1, waiting: 1, state: 'WAITING' });
    // Camille se tait : il faut le reconnaître, et elle n'est pas comptée présente.
    expect((await a.post(meet + '/choose', { optionId: o1 })).body.error.code).toBe('answers_missing');
    const r = await a.post(meet + '/choose', { optionId: o1, withoutAnswers: true });
    expect(r.status).toBe(201);
    expect((await read(c, `${path}/outings/${r.body.outingId}`)).going).toBe(0);
  });
});

describe('F11 — ce qui reste privé', () => {
  it('faisabilité pour soi seul : aucun seuil ni motif dans les réponses, l’export ou l’activité des autres', async () => {
    const [a, b, c] = [await join('Agathe'), await join('Benoit'), await join('Cyril')];
    const path = await makeGroup(a, b, c);
    const meet = await propose(a, path);
    const options = (await read(b, meet)).options;
    await b.patch('/api/v1/me/profile', { ...needsConsent, city: 'Testville', mobilityModes: ['electric_wheelchair'], transportPrefs: ['taxi'], sensitive: { accessNeeds: ['step_free_entrance', 'wide_door'], minDoorWidthCm: 83 } });
    await c.patch('/api/v1/me/profile', { city: 'Testville', transportPrefs: ['taxi'] });
    const mine = await b.post(meet + '/feasibility', { door: { tripMinutes: 20 } });
    expect(mine.status, JSON.stringify(mine.body)).toBe(200);
    expect(mine.body.items).toHaveLength(2);
    expect(mine.body.items[0].verdict).toBe('refused');
    expect(JSON.stringify(mine.body.items[0].reasons)).toContain('83');
    const other = await c.post(meet + '/feasibility', { door: { tripMinutes: 20 } });
    expect(other.body.items[0].verdict).not.toBe('refused');
    // Un identifiant ou une heure à la milliseconde peut contenir « 83 » par hasard : seul le reste compte.
    const words = (v: unknown) => JSON.stringify(v).replace(/[0-9a-f]{8}-[0-9a-f-]{27}|\d{4}-\d\d-\d\dT[\d:.]+(Z|[+-]\d\d:\d\d)/g, '');
    expect(words(other.body)).not.toContain('83');
    // Le calcul n'a rien enregistré ni répondu à la place de la personne.
    expect((await read(a, meet)).options[0]).toMatchObject({ waiting: 3, yes: 0 });

    // Un motif est refusé par l'API : il ne peut pas être envoyé par erreur.
    expect((await b.put(meet + '/answer', { choices: [{ optionId: options[0].id, ok: false, reason: 'porte trop étroite' }] })).status).toBe(400);
    expect((await b.put(meet + '/answer', { choices: [], reason: 'porte trop étroite' })).status).toBe(400);
    await answer(b, meet, { [options[0].id]: false, [options[1].id]: true });
    await answer(c, meet, { [options[0].id]: true, [options[1].id]: true }, { share: true });
    const seen = await read(a, meet);
    // Pseudos : seulement qui l'a choisi, seulement sur un oui.
    expect(seen.options.map((o: any) => o.names)).toEqual([['Cyril'], ['Cyril']]);
    expect(words(seen)).not.toMatch(/Benoit|minDoor|refused|étroit|83/);
    const exported = JSON.stringify((await a.get('/api/v1/me/export')).body);
    expect(exported).toContain('Concert ensemble');
    expect(exported).not.toMatch(/minDoorWidthCm":83|étroit/);
    expect(JSON.stringify((await a.get(root + '/activity')).body)).not.toContain('Benoit');
    // Texte chiffré en base.
    const raw = await prisma.$queryRaw<{ title: string }[]>`SELECT "title" FROM "TogetherMeet" WHERE "groupId" = ${path.split('/').pop()!}`;
    expect(raw[0].title).toMatch(/^v1\./);
  });

  it('autre créneau : calculé pour soi, puis proposé explicitement ; les autres doivent répondre', async () => {
    const [a, b] = [await join('Anouk'), await join('Bilal')];
    const path = await makeGroup(a, b);
    const meet = await propose(a, path);
    const [o1] = (await read(b, meet)).options.map((o: any) => o.id);
    await b.patch('/api/v1/me/profile', { city: 'Testville', transportPrefs: ['taxi'] });
    const alt = await b.post(meet + '/alternatives', { optionId: o1, door: { tripMinutes: 20 } });
    expect(alt.status, JSON.stringify(alt.body)).toBe(200);
    expect(alt.body.items.length).toBeGreaterThan(0);
    const s = alt.body.items[0];
    expect(new Date(s.startAt).getTime()).not.toBe(new Date(slots()[0].startAt).getTime());
    const body = { startAt: s.startAt, endAt: s.endAt, placeId: s.placeId };
    const two = [await b.post(meet + '/options', body), await b.post(meet + '/options', body)];
    expect(new Set(two.map((r) => r.body.id)).size).toBe(1);
    expect((await read(a, meet)).options[2]).toMatchObject({ suggested: true, yes: 1, waiting: 1, state: 'WAITING', mine: null });
    expect((await a.get(root + '/activity')).body.items.some((i: any) => i.kind === 'MEET')).toBe(true);
    // Lieu hors annuaire : inconnu, jamais une suggestion inventée.
    const free = await propose(a, path, { options: [{ startAt: evening(20), label: 'Chez un ami' }, { startAt: evening(21), label: 'Chez un ami' }] });
    const fo = (await read(b, free)).options[0].id;
    expect((await b.post(free + '/feasibility', {})).body.items[0].verdict).toBe('unknown');
    expect((await b.post(free + '/alternatives', { optionId: fo })).body).toMatchObject({ items: [], checked: false });
  });

  it('aperçu avant partage : ce que lira le groupe, rien n’est enregistré', async () => {
    const [a, b] = [await join('Ariane'), await join('Bruno')];
    const path = await makeGroup(a, b);
    const r = await a.post(path + '/meets/preview', { title: 'Concert ensemble', options: slots() });
    expect(r.body).toMatchObject({ readers: ['Bruno'], meet: { author: { alias: 'Ariane' }, canManage: false, planId: null } });
    expect(await read(a, path + '/meets')).toEqual({ items: [] });
    expect((await b.post(path + '/meets/preview', { title: 'Concert', options: slots() })).status).toBe(404);
    expect((await a.post(path + '/meets', { clientId: randomUUID(), title: 'Un seul', options: slots().slice(0, 1) })).status).toBe(400);
    const same = { clientId: randomUUID(), title: 'Concert ensemble', options: slots() };
    expect([(await a.post(path + '/meets', same)).status, (await a.post(path + '/meets', same)).status, (await a.post(path + '/meets', { ...same, title: 'Autre titre' })).status]).toEqual([201, 200, 409]);
  });
});

describe('F11 — rôles, départ, blocage et liens', () => {
  it('lecteur : lit tout, n’écrit rien, ne compte pas', async () => {
    const [a, b, c] = [await join('Aicha'), await join('Boris'), await join('Celia')];
    const path = await makeGroup(a, b, c);
    const meet = await propose(a, path);
    const [o1] = (await read(a, meet)).options.map((o: any) => o.id);
    await answer(c, meet, { [o1]: false });
    const cid = (await read(a, path)).members.find((m: any) => m.profile.alias === 'Celia').id;
    expect((await b.put(`${path}/members/${cid}/role`, { role: 'READER' })).status).toBe(404);
    expect((await a.put(`${path}/members/${cid}/role`, { role: 'READER' })).status).toBe(204);
    expect((await read(c, path)).myRole).toBe('READER');
    expect(await read(a, meet)).toMatchObject({ people: 2 });
    expect((await read(a, meet)).options[0].state).toBe('WAITING');
    expect((await read(c, meet)).canAnswer).toBe(false);
    for (const r of [
      await answer(c, meet, { [o1]: true }), await c.post(path + '/messages', { clientId: randomUUID(), content: 'Bonjour' }),
      await c.post(meet + '/options', slots()[0]), await c.put(meet + '/meeting-point', { text: 'Ici' }),
      await c.post(path + '/polls', { clientId: randomUUID(), kind: 'ACTIVITY', title: 'Quoi ?', options: [{ label: 'A' }, { label: 'B' }] }),
    ]) expect(r.body.error.code).toBe('reader_only');
    expect((await c.get(root + '/activity')).body.items.filter((i: any) => i.kind === 'MEET')).toEqual([]);
    const own = (await read(a, path)).members.find((m: any) => m.mine).id;
    expect((await a.put(`${path}/members/${own}/role`, { role: 'READER' })).status).toBe(404);
  });

  it('départ du groupe et blocage : plus aucun accès, réponses effacées', async () => {
    const [a, b, c] = [await join('Armel'), await join('Bianca'), await join('Corentin')];
    const path = await makeGroup(a, b, c);
    const meet = await propose(a, path);
    const [o1] = (await read(a, meet)).options.map((o: any) => o.id);
    await answer(a, meet, { [o1]: true });
    await answer(b, meet, { [o1]: false });
    await answer(c, meet, { [o1]: true }, { share: true });
    expect((await b.del(path + '/membership')).status).toBe(204);
    expect((await b.get(meet)).status).toBe(404);
    expect((await read(a, meet)).options[0]).toMatchObject({ yes: 2, waiting: 0, state: 'COMMON' });
    expect((await a.put(root + '/blocks', { profileId: c.pid })).status).toBe(204);
    for (const r of [await c.get(meet), await c.post(meet + '/feasibility', {}), await answer(c, meet, { [o1]: true })]) expect(r.status).toBe(404);
    expect(JSON.stringify(await read(a, meet))).not.toContain('Corentin');
  });

  it('lien : aperçu minimal, accord explicite, expiré, fermé depuis un autre appareil, retiré, bloqué, mineur', async () => {
    const [a, b, c, d] = [await join('Aurore'), await join('Bastien'), await join('Cassandre'), await join('Dorian')];
    const teen = await join('Elio', { year: new Date().getFullYear() - 16, month: 1 });
    const path = await makeGroup(a);
    await propose(a, path);
    const made = await a.post(path + '/links', { role: 'READER', hours: 1 });
    expect(made.status).toBe(201);
    const { code, id: linkId } = made.body;
    expect(code).toMatch(/^[0-9A-Z]{4}(-[0-9A-Z]{4}){2}$/);
    expect(JSON.stringify(await read(a, path + '/links'))).not.toContain(code);
    expect(JSON.stringify(await prisma.togetherGroupLink.findUnique({ where: { id: linkId } }))).not.toContain(code.replace(/-/g, ''));
    expect((await b.post(path + '/links', {})).status).toBe(404);

    const preview = await b.post(root + '/links/preview', { code: ` ${code.toLowerCase().replace(/-/g, ' ')} ` });
    expect(preview.body).toMatchObject({ groupName: 'Sorties du samedi', owner: { alias: 'Aurore' }, role: 'READER', alreadyMember: false, groupId: null });
    expect(JSON.stringify(preview.body)).not.toContain('Concert');
    expect((await read(b, root + '/groups')).items).toEqual([]);
    expect((await b.post(root + '/links/join', { code })).status).toBe(400);
    expect((await b.post(root + '/links/join', { code, accept: true })).status).toBe(200);
    expect((await read(b, path)).myRole).toBe('READER');

    // Personne bloquée, mineure ou code faux : la même réponse, mot pour mot.
    await a.put(root + '/blocks', { profileId: d.pid });
    const no = [await d.post(root + '/links/preview', { code }), await teen.post(root + '/links/preview', { code }), await c.post(root + '/links/preview', { code: 'AAAA-AAAA-AAAA' })];
    expect(no.map((r) => r.status)).toEqual([404, 404, 404]);
    expect(new Set(no.map((r) => JSON.stringify(r.body.error))).size).toBe(1);

    // Retirer quelqu'un ferme les liens : il ne revient pas avec le même.
    const bid = (await read(a, path)).members.find((m: any) => m.profile.alias === 'Bastien').id;
    await a.del(`${path}/members/${bid}`);
    expect((await b.post(root + '/links/join', { code, accept: true })).status).toBe(404);

    // Fermé depuis une deuxième connexion du même compte.
    const second = (await a.post(path + '/links', { hours: 24 })).body;
    const login = await request(app).post('/api/v1/auth/login').send({ email: a.email, password: a.password });
    expect((await request(app).delete(`${path}/links/${second.id}`).set('authorization', `Bearer ${login.body.accessToken}`)).status).toBe(204);
    expect((await c.post(root + '/links/join', { code: second.code, accept: true })).status).toBe(404);
    // Expiré.
    const third = (await a.post(path + '/links', { hours: 24 })).body;
    await prisma.togetherGroupLink.update({ where: { id: third.id }, data: { expiresAt: new Date(Date.now() - 1000) } });
    expect((await c.post(root + '/links/preview', { code: third.code })).status).toBe(404);
  });

  it('entre mineurs, un code ne remplace pas un contact accepté', async () => {
    const birth = { year: new Date().getFullYear() - 16, month: 1 };
    const [a, b] = [await join('Ado Un', birth), await join('Ado Deux', birth)];
    const path = await makeGroup(a);
    const { code } = (await a.post(path + '/links', {})).body;
    expect((await b.post(root + '/links/join', { code, accept: true })).status).toBe(404);
    await friends(a, b);
    expect((await b.post(root + '/links/join', { code, accept: true })).status).toBe(200);
  });
});

/** Réponses communes serveur et app : FIXTURES=1 npx vitest run tests/f11.group-meets.test.ts */
it.runIf(process.env.FIXTURES)('fixtures de l’app', async () => {
  const [a, b, c] = [await join('Alice'), await join('Bob'), await join('Chloe')];
  const path = await makeGroup(a, b, c);
  const demo = await prisma.place.create({ data: { name: 'Salle fictive', category: 'CONCERT_VENUE', address: '1 rue du Test', city: 'Testville', latitude: 48, longitude: 6, isDemo: true, attributes: { create: [{ key: 'DOOR_WIDTH_CM', value: '79', status: 'VERIFIED' }] } } });
  const options = slots().map((s) => ({ ...s, placeId: demo.id }));
  const preview = (await a.post(path + '/meets/preview', { title: 'Concert ensemble', options })).body;
  const meet = await propose(a, path, { options });
  const [o1, o2] = (await read(a, meet)).options.map((o: any) => o.id);
  await answer(b, meet, { [o1]: true, [o2]: true }, { share: true });
  await answer(c, meet, { [o1]: false, [o2]: true });
  await c.put(meet + '/meeting-point', { text: 'Devant la gare' });
  await b.patch('/api/v1/me/profile', { ...needsConsent, city: 'Testville', transportPrefs: ['taxi'], sensitive: { accessNeeds: ['wide_door'], minDoorWidthCm: 83 } });
  const out = {
    preview, organizer: await read(a, meet), member: await read(b, meet),
    feasibility: (await b.post(meet + '/feasibility', { door: { tripMinutes: 20 } })).body,
    alternatives: (await a.post(meet + '/alternatives', { optionId: o1, door: { tripMinutes: 20 } })).body,
    link: (await a.post(path + '/links', { hours: 24 })).body,
  };
  writeFileSync('../mobile/test/fixtures/group_meets.json', JSON.stringify(out, null, 1) + '\n');
  await prisma.place.delete({ where: { id: demo.id } });
});
