import './clock';
import { writeFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { adultConsent, consentingUser, grantNeeds, newUser, type TestUser } from './helpers';
import { addLocalDays, atLocalTime, fromLocalDateStr, localDateStr, localWeekday } from '../src/lib/tz';

const life = '/api/v1/life/help';
const tog = '/api/v1/together';
const TZ = 'Europe/Paris';
const ok = async <T = any>(r: Promise<{ status: number; body: T }>, status?: number) => {
  const x = await r;
  if (status ? x.status !== status : x.status >= 300) throw new Error(`${x.status} ${JSON.stringify(x.body)}`);
  return x.body as T;
};
const code = async (r: Promise<{ status: number; body: any }>) => { const x = await r; return `${x.status} ${x.body?.error?.code}`; };

/** Vendredis à venir, à partir de la semaine prochaine. */
const fridays = (() => {
  let d = addLocalDays(new Date(), 2, TZ);
  while (localWeekday(d, TZ) !== 5) d = addLocalDays(d, 1, TZ);
  return [0, 1, 2, 3].map((n) => localDateStr(addLocalDays(d, 7 * n, TZ), TZ));
})();
const at = (date: string, hhmm: string) => atLocalTime(fromLocalDateStr(date, TZ), hhmm, TZ).toISOString();
const uuid = () => crypto.randomUUID();
const alias = (() => { let n = 0; return (s: string) => `${s} ${String.fromCharCode(97 + (n++ % 26))}${String.fromCharCode(97 + Math.floor(Math.random() * 26))}`; })();

async function together(u: TestUser, name: string) {
  const a = alias(name);
  await ok(u.put(`${tog}/me`, { ...adultConsent, alias: a, interests: [], discoverable: false }));
  return { alias: a, profileId: (await prisma.togetherProfile.findUniqueOrThrow({ where: { userId: u.userId } })).id };
}
async function connect(a: TestUser, b: TestUser) {
  const [x, y] = await Promise.all([a, b].map((u) => prisma.togetherProfile.findUniqueOrThrow({ where: { userId: u.userId } })));
  const [lowId, highId] = [x.id, y.id].sort();
  return (await prisma.togetherConnection.create({ data: { lowId, highId, requestedBy: x.id, acceptedAt: new Date() } })).id;
}
async function setup(helpers = 1) {
  const owner = await consentingUser();
  await together(owner, 'Camille');
  const people = [];
  for (let i = 0; i < helpers; i++) {
    const u = await newUser();
    const p = await together(u, 'Aidant');
    people.push({ u, ...p, link: await connect(owner, u) });
  }
  return { owner, people };
}
const weekly = (over = {}) => ({ clientId: uuid(), mode: 'ASKED', title: 'Aide au coucher', note: 'Lève-personne dans la chambre', freq: 'WEEKLY', byWeekday: [5], startsOn: fridays[0], windowStart: '18:00', windowEnd: '19:00', durationMinutes: 60, ...over });
const once = (over = {}) => ({ clientId: uuid(), mode: 'ASKED', title: 'M’aider à m’habiller', startsOn: fridays[0], windowStart: '17:00', windowEnd: '18:00', durationMinutes: 60, ...over });
const slots = (n: any) => Object.fromEntries(n.slots.map((s: any) => [s.date, s]));

describe('recette F16', () => {
  it('chaque vendredi, deuxième vendredi seul déplacé, accès retiré, ancien lien fermé', async () => {
    const { owner, people: [sam] } = await setup();
    const need = await ok(owner.post(life, weekly()), 201);
    // Rien n'est couvert tant que personne n'a accepté.
    expect(slots(need)[fridays[0]].state).toBe('TO_COVER');
    const ask = await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: sam.link }), 201);
    let n = await ok(owner.get(`${life}/${need.id}`));
    expect(slots(n)[fridays[0]]).toMatchObject({ state: 'PENDING', who: null });

    const link = `${tog}/help/received/${ask.id}`;
    const seen = await ok(sam.u.get(link));
    expect(seen).toMatchObject({ task: 'Aide au coucher', series: true, recurrenceLabel: 'chaque vendredi', state: 'PENDING', clashes: [] });
    expect(JSON.stringify(seen)).not.toContain('Lève-personne');
    await ok(sam.u.post(`${link}/answer`, { answer: 'ACCEPT' }));

    n = await ok(owner.get(`${life}/${need.id}`));
    for (const f of fridays) expect(slots(n)[f]).toMatchObject({ state: 'COVERED', startAt: at(f, '18:00'), who: { name: sam.alias } });

    // Seul le deuxième vendredi bouge, et l'accord de 18 h ne vaut pas pour 20 h.
    n = await ok(owner.put(`${life}/${need.id}/days/${fridays[1]}`, { kind: 'MOVE', startAt: at(fridays[1], '20:00') }));
    expect(slots(n)[fridays[1]]).toMatchObject({ state: 'PENDING', moved: true, startAt: at(fridays[1], '20:00'), gap: 'MOVED' });
    for (const f of [0, 2, 3]) expect(slots(n)[fridays[f]]).toMatchObject({ state: 'COVERED', moved: false, startAt: at(fridays[f], '18:00') });

    const received = (await ok(sam.u.get(`${tog}/help/received`))).items;
    expect(received).toHaveLength(2);
    const moved = received.find((r: any) => !r.series);
    expect(moved).toMatchObject({ state: 'PENDING', slots: [{ date: fridays[1], startAt: at(fridays[1], '20:00'), moved: true }] });
    expect(received.find((r: any) => r.series).slots.map((s: any) => s.date)).not.toContain(fridays[1]);
    await ok(sam.u.post(`${tog}/help/received/${moved.id}/answer`, { answer: 'ACCEPT' }));
    n = await ok(owner.get(`${life}/${need.id}`));
    expect(slots(n)[fridays[1]]).toMatchObject({ state: 'COVERED', startAt: at(fridays[1], '20:00') });

    // Planning : la même vérité, et un ancien lien fermé après le retrait.
    const day = (f: string) => owner.get(`/api/v1/life/agenda?from=${at(f, '00:00')}&to=${at(f, '23:59')}`);
    expect((await ok(day(fridays[1]))).items).toContainEqual(expect.objectContaining({ kind: 'help', startAt: at(fridays[1], '20:00'), helperName: sam.alias }));
    await ok(owner.del(`${tog}/help/asks/${ask.id}`), 204);
    expect(await code(sam.u.get(link))).toBe('404 not_found');
    expect(await code(sam.u.get(`${tog}/help/received/${moved.id}`))).toBe('404 not_found');
    expect(await code(sam.u.post(`${link}/answer`, { answer: 'ACCEPT' }))).toBe('404 not_found');
    expect((await ok(sam.u.get(`${tog}/help/received`))).items).toEqual([]);
    n = await ok(owner.get(`${life}/${need.id}`));
    expect(fridays.map((f) => slots(n)[f].state)).toEqual(['TO_COVER', 'TO_COVER', 'TO_COVER', 'TO_COVER']);
    const agenda = await ok(day(fridays[0]));
    expect(agenda.issues).toContainEqual(expect.objectContaining({ kind: 'help_to_cover' }));
    expect(agenda.items.filter((i: any) => i.kind === 'help')).toEqual([expect.objectContaining({ toCover: 'TO_COVER', helperName: null })]);
  });

  it('deux acceptations au même instant : une seule affectation, réponse claire à l’autre', async () => {
    for (let round = 0; round < 4; round++) {
      const { owner, people } = await setup(2);
      const need = await ok(owner.post(life, round % 2 ? weekly() : once()), 201);
      const asks: { id: string }[] = [];
      for (const p of people) asks.push(await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: p.link }), 201));
      const answers = await Promise.all(people.map((p, i) => p.u.post(`${tog}/help/received/${asks[i].id}/answer`, { answer: 'ACCEPT' })));
      expect(answers.map((r) => r.status).sort()).toEqual([200, 409]);
      const lost = answers.findIndex((r) => r.status === 409);
      expect(answers[lost].body.error).toMatchObject({ code: 'help_taken', message: expect.stringContaining('déjà accepté') });
      expect(await prisma.helpAsk.count({ where: { needId: need.id, state: 'ACCEPTED' } })).toBe(1);
      // Le second voit que c'est réglé, sans savoir par qui.
      const view = await ok(people[lost].u.get(`${tog}/help/received/${asks[lost].id}`));
      expect(view.state).toBe('TAKEN');
      expect(JSON.stringify(view)).not.toContain(people[1 - lost].alias);
      const n = await ok(owner.get(`${life}/${need.id}`));
      expect(slots(n)[fridays[0]].who.name).toBe(people[1 - lost].alias);
    }
  });

  it('la base refuse elle-même une deuxième affectation', async () => {
    const { owner, people } = await setup(2);
    const need = await ok(owner.post(life, weekly()), 201);
    const data = (p: (typeof people)[0]) => ({ needId: need.id, connectionId: p.link, profileId: p.profileId, state: 'ACCEPTED' as const, replyBy: new Date() });
    await prisma.helpAsk.create({ data: data(people[0]) });
    await expect(prisma.helpAsk.create({ data: data(people[1]) })).rejects.toThrow();
  });
});

