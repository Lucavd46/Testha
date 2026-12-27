import { randomUUID } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import type { Prisma } from '@prisma/client';
import { prisma } from '../src/lib/prisma';
import { encryptJson } from '../src/lib/crypto';
import { respond } from '../src/modules/assistant/orchestrator';
import { NETWORKS } from '../src/modules/move/networks';
import { buildSnapshot, setTransitSnapshots, transitSnapshot, type RawSnapshot, type Snapshot } from '../src/modules/move/transit';
import type { Op } from '../src/modules/planner/edit/ops';
import { parseEdit } from '../src/modules/planner/edit/phrases';
import { addStep, applyEdit, dropMessage, publicView, readEdit, rebaseEdit, setActions, undoStep, type EditAnswer } from '../src/modules/planner/edit/service';
import { buildPlan, planTitle, type PlanContent } from '../src/modules/planner/engine';
import { EMPTY_SENSITIVE, getFullProfile } from '../src/modules/profile/service';
import { adultConsent, newUser, type TestUser } from './helpers';

/**
 * F29 « Utiliser le Copilot pour plusieurs actions liées » : recette déterministe du fichier de vagues.
 * Ville, lieux, lignes et personnes ENTIÈREMENT FICTIFS. Jeudi 14 janvier 2027, 10 h ; dîner du samedi 16 à 19 h 30.
 * Le dernier trajet du retour part de l'arrêt à 22 h.
 */
const CITY = `Liaisonville ${Date.now()}`;
const TZ = 'Europe/Paris';
const NOW = new Date('2027-01-14T10:00:00+01:00');
const HOME = { lat: 45.75, lon: 4.83 };
const VENUE = { lat: 45.77, lon: 4.86 };
const PHRASE = 'Décale le restaurant de 30 minutes, garde mon retour et prépare un message pour le groupe';
const stop = (id: string, p: { lat: number; lon: number }) => ({ id, name: id === 'A' ? 'Arrêt Maison' : 'Arrêt Table', ...p, parent: null, gtfsWheelchair: 'yes' as const, osmWheelchair: null, osmId: null });

/** Toutes les 15 min dans les deux sens ; le retour s'arrête à 22 h. */
function network(): Snapshot {
  const trips: RawSnapshot['trips'] = [];
  for (let m = 9 * 60; m <= 23 * 60; m += 15) for (const way of [0, 1]) if (way === 0 || m <= 22 * 60) trips.push([0, 0, 0, 'yes', way, [m * 60, 15 * 60, 0]]);
  return buildSnapshot({
    source: { name: 'Réseau fictif', agency: 'Test', agencyUrl: 'https://exemple.invalid', agencyPhone: null, licence: 'test', url: 'https://exemple.invalid', feedVersion: null, validFrom: '20270101', validTo: '20270430', sha256: '', osmMatchedStops: 0, gtfsWheelchairStops: 0, gtfsWheelchairTrips: 0 } as unknown as RawSnapshot['source'],
    stops: [stop('A', HOME), stop('B', VENUE)], routes: [{ id: 'N1', short: 'N1', long: 'N1', type: 3, color: null }],
    services: [Array.from({ length: 31 }, (_, i) => `202701${String(i + 1).padStart(2, '0')}`)], headsigns: ['Direction fictive'], patterns: [[0, 1], [1, 0]], trips, transfers: [],
  }, NETWORKS.find((n) => n.id === 'tcl')!);
}

let u: TestUser;
let friend: TestUser;
let resto = '';
let resto2 = '';
let groupId = '';
let memberId = '';