describe('demander et répondre', () => {
  it('aperçu identique à ce que lit la personne, sans rien envoyer', async () => {
    const { owner, people: [sam] } = await setup();
    const need = await ok(owner.post(life, once()), 201);
    const body = { needId: need.id, connectionId: sam.link, replyBy: at(fridays[0], '12:00') };
    const preview = await ok(owner.post(`${tog}/help/asks/preview`, body));
    expect(await prisma.helpAsk.count({ where: { needId: need.id } })).toBe(0);
    const { id: askId } = await ok(owner.post(`${tog}/help/asks`, body), 201);
    const { clashes, ...seen } = await ok(sam.u.get(`${tog}/help/received/${askId}`));
    expect(seen).toEqual({ ...preview.ask, id: askId });
    expect(preview.to).toBe(sam.alias);
    // Envoyer deux fois ne crée qu'une demande.
    expect((await ok(owner.post(`${tog}/help/asks`, body), 200)).id).toBe(askId);
  });

  it('proposition : créneau toujours à couvrir, départ signalé, jamais décalé tout seul', async () => {
    const { owner, people: [sam] } = await setup();
    const plan = await prisma.plan.create({ data: { userId: owner.userId, intent: 'x', title: 'Concert', status: 'CONFIRMED', date: new Date(at(fridays[0], '20:00')), content: { window: { departure: at(fridays[0], '18:10') } } } });
    const need = await ok(owner.post(life, once({ planId: plan.id })), 201);
    const ask = await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: sam.link }), 201);
    const answer = `${tog}/help/received/${ask.id}/answer`;
    expect(await code(sam.u.post(answer, { answer: 'ACCEPT', startAt: at(fridays[0], '17:30') }))).toBe('400 outside_window');
    expect(await code(sam.u.post(answer, { answer: 'PROPOSE', startAt: at(fridays[0], '17:00') }))).toBe('400 inside_window');
    const proposed = await ok(sam.u.post(answer, { answer: 'PROPOSE', startAt: at(fridays[0], '17:30') }));
    expect(JSON.stringify(proposed)).not.toContain('Concert');
    let n = await ok(owner.get(`${life}/${need.id}`));
    expect(n.slots[0].state).toBe('PROPOSED');
    expect(n.asks[0].proposal).toMatchObject({ startAt: at(fridays[0], '17:30'), departure: { title: 'Concert', lateMinutes: 20, suggested: at(fridays[0], '18:30') } });
    // Garder son horaire et redemander.
    await ok(owner.post(`${tog}/help/asks/${ask.id}/decision`, { accept: false }), 204);
    expect((await ok(sam.u.get(`${tog}/help/received/${ask.id}`))).state).toBe('PENDING');
    await ok(sam.u.post(answer, { answer: 'PROPOSE', startAt: at(fridays[0], '17:30') }));
    await ok(owner.post(`${tog}/help/asks/${ask.id}/decision`, { accept: true }), 204);
    n = await ok(owner.get(`${life}/${need.id}`));
    expect(n.slots[0]).toMatchObject({ state: 'COVERED', startAt: at(fridays[0], '17:30') });
    const after = await prisma.plan.findUniqueOrThrow({ where: { id: plan.id } });
    expect((after.content as any).window.departure).toBe(at(fridays[0], '18:10'));
    expect(after.updatedAt).toEqual(plan.updatedAt);
  });

  it('plage plus large que la durée : la personne choisit l’heure', async () => {
    const { owner, people: [sam] } = await setup();
    const need = await ok(owner.post(life, once({ windowStart: '14:00', windowEnd: '18:00', durationMinutes: 45 })), 201);
    const ask = await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: sam.link }), 201);
    await ok(sam.u.post(`${tog}/help/received/${ask.id}/answer`, { answer: 'ACCEPT', startAt: at(fridays[0], '17:15') }));
    expect((await ok(owner.get(`${life}/${need.id}`))).slots[0]).toMatchObject({ startAt: at(fridays[0], '17:15'), endAt: at(fridays[0], '18:00') });
  });

  it('délai passé : plus de réponse possible, créneau à couvrir', async () => {
    const { owner, people: [sam] } = await setup();
    const need = await ok(owner.post(life, once()), 201);
    const ask = await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: sam.link }), 201);
    await prisma.helpAsk.update({ where: { id: ask.id }, data: { replyBy: new Date(Date.now() - 1000) } });
    expect(await code(sam.u.post(`${tog}/help/received/${ask.id}/answer`, { answer: 'ACCEPT' }))).toBe('409 help_expired');
    const n = await ok(owner.get(`${life}/${need.id}`));
    expect([n.slots[0].state, n.asks[0].state]).toEqual(['TO_COVER', 'EXPIRED']);
    // Redemander relance la même demande.
    expect((await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: sam.link }), 201)).id).toBe(ask.id);
    await ok(sam.u.post(`${tog}/help/received/${ask.id}/answer`, { answer: 'DECLINE' }));
    expect((await ok(owner.get(`${life}/${need.id}`))).asks[0].state).toBe('DECLINED');
  });

  it('désistement d’une date : les autres semaines tiennent, un remplaçant peut être choisi', async () => {
    const { owner, people: [sam, lou] } = await setup(2);
    const need = await ok(owner.post(life, weekly()), 201);
    const ask = await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: sam.link }), 201);
    const mine = `${tog}/help/received/${ask.id}`;
    await ok(sam.u.post(`${mine}/answer`, { answer: 'ACCEPT' }));
    await ok(sam.u.post(`${mine}/answer`, { answer: 'QUIT', date: fridays[2] }));
    let n = await ok(owner.get(life));
    expect(n.coverage.gaps.filter((g: any) => fridays.includes(g.date)).map((g: any) => [g.date, g.gap])).toEqual([[fridays[2], 'QUIT']]);
    // Rétablir ne force pas la personne qui s'est désistée.
    await ok(owner.del(`${life}/${need.id}/days/${fridays[2]}`));
    expect(slots(await ok(owner.get(`${life}/${need.id}`)))[fridays[2]].state).toBe('TO_COVER');
    // Le remplaçant ne voit que cette date, pas la personne d'origine.
    const rep = await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: lou.link, date: fridays[2] }), 201);
    const seen = await ok(lou.u.get(`${tog}/help/received/${rep.id}`));
    expect(seen).toMatchObject({ series: false, recurrenceLabel: null, slots: [{ date: fridays[2] }] });
    expect(JSON.stringify(seen)).not.toContain(sam.alias);
    await ok(lou.u.post(`${tog}/help/received/${rep.id}/answer`, { answer: 'ACCEPT' }));
    n = slots(await ok(owner.get(`${life}/${need.id}`)));
    expect(fridays.map((f) => n[f].who?.name)).toEqual([sam.alias, sam.alias, lou.alias, sam.alias]);
  });

  it('bloquer retire l’accès ; un inconnu, un tiers ou un contact non accepté ne peuvent rien', async () => {
    const { owner, people: [sam] } = await setup();
    const stranger = await consentingUser();
    await together(stranger, 'Inconnu');
    const need = await ok(owner.post(life, weekly()), 201);
    const { id: askId } = await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: sam.link }), 201);
    for (const u of [stranger, owner]) expect(await code(u.get(`${tog}/help/received/${askId}`))).toBe('404 not_found');
    // La personne qui aide n'administre pas le besoin.
    expect(await code(sam.u.get(`${life}/${need.id}`))).toBe('404 not_found');
    expect(await code(sam.u.put(`${life}/${need.id}/days/${fridays[0]}`, { kind: 'SKIP' }))).toBe('404 not_found');
    expect(await code(sam.u.del(`${life}/${need.id}`))).toBe('404 not_found');
    expect(await code(sam.u.del(`${tog}/help/asks/${askId}`))).toBe('404 not_found');
    expect(await code(sam.u.post(`${tog}/help/asks/${askId}/decision`, { accept: true }))).toBe('404 not_found');
    expect(await code(stranger.post(`${tog}/help/asks`, { needId: need.id, connectionId: sam.link }))).toBe('404 not_found');
    await ok(sam.u.post(`${tog}/help/received/${askId}/answer`, { answer: 'ACCEPT' }));
    await ok(sam.u.put(`${tog}/blocks`, { profileId: (await prisma.togetherProfile.findUniqueOrThrow({ where: { userId: owner.userId } })).id }), 204);
    expect(await code(sam.u.get(`${tog}/help/received/${askId}`))).toBe('404 not_found');
    expect(slots(await ok(owner.get(`${life}/${need.id}`)))[fridays[0]].state).toBe('TO_COVER');
  });

  it('trois demandes ouvertes au plus : pas de diffusion en groupe', async () => {
    const { owner, people } = await setup(4);
    const need = await ok(owner.post(life, once()), 201);
    for (const p of people.slice(0, 3)) await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: p.link }), 201);
    expect(await code(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: people[3].link }))).toBe('409 help_too_many_asks');
  });
});

describe('noter, modifier, nouveautés', () => {
  const helper = (u: TestUser, name: string) => ok(u.post('/api/v1/life/helpers', { name, role: 'HOME_AIDE' }), 201);

  it('aide déjà convenue : couverte sans contacter personne, une absence rouvre le créneau, un remplaçant du jour le couvre', async () => {
    const owner = await consentingUser();
    const [nadia, paul] = [await helper(owner, 'Nadia'), await helper(owner, 'Paul')];
    expect(await code(owner.post(life, weekly({ mode: 'NOTED' })))).toBe('400 validation_error');
    const need = await ok(owner.post(life, weekly({ mode: 'NOTED', helperId: nadia.id })), 201);
    expect(slots(need)[fridays[0]]).toMatchObject({ state: 'COVERED', who: { name: 'Nadia' } });
    await ok(owner.post(`/api/v1/life/helpers/${nadia.id}/absences`, { startAt: at(fridays[1], '00:00'), endAt: at(fridays[1], '23:59') }), 201);
    let n = await ok(owner.get(`${life}/${need.id}`));
    expect(slots(n)[fridays[1]]).toMatchObject({ state: 'TO_COVER', gap: 'ABSENT' });
    n = await ok(owner.put(`${life}/${need.id}/days/${fridays[1]}`, { kind: 'COVER', helperId: paul.id }));
    expect(slots(n)[fridays[1]].who.name).toBe('Paul');
    // Déplacer : couvert seulement si c'est convenu.
    n = await ok(owner.put(`${life}/${need.id}/days/${fridays[2]}`, { kind: 'MOVE', startAt: at(fridays[2], '21:00') }));
    expect(slots(n)[fridays[2]].state).toBe('TO_COVER');
    await ok(owner.del(`${life}/${need.id}/days/${fridays[2]}`));
    n = await ok(owner.put(`${life}/${need.id}/days/${fridays[2]}`, { kind: 'MOVE', startAt: at(fridays[2], '21:00'), agreed: true }));
    expect(slots(n)[fridays[2]]).toMatchObject({ state: 'COVERED', startAt: at(fridays[2], '21:00') });
    n = await ok(owner.put(`${life}/${need.id}/days/${fridays[3]}`, { kind: 'UNCOVER' }));
    expect(slots(n)[fridays[3]].state).toBe('TO_COVER');
    n = await ok(owner.del(`${life}/${need.id}/days/${fridays[3]}`));
    expect(slots(n)[fridays[3]].state).toBe('COVERED');
  });

  it('chevauchements visibles dans la couverture', async () => {
    const owner = await consentingUser();
    const nadia = await helper(owner, 'Nadia');
    await ok(owner.post(life, weekly({ mode: 'NOTED', helperId: nadia.id })), 201);
    await ok(owner.post(life, once({ mode: 'NOTED', helperId: nadia.id, title: 'Repas', windowStart: '18:30', windowEnd: '19:30' })), 201);
    const { coverage } = await ok(owner.get(life));
    expect(coverage.overlaps).toHaveLength(1);
    expect([coverage.overlaps[0].a.title, coverage.overlaps[0].b.title]).toEqual(['Aide au coucher', 'Repas']);
  });

  it('modifier l’horaire annule l’accord donné et redemande', async () => {
    const { owner, people: [sam] } = await setup();
    const body = weekly();
    const need = await ok(owner.post(life, body), 201);
    const ask = await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: sam.link }), 201);
    await ok(sam.u.post(`${tog}/help/received/${ask.id}/answer`, { answer: 'ACCEPT' }));
    // La note personnelle ne redemande rien à personne.
    let n = await ok(owner.put(`${life}/${need.id}`, { ...body, note: 'Autre note' }));
    expect(slots(n)[fridays[0]].state).toBe('COVERED');
    n = await ok(owner.put(`${life}/${need.id}`, { ...body, windowStart: '19:00', windowEnd: '20:00' }));
    expect(slots(n)[fridays[0]]).toMatchObject({ state: 'PENDING', startAt: at(fridays[0], '19:00') });
    expect((await ok(sam.u.get(`${tog}/help/received`))).items).toEqual([expect.objectContaining({ state: 'PENDING', windowStart: '19:00' })]);
  });

  it('annulation d’une date signalée ; activité sans tâche ni horaire', async () => {
    const { owner, people: [sam] } = await setup();
    const need = await ok(owner.post(life, weekly()), 201);
    const ask = await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: sam.link }), 201);
    const kinds = async (u: TestUser) => (await ok(u.get(`${tog}/activity`))).items.map((i: any) => i.kind);
    expect(await kinds(sam.u)).toEqual(['HELP_ASK']);
    expect(JSON.stringify(await ok(sam.u.get(`${tog}/activity`)))).not.toContain('coucher');
    await ok(sam.u.post(`${tog}/help/received/${ask.id}/answer`, { answer: 'ACCEPT' }));
    expect([await kinds(sam.u), await kinds(owner)]).toEqual([[], ['HELP_ANSWER']]);
    await ok(owner.get(`${life}/${need.id}`));
    await expect.poll(() => kinds(owner)).toEqual([]);
    const n = await ok(owner.put(`${life}/${need.id}/days/${fridays[1]}`, { kind: 'SKIP' }));
    expect(slots(n)[fridays[1]].state).toBe('SKIPPED');
    expect(await kinds(sam.u)).toEqual(['HELP_CHANGE']);
    expect((await ok(sam.u.get(`${tog}/help/received/${ask.id}`))).slots.map((s: any) => s.date)).not.toContain(fridays[1]);
    await expect.poll(() => kinds(sam.u)).toEqual([]);
    expect(slots(await ok(owner.del(`${life}/${need.id}/days/${fridays[1]}`)))[fridays[1]].state).toBe('COVERED');
  });

  it('accord requis, export, retrait de l’accord', async () => {
    const u = await newUser();
    expect((await u.post(life, weekly())).status).toBe(403);
    await grantNeeds(u);
    const { owner, people: [sam] } = await setup();
    const need = await ok(owner.post(life, weekly()), 201);
    const { id: askId } = await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: sam.link }), 201);
    const raw = await prisma.$queryRaw<{ title: string }[]>`SELECT "title" FROM "HelpNeed" WHERE "id" = ${need.id}`;
    expect(raw[0].title).toMatch(/^v1\./);
    const mine = (await ok(owner.get('/api/v1/me/export'))).help;
    expect(mine.needs[0]).toMatchObject({ title: 'Aide au coucher', note: 'Lève-personne dans la chambre', asks: [{ state: 'PENDING' }] });
    const his = await ok(sam.u.get('/api/v1/me/export'));
    expect(his.help.given).toHaveLength(1);
    expect(JSON.stringify(his)).not.toContain('coucher');
    await ok(owner.del('/api/v1/me/consents/needs'));
    expect((await ok(owner.get(life))).items).toEqual([]);
    expect(await code(sam.u.get(`${tog}/help/received/${askId}`))).toBe('404 not_found');
  });

  it('plage de nuit et changement d’heure', async () => {
    const owner = await consentingUser();
    const nadia = await helper(owner, 'Nadia');
    const n = await ok(owner.post(life, once({ mode: 'NOTED', helperId: nadia.id, startsOn: '2027-03-27', windowStart: '23:30', windowEnd: '03:30', durationMinutes: 180 })), 201);
    // Nuit du passage à l'heure d'été : trois heures réelles, donc fin à 3 h 30 à l'horloge.
    expect(n.slots[0]).toMatchObject({ startAt: '2027-03-27T22:30:00.000Z', endAt: '2027-03-28T01:30:00.000Z', to: '2027-03-28T01:30:00.000Z' });
  });
});