async function venue(name: string) {
  return (await prisma.place.create({ data: { name, category: 'RESTAURANT', address: '1 rue Fictive', city: CITY, latitude: VENUE.lat, longitude: VENUE.lon, origin: 'COMMUNITY', attributes: { create: [{ key: 'ENTRANCE_STEP_FREE', value: 'yes', status: 'VERIFIED', verifiedAt: new Date('2026-12-20'), collectedAt: new Date('2026-12-20') }] } } })).id;
}
async function plan(status: 'DRAFT' | 'CONFIRMED' = 'DRAFT') {
  const text = 'Un restaurant samedi à 19h30';
  const c = await buildPlan(u.userId, text, await getFullProfile(u.userId), { now: NOW, forcePlaceId: resto });
  expect(hm(c.window!.end)).toBe('21:30');
  expect(c.travel).toMatchObject({ method: 'calculated', inbound: { departure: expect.anything() } });
  return prisma.plan.create({ data: { userId: u.userId, intent: text, title: planTitle(c), date: new Date(c.window!.start), status, content: c as unknown as Prisma.InputJsonValue } });
}
/** Sortie de groupe née de ce plan, comme après « Organiser à plusieurs ». */
async function share(planId: string) {
  const outing = await prisma.togetherGroupOuting.create({ data: { groupId, clientId: randomUUID(), title: 'Dîner du samedi', location: 'Table fictive', startAt: new Date('2027-01-16T19:30:00+01:00'), creatorId: memberId } });
  await prisma.togetherMeet.create({ data: { groupId, clientId: randomUUID(), creatorId: memberId, planId, title: 'Dîner du samedi', status: 'CHOSEN', outingId: outing.id } });
  return outing.id;
}
const step = (planId: string, revision: number, ...ops: Op[]) => addStep(u.userId, planId, ops, revision, NOW);
const live = (a: EditAnswer) => {
  if (!a.edit || a.edit.stale) throw new Error(`Aperçu attendu : ${JSON.stringify(a.choice ?? a.edit)}`);
  return a.edit;
};
const row = (a: EditAnswer, f: string) => live(a).rows.find((r) => r.field === f)!;
const hm = (iso: string) => new Date(iso).toLocaleTimeString('fr-FR', { timeZone: TZ, hour: '2-digit', minute: '2-digit' });
const content = async (id: string) => (await prisma.plan.findUniqueOrThrow({ where: { id } })).content as unknown as PlanContent;
const apply = (a: EditAnswer, planId: string) => applyEdit(u.userId, planId, { editId: live(a).id, previewId: live(a).previewId }, NOW);
const say = (planId: string, m: string) => respond(u.userId, m, [], { last: { planId } }, NOW);
const messages = () => prisma.togetherGroupMessage.count({ where: { groupId } });

beforeAll(async () => {
  setTransitSnapshots([transitSnapshot('stan')!, network()]);
  [u, friend] = await Promise.all([newUser(), newUser()]);
  await prisma.profile.update({ where: { userId: u.userId }, data: {
    city: CITY, mobilityModes: ['electric_wheelchair'], transportPrefs: ['public_transport'], needsConsentVersion: 'test', needsConsentAt: new Date(),
    sensitiveEnc: encryptJson({ ...EMPTY_SENSITIVE, accessNeeds: ['step_free_entrance'], homeStopId: 'tcl:A', maxWalkMinutes: 15, prepTimeMinutes: 0 }),
  } });
  resto = await venue('Table fictive');
  resto2 = await venue('Autre table fictive');
  const [me, them] = await Promise.all([u, friend].map(async (x, i) => ({ id: (await x.put('/api/v1/together/me', { alias: `Fictif${i}`, interests: [], ...adultConsent })).body.id as string })));
  const g = await prisma.togetherGroup.create({ data: { ownerId: me.id, clientId: randomUUID(), name: 'Sorties du samedi', members: { create: [{ profileId: me.id, joinedAt: new Date() }, { profileId: them.id, joinedAt: new Date() }] } }, include: { members: true } });
  groupId = g.id;
  memberId = g.members.find((m) => m.profileId === me.id)!.id;
});
beforeEach(async () => {
  await prisma.togetherGroupMessage.deleteMany({ where: { groupId } });
  await prisma.togetherGroupOuting.deleteMany({ where: { groupId } });
  await prisma.plan.deleteMany({ where: { userId: u.userId } });
});
afterAll(async () => {
  await prisma.place.deleteMany({ where: { city: CITY } });
  setTransitSnapshots(null as never);
});