it.skipIf(!process.env.FIXTURES)('fixtures communes avec l’app', async () => {
  const { owner, people: [sam, lou] } = await setup(2);
  await prisma.togetherProfile.update({ where: { id: sam.profileId }, data: { alias: 'Sam' } });
  await prisma.togetherProfile.update({ where: { id: lou.profileId }, data: { alias: 'Lou' } });
  await prisma.togetherProfile.update({ where: { userId: owner.userId }, data: { alias: 'Camille' } });
  const need = await ok(owner.post(life, weekly()));
  const { id: askId } = await ok(owner.post(`${tog}/help/asks`, { needId: need.id, connectionId: sam.link }));
  const received = await ok(sam.u.get(`${tog}/help/received/${askId}`));
  await ok(sam.u.post(`${tog}/help/received/${askId}/answer`, { answer: 'ACCEPT' }));
  await ok(sam.u.post(`${tog}/help/received/${askId}/answer`, { answer: 'QUIT', date: fridays[1] }));
  const plan = await prisma.plan.create({ data: { userId: owner.userId, intent: 'x', title: 'Concert', status: 'CONFIRMED', date: new Date(at(fridays[0], '20:00')), content: { window: { departure: at(fridays[0], '18:10') } } } });
  const single = await ok(owner.post(life, once({ planId: plan.id })));
  const two = await ok(owner.post(`${tog}/help/asks`, { needId: single.id, connectionId: lou.link }));
  await ok(lou.u.post(`${tog}/help/received/${two.id}/answer`, { answer: 'PROPOSE', startAt: at(fridays[0], '17:30') }));
  const preview = await ok(owner.post(`${tog}/help/asks/preview`, { needId: need.id, connectionId: lou.link, date: fridays[1] }));
  writeFileSync('../mobile/test/fixtures/human_help.json', `${JSON.stringify({ list: await ok(owner.get(life)), received, preview }, null, 1)}\n`);
});