describe('F29 — une phrase, trois actions liées', () => {
  it('« décale, garde mon retour, prépare un message » : trois actions, un avant et un après, aucune écriture', async () => {
    const p = await plan();
    const before = JSON.stringify([await content(p.id), await messages()]);
    const r = await say(p.id, PHRASE);
    expect(r.content).toContain('Compris : 30 minutes plus tard.');
    expect(r.content).toContain('Votre retour ne bouge pas');
    expect(r.content).toContain('à envoyer vous-même');
    const a = await readEdit(u.userId, p.id, NOW);
    expect(live(a).actions.map((x) => [x.label, x.on])).toEqual([['Garder le retour', true], ['Commencer 30 min plus tard', true], ['Préparer un message pour le groupe', true]]);
    expect(row(a, 'time')).toMatchObject({ before: '19 h 30', after: '20 h 00', changed: true });
    expect(row(a, 'home')).toMatchObject({ changed: false, lock: 'home', locked: true });
    // Conséquence jamais demandée mot pour mot : le temps sur place.
    expect(live(a).effects.join(' ')).toMatch(/Vous restez 1 h (30|45) sur place, au lieu de 2 h\./);
    expect(live(a).verdict).not.toBe('refused');
    expect(live(a).groupMessage).toMatchObject({ text: 'Je propose un changement pour « Table fictive » : samedi 16 janvier à 20 h 00, au lieu de 19 h 30. Est-ce que cela vous convient ?', groups: [{ id: groupId, name: 'Sorties du samedi' }] });
    expect(JSON.stringify([await content(p.id), await messages()])).toBe(before);
  });

  it('le message ne dit ni retour, ni trajet, ni besoin, ni limite', async () => {
    const p = await plan();
    const a = await step(p.id, 0, { type: 'move', startTime: '19:00' }, { type: 'place', placeId: resto2 }, { type: 'transport', mode: 'taxi' }, { type: 'leave', at: '21:00' }, { type: 'message', on: true });
    const text = live(a).groupMessage!.text;
    expect(text).toContain('le lieu serait « Autre table fictive »');
    expect(text).not.toMatch(/taxi|retour|21 h|marche|fauteuil|accès|arrêt/i);
    const b = await step(p.id, 1, { type: 'move', startTime: '19:30' }, { type: 'place', placeId: resto });
    expect(live(b).groupMessage).toBeNull();
    expect(live(b).effects).toContain('Rien à annoncer au groupe : ni le jour, ni l’heure, ni le lieu ne changent.');
  });

  it('décocher une action recalcule tout ; la recocher retrouve le même aperçu', async () => {
    const p = await plan();
    await say(p.id, PHRASE);
    const a = await readEdit(u.userId, p.id, NOW);
    const b = await setActions(u.userId, p.id, { revision: 1, actions: [{ ref: '0.1', on: false }] }, NOW);
    expect(live(b).rows.filter((r) => r.changed)).toEqual([]);
    expect(live(b).groupMessage).toBeNull();
    expect(live(b).actions.map((x) => x.on)).toEqual([true, false, true]);
    const c = await setActions(u.userId, p.id, { revision: 2, actions: [{ ref: '0.1', on: true }] }, NOW);
    expect(live(c).rows).toEqual(live(a).rows);
    // Sans « garder le retour », la fin suit le début.
    const d = await setActions(u.userId, p.id, { revision: 3, actions: [{ ref: '0.0', on: false }] }, NOW);
    expect(live(d).rows.find((r) => r.field === 'end')).toMatchObject({ after: '22 h 00' });
    const none = await setActions(u.userId, p.id, { revision: 4, actions: ['0.0', '0.1', '0.2'].map((ref) => ({ ref, on: false })) }, NOW);
    expect(live(none)).toMatchObject({ verdict: 'refused', blocking: ['Aucune action n’est cochée. Cochez-en une, ou abandonnez ces changements.'] });
    await expect(setActions(u.userId, p.id, { revision: 5, actions: [{ ref: '7.0', on: true }] }, NOW)).rejects.toMatchObject({ status: 404 });
    await expect(setActions(u.userId, p.id, { revision: 1, actions: [{ ref: '0.0', on: true }] }, NOW)).rejects.toMatchObject({ code: 'edit_changed' });
  });

  it('une action dont une autre dépend ne se décoche pas en silence', async () => {
    const p = await plan();
    await step(p.id, 0, { type: 'lock', field: 'time', on: true });
    const a = await step(p.id, 1, { type: 'lock', field: 'time', on: false }, { type: 'move', startTime: '19:00' });
    await expect(setActions(u.userId, p.id, { revision: live(a).revision, actions: [{ ref: '1.0', on: false }] }, NOW)).rejects.toMatchObject({ code: 'action_linked' });
    expect(live(await readEdit(u.userId, p.id, NOW)).actions.every((x) => x.on)).toBe(true);
  });

  it('garder le retour ne laisse jamais une sortie absurde : le plus grand décalage possible est proposé', async () => {
    const p = await plan();
    await step(p.id, 0, { type: 'lock', field: 'home', on: true });
    const a = await step(p.id, 1, { type: 'move', shiftMinutes: 105 });
    expect(a.choice!.question).toContain('il ne resterait que 15 min sur place');
    expect(a.choice!.options.map((o) => o.label)).toEqual(['Décaler de 90 min seulement', 'Changer quand même le retour']);
    const b = await step(p.id, 1, ...a.choice!.options[0].ops);
    expect(row(b, 'time').after).toBe('21 h 00');
    expect(row(b, 'home').changed).toBe(false);
    // Rester plus tard contredit le retour gardé.
    expect((await step(p.id, 2, { type: 'leave', at: '22:30' })).choice!.question).toContain('garder le retour');
  });
});

describe('F29 — recette : dernier trajet, double validation, coupure, annulation', () => {
  it('dernier trajet manqué : durée plus courte ou abandon du décalage, jamais appliqué tel quel', async () => {
    const p = await plan();
    const a = await step(p.id, 0, { type: 'move', shiftMinutes: 60 });
    expect(live(a).verdict).toBe('refused');
    expect(live(a).blocking[0]).toContain('manquer le dernier trajet');
    await expect(apply(a, p.id)).rejects.toMatchObject({ code: 'edit_refused' });
    const [shorter, drop] = live(a).repairs;
    expect(shorter.label).toMatch(/^Rester moins longtemps : quitter le lieu à 2[12] h \d\d \(1 h \d\d sur place\)$/);
    expect(drop).toMatchObject({ label: 'Renoncer au changement d’heure', ops: [], off: ['0.0'] });

    const b = await step(p.id, 1, ...shorter.ops);
    expect(live(b).verdict).not.toBe('refused');
    expect(row(b, 'time').after).toBe('20 h 30');
    // Le plus tard possible : cinq minutes de plus feraient manquer le trajet.
    const at = (shorter.ops[0] as { at: string }).at;
    const later = `${at.slice(0, 2)}:${String(Number(at.slice(3)) + 5).padStart(2, '0')}`;
    if (Number(at.slice(3)) < 55) expect(live(await step(p.id, 2, { type: 'leave', at: later })).verdict).toBe('refused');

    const q = await plan();
    await step(q.id, 0, { type: 'move', shiftMinutes: 60 });
    const c = await setActions(u.userId, q.id, { revision: 1, actions: drop.off.map((ref) => ({ ref, on: false })) }, NOW);
    expect(live(c).rows.some((r) => r.changed)).toBe(false);
  });

  it('dernier trajet manqué, en parlant : les deux réponses sont des boutons', async () => {
    const p = await plan();
    const a = await say(p.id, 'décale d’une heure plus tard');
    expect((a.payload as any).verdict).toBe('refused');
    expect((a.payload as any).quickReplies).toHaveLength(3);
    const b = await respond(u.userId, 'la première', [], a.context, NOW);
    expect((b.payload as any).verdict).not.toBe('refused');
    const c = await respond(u.userId, 'applique', [], b.context, NOW);
    expect(c.content).toContain('C’est fait');
    expect(hm((await content(p.id)).window!.start)).toBe('20:30');
  });

  it('deux validations simultanées, puis une coupure après écriture : un seul résultat, un seul message', async () => {
    const p = await plan('CONFIRMED');
    await say(p.id, PHRASE);
    const a = await readEdit(u.userId, p.id, NOW);
    const both = await Promise.all([apply(a, p.id), apply(a, p.id)]);
    // La réponse s'est perdue : l'application redemande la même chose.
    const again = await apply(a, p.id);
    expect(new Set([...both, again].map((r) => r.plan.id)).size).toBe(1);
    expect(new Set([...both, again].map((r) => r.message!.clientId)).size).toBe(1);
    expect(await prisma.plan.count({ where: { userId: u.userId } })).toBe(2);
    expect(hm((await content(p.id)).window!.start)).toBe('19:30');
    expect(await messages()).toBe(0);
    // Retrouvé depuis le plan validé comme depuis le nouveau brouillon.
    for (const id of [p.id, again.plan.id]) expect((await readEdit(u.userId, id, NOW)).pendingMessage).toMatchObject({ clientId: again.message!.clientId, text: again.message!.text });
    expect((await readEdit(friend.userId, p.id, NOW).catch((e) => e)).status).toBe(404);
  });

  it('message : envoyé seulement par la personne, une fois ; ou écarté', async () => {
    const p = await plan();
    await say(p.id, PHRASE);
    const r = await apply(await readEdit(u.userId, p.id, NOW), p.id);
    const send = () => u.post(`/api/v1/together/groups/${groupId}/messages`, { clientId: r.message!.clientId, content: r.message!.text });
    expect((await send()).status).toBe(200);
    expect((await send()).status).toBe(200);
    expect(await messages()).toBe(1);
    expect((await readEdit(u.userId, p.id, NOW)).pendingMessage).toBeNull();

    const q = await plan();
    await say(q.id, PHRASE);
    await apply(await readEdit(u.userId, q.id, NOW), q.id);
    expect((await readEdit(u.userId, q.id, NOW)).pendingMessage).not.toBeNull();
    expect((await friend.del(`/api/v1/planner/plans/${q.id}/edit/message`)).status).toBe(204);
    expect((await readEdit(u.userId, q.id, NOW)).pendingMessage).not.toBeNull();
    await dropMessage(u.userId, q.id);
    expect((await readEdit(u.userId, q.id, NOW)).pendingMessage).toBeNull();
    expect(await messages()).toBe(1);
  });

  it('annulation : avant, rien n’est écrit ; après, l’ancienne version est proposée, relue, puis appliquée', async () => {
    const p = await plan();
    await say(p.id, PHRASE);
    expect((await undoStep(u.userId, p.id, 1, NOW)).edit).toBeNull();
    await say(p.id, PHRASE);
    await apply(await readEdit(u.userId, p.id, NOW), p.id);
    const kept = await prisma.plan.findUniqueOrThrow({ where: { id: p.id } });
    expect(kept.locks).toContain('home');
    const back = await undoStep(u.userId, p.id, 0, NOW);
    expect(row(back, 'time')).toMatchObject({ before: '20 h 00', after: '19 h 30' });
    await apply(back, p.id);
    const c = await content(p.id);
    expect([hm(c.window!.start), hm(c.window!.end)]).toEqual(['19:30', '21:30']);
    expect((await prisma.plan.findUniqueOrThrow({ where: { id: p.id } })).locks).toEqual([]);
  });
});

describe('F29 — un autre membre modifie la sortie', () => {
  it('la différence est montrée, rien ne part sans une nouvelle confirmation, et sa modification reste', async () => {
    const p = await plan();
    const outing = await share(p.id);
    await say(p.id, PHRASE);
    const a = await readEdit(u.userId, p.id, NOW);
    expect(live(a).effects.join(' ')).toContain('La sortie du groupe « Sorties du samedi » reste prévue samedi 16 janvier à 19 h 30');
    expect(live(a).groupMessage!.groups[0]).toMatchObject({ id: groupId, linked: true });

    await prisma.togetherGroupOuting.update({ where: { id: outing }, data: { startAt: new Date('2027-01-16T20:15:00+01:00') } });
    await expect(apply(a, p.id)).rejects.toMatchObject({ code: 'edit_stale' });
    const s = (await readEdit(u.userId, p.id, NOW)).edit!;
    expect(s).toMatchObject({ stale: true, message: expect.stringContaining('La sortie du groupe a changé'), differences: [{ label: 'Sortie du groupe « Sorties du samedi »', before: 'samedi 16 janvier à 19 h 30, Table fictive', after: 'samedi 16 janvier à 20 h 15, Table fictive', group: true }] });
    await expect(step(p.id, 1, { type: 'friends', add: 1 })).rejects.toMatchObject({ code: 'edit_stale' });
    await expect(setActions(u.userId, p.id, { revision: 1, actions: [{ ref: '0.1', on: false }] }, NOW)).rejects.toMatchObject({ code: 'edit_stale' });

    const b = await rebaseEdit(u.userId, p.id, NOW);
    expect(live(b).effects.join(' ')).toContain('à 20 h 15');
    await apply(b, p.id);
    expect((await prisma.togetherGroupOuting.findUniqueOrThrow({ where: { id: outing } })).startAt.toISOString()).toBe('2027-01-16T19:15:00.000Z');
  });

  it('plan changé sur un autre appareil : les champs différents sont nommés', async () => {
    const p = await plan();
    await step(p.id, 0, { type: 'friends', add: 1 });
    const c = await content(p.id);
    const moved = { ...c, intent: { ...c.intent, startTime: '20:00' }, window: { ...c.window!, start: new Date('2027-01-16T20:00:00+01:00').toISOString() } };
    await prisma.plan.update({ where: { id: p.id }, data: { content: moved as unknown as Prisma.InputJsonValue } });
    const s = (await readEdit(u.userId, p.id, NOW)).edit!;
    expect(s).toMatchObject({ stale: true, differences: [{ label: 'Début', before: '19 h 30', after: '20 h 00', group: false }] });
  });

  it('un groupe quitté ou un blocage : plus aucune information de ce groupe', async () => {
    const p = await plan();
    await share(p.id);
    const block = await prisma.togetherBlock.create({ data: { blockerId: friend.userId, blockedId: u.userId, blockedAlias: 'Fictif' } });
    const a = await step(p.id, 0, { type: 'move', startTime: '19:00' }, { type: 'message', on: true });
    expect(JSON.stringify(a)).not.toContain('Sorties du samedi');
    expect(live(a).groupMessage!.groups).toEqual([]);
    await prisma.togetherBlock.delete({ where: { id: block.id } });
  });
});

describe('F29 — phrases', () => {
  const ops = (m: string) => { const r = parseEdit(m, NOW, TZ); return r?.kind === 'ops' ? r.ops : (r?.kind ?? null); };
  const message = { type: 'message', on: true };
  const home = { type: 'lock', field: 'home', on: true };
  it.each<[string, unknown]>([
    [PHRASE, [home, { type: 'move', shiftMinutes: 30 }, message]],
    ['Avance le dîner de 20 minutes et préviens le groupe', [{ type: 'move', shiftMinutes: -20 }, message]],
    ['plutôt à 21h, envoie un message au groupe', [{ type: 'move', startTime: '21:00' }, message]],
    ['Prépare un message pour le groupe', [message]],
    ['garde mon retour', [home]], ['libère le retour', [{ ...home, on: false }]],
    ['décale d’une heure', 'ask'], ['Écris un message à Léa', null], ['Envoie un message', null],
  ])('%s', (m, expected) => expect(ops(m)).toEqual(expected));
});

it('coupures et formulaire : mêmes opérations par l’API, avec les droits vérifiés', async () => {
  const p = await plan();
  const url = `/api/v1/planner/plans/${p.id}/edit`;
  expect((await friend.post(url + '/actions', { revision: 1, actions: [{ ref: '0.0', on: false }] })).status).toBe(404);
  expect((await u.post(url + '/actions', { revision: 0, actions: [{ ref: 'x', on: false }] })).status).toBe(400);
  if (process.env.FIXTURES) writeFileSync('../mobile/test/fixtures/linked_changes.json', `${JSON.stringify(await fixtures(), null, 1)}\n`);
});

/** Réponses réelles du serveur, relues par les tests de l'application. */
async function fixtures() {
  await prisma.plan.deleteMany({ where: { userId: u.userId } });
  const out = (a: EditAnswer) => JSON.parse(JSON.stringify({ ...a, edit: a.edit && publicView(a.edit) }));
  const p = await plan();
  const outing = await share(p.id);
  await say(p.id, PHRASE);
  const linked = out(await readEdit(u.userId, p.id, NOW));
  const unchecked = out(await setActions(u.userId, p.id, { revision: 1, actions: [{ ref: '0.0', on: false }] }, NOW));
  await setActions(u.userId, p.id, { revision: 2, actions: [{ ref: '0.0', on: true }] }, NOW);
  await prisma.togetherGroupOuting.update({ where: { id: outing }, data: { startAt: new Date('2027-01-16T20:15:00+01:00') } });
  const stale = out(await readEdit(u.userId, p.id, NOW));
  const applied = JSON.parse(JSON.stringify(await apply(await rebaseEdit(u.userId, p.id, NOW), p.id)));
  const pending = out(await readEdit(u.userId, p.id, NOW));
  const q = await plan();
  const missed = out(await step(q.id, 0, { type: 'move', shiftMinutes: 60 }));
  const id = '00000000-0000-4000-8000-0000000000f3';
  const text = JSON.stringify({ note: 'Lieux, lignes, groupe et personnes fictifs. Généré par backend/tests/f29.linked-changes.test.ts (FIXTURES=1).', linked, unchecked, stale, applied, pending, missed });
  return JSON.parse(text.replaceAll(p.id, id).replaceAll(q.id, id).replaceAll(groupId, '00000000-0000-4000-8000-000000000029'));
}
