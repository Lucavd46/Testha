import { randomUUID } from 'node:crypto';
import { mkdirSync, writeFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { usableUntil, validity } from '../src/modules/admin/pieces';
import { newUser, needsConsent } from './helpers';

/** F25 « Dossier administratif réutilisable ». Tout est fictif ; aucun contenu de fichier n'existe côté serveur. */
const API = '/api/v1/admin';
type U = Awaited<ReturnType<typeof newUser>>;
const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
const person = async () => { const u = await newUser(); await u.patch('/api/v1/me/profile', { ...needsConsent }); return u; };
const dossier = async (u: U, kind: string, title: string) => (await u.post(`${API}/cases`, { kind, title })).body;
const file = (name: string) => ({ name, mime: 'application/pdf', size: 1234 });
const slot = (c: any, key: string) => [...c.checklist, ...c.mine].find((i: any) => i.key === key);
const fixtures: Record<string, unknown> = {};

describe('F25 — validité', () => {
  it('date écrite, âge maximal officiel, et rien de supposé', () => {
    expect(validity({ issuedOn: null, validUntil: null }, '2027-01-10', 12)).toEqual({ until: null, state: 'unknown' });
    expect(usableUntil({ issuedOn: '2026-02-01', validUntil: '2030-01-01' }, 12)).toBe('2027-02-01');
    const at = (now: string) => validity({ issuedOn: null, validUntil: '2027-03-31' }, now).state;
    expect([at('2027-02-27'), at('2027-03-01'), at('2027-03-31'), at('2027-04-01')]).toEqual(['ok', 'soon', 'soon', 'expired']);
  });
});

describe('F25 — pièces, dossiers et dépôts', () => {
  it('recette : une pièce, deux dossiers ; la remplacer n’altère pas le dépôt déjà fait', async () => {
    const u = await person();
    const sent = await dossier(u, 'MDPH', 'Dossier fictif A'), next = await dossier(u, 'AAH', 'Dossier fictif B');
    const v1 = randomUUID(), v2 = randomUUID();
    const body = { name: 'Carte d’identité fictive', category: 'identity', version: { id: v1, issuedOn: null, validUntil: day(400), file: file('carte-1.pdf') }, use: { caseId: sent.id, slot: 'id' } };
    const p = await u.post(`${API}/pieces`, body);
    expect(p.status).toBe(201);
    // Même envoi répété après une coupure : aucune pièce en double.
    expect([(await u.post(`${API}/pieces`, body)).body.id, (await u.get(`${API}/pieces`)).body.items.length]).toEqual([p.body.id, 1]);
    const b = await u.put(`${API}/cases/${next.id}/pieces`, { slot: 'id', pieceId: p.body.id });
    expect(slot(b.body, 'id')).toMatchObject({ done: true, piece: { version: { number: 1, state: 'ok', fileName: 'carte-1.pdf' } } });

    const depositId = randomUUID();
    const dep = await u.post(`${API}/cases/${sent.id}/deposits`, { id: depositId, on: day(0), how: 'mail', reference: 'FICTIF-1', proofId: null });
    expect([dep.status, dep.body.status, dep.body.submittedOn, dep.body.reference]).toEqual([201, 'SUBMITTED', day(0), 'FICTIF-1']);
    expect(dep.body.deposits[0].missing).toHaveLength(3);
    const frozen = JSON.stringify(dep.body.deposits);

    const r = await u.post(`${API}/pieces/${p.body.id}/versions`, { id: v2, validUntil: day(3000), file: file('carte-2.pdf') });
    expect(r.body.versions.map((v: any) => [v.number, v.id === v2, v.deposits.length])).toEqual([[2, true, 0], [1, false, 1]]);
    const [a2, b2] = [(await u.get(`${API}/cases/${sent.id}`)).body, (await u.get(`${API}/cases/${next.id}`)).body];
    expect(JSON.stringify(a2.deposits)).toBe(frozen);
    expect(a2.deposits[0].pieces[0]).toMatchObject({ versionId: v1, number: 1, file: 'carte-1.pdf' });
    expect(slot(b2, 'id').piece.version).toMatchObject({ id: v2, number: 2 });
    fixtures.sent = a2; fixtures.next = b2;

    // Ni retirer la copie, ni corriger ses dates, ni effacer la pièce ne réécrit ce qui a été remis.
    const gone = await u.del(`${API}/pieces/${p.body.id}/versions/${v1}/copy`);
    expect(gone.body.versions[1]).toMatchObject({ fileName: null, mime: null, size: null, copyRemoved: true });
    await u.patch(`${API}/pieces/${p.body.id}/versions/${v1}`, { issuedOn: null, validUntil: day(1) });
    fixtures.pieces = (await u.get(`${API}/pieces`)).body;
    expect((await u.del(`${API}/pieces/${p.body.id}`)).status).toBe(204);
    const a3 = (await u.get(`${API}/cases/${sent.id}`)).body;
    expect([JSON.stringify(a3.deposits), slot(a3, 'id').piece, slot(a3, 'id').done]).toEqual([frozen, null, false]);
  });

  it('liste officielle datée et liste personnelle séparées ; dépôt répété, futur ou complémentaire', async () => {
    const u = await person(), c = await dossier(u, 'MDPH', 'Dossier fictif C');
    await u.post(`${API}/cases/${c.id}/items`, { kind: 'step', label: 'Prendre rendez-vous (fictif)' });
    const l = (await u.post(`${API}/cases/${c.id}/items`, { kind: 'piece', label: 'Attestation fictive' })).body;
    expect([l.checklist.length, l.mine.map((i: any) => [i.kind, i.done])]).toEqual([6, [['step', false], ['piece', false]]]);
    expect(l.guide.sources[0].readOn).toMatch(/^\d{4}-/);
    // Une étape n'est pas une ligne où ranger une pièce.
    const p = (await u.post(`${API}/pieces`, { name: 'Attestation', category: 'proof', version: { id: randomUUID() } })).body;
    expect(p.versions[0]).toMatchObject({ state: 'unknown', fileName: null, copyRemoved: false });
    expect((await u.put(`${API}/cases/${c.id}/pieces`, { slot: l.mine[0].key, pieceId: p.id })).status).toBe(400);
    const step = (await u.patch(`${API}/cases/${c.id}/items/${l.mine[0].key}`, { done: true })).body.mine[0];
    expect(step.done).toBe(true);
    await u.put(`${API}/cases/${c.id}/pieces`, { slot: l.mine[1].key, pieceId: p.id });

    const one = { id: randomUUID(), on: day(-3), how: 'online', reference: null, proofId: p.id };
    expect((await u.post(`${API}/cases/${c.id}/deposits`, { ...one, on: day(3) })).body.error.code).toBe('future_deposit');
    const d = await u.post(`${API}/cases/${c.id}/deposits`, one);
    expect(d.body.deposits[0]).toMatchObject({ proof: { pieceId: p.id, number: 1 }, pieces: [{ label: 'Attestation fictive' }] });
    expect(d.body.deadlines.map((x: any) => x.autoKey)).toEqual(['silence']);
    const again = await u.post(`${API}/cases/${c.id}/deposits`, one);
    expect([again.status, again.body.deposits.length]).toEqual([200, 1]);
    // Un complément ne change ni la date du premier dépôt ni le délai de réponse.
    const more = (await u.post(`${API}/cases/${c.id}/deposits`, { ...one, id: randomUUID(), on: day(0) })).body;
    expect([more.deposits.length, more.submittedOn]).toEqual([2, day(-3)]);
    expect((await u.del(`${API}/cases/${c.id}/items/${l.mine[1].key}`)).body.mine).toHaveLength(1);
    expect((await u.get(`${API}/cases/${c.id}`)).body.deposits[1].pieces).toHaveLength(1);
  });

  it('validité : rappel sans nom de pièce, déplacé au remplacement, retiré au dépôt ; certificat limité à un an', async () => {
    const u = await person(), c = await dossier(u, 'PCH', 'Dossier fictif D');
    const p = (await u.post(`${API}/pieces`, { name: 'Certificat fictif secret', category: 'medical', version: { id: randomUUID(), issuedOn: day(-355), validUntil: null, file: file('certificat.pdf') }, use: { caseId: c.id, slot: 'medical' } })).body;
    const now = (await u.get(`${API}/cases/${c.id}`)).body, dl = () => u.get(`${API}/cases/${c.id}`).then((r) => r.body.deadlines.filter((d: any) => d.autoKey === 'pieces'));
    expect(slot(now, 'medical').piece.version.state).toBe('soon');
    const first = await dl();
    expect([first.length, first[0].label]).toEqual([1, 'Une pièce de ce dossier ne sera plus valable après cette date']);
    const reminders = (await u.get(`/api/v1/life/reminders?from=${day(0)}T00:00:00Z&to=${day(12)}T00:00:00Z`)).body.reminders;
    expect(reminders.length).toBeGreaterThan(0);
    const rem = JSON.stringify(reminders);
    expect([rem.includes('Certificat'), rem.includes('certificat')]).toEqual([false, false]);
    await u.post(`${API}/pieces/${p.id}/versions`, { id: randomUUID(), issuedOn: day(0), file: file('certificat-2.pdf') });
    expect((await dl())[0].dueOn > first[0].dueOn).toBe(true);
    await u.post(`${API}/cases/${c.id}/deposits`, { id: randomUUID(), on: day(0), how: 'desk' });
    expect(await dl()).toEqual([]);
    expect((await u.post(`${API}/pieces/${p.id}/versions`, { id: randomUUID(), issuedOn: day(1), validUntil: day(0) })).status).toBe(400);
    expect((await u.post(`${API}/pieces/${p.id}/versions`, { id: randomUUID(), file: { ...file('a.pdf'), data: 'AAAA' } })).status).toBe(400);
  });

  it('accord exigé, isolées, noms chiffrés, exportées, effacées avec l’accord', async () => {
    expect((await (await newUser()).post(`${API}/pieces`, { name: 'x', category: 'other', version: { id: randomUUID() } })).body.error.code).toBe('needs_consent_required');
    const u = await person(), o = await person(), c = await dossier(u, 'CMI', 'Dossier fictif E'), theirs = await dossier(o, 'CMI', 'Autre');
    const vid = randomUUID(), p = (await u.post(`${API}/pieces`, { name: 'Pièce secrète', category: 'medical', version: { id: vid, file: file('secret.pdf') }, use: { caseId: c.id, slot: 'form' } })).body;
    await u.post(`${API}/cases/${c.id}/deposits`, { id: randomUUID(), on: day(0), how: 'desk' });
    const raw = JSON.stringify(await prisma.$queryRaw`SELECT p.name, v.name AS file, d.content FROM "AdminPiece" p JOIN "AdminPieceVersion" v ON v."pieceId" = p.id JOIN "AdminCasePiece" l ON l."pieceId" = p.id JOIN "AdminDeposit" d ON d."caseId" = l."caseId" WHERE p.id = ${p.id}`);
    expect([raw.length > 60, raw.includes('secr')]).toEqual([true, false]);
    for (const r of [o.get(`${API}/pieces/${p.id}`), o.del(`${API}/pieces/${p.id}`), o.patch(`${API}/pieces/${p.id}`, { name: 'x' }), o.post(`${API}/pieces/${p.id}/versions`, { id: randomUUID() }), o.del(`${API}/pieces/${p.id}/versions/${vid}/copy`), o.put(`${API}/cases/${theirs.id}/pieces`, { slot: 'form', pieceId: p.id }), o.post(`${API}/cases/${c.id}/items`, { kind: 'step', label: 'x' }), o.post(`${API}/cases/${theirs.id}/deposits`, { id: randomUUID(), on: day(0), how: 'desk', proofId: p.id })]) expect((await r).status).toBe(404);
    expect((await o.post(`${API}/pieces`, { name: 'x', category: 'other', version: { id: vid } })).status).toBe(409);
    const ex = (await u.get('/api/v1/me/export')).body;
    expect([ex.adminPieces[0].versions[0].name, ex.adminCases[0].deposits[0].content.pieces[0].name]).toEqual(['secret.pdf', 'Pièce secrète']);
    expect((await u.del('/api/v1/me/consents/needs')).status).toBeLessThan(300);
    expect([await prisma.adminPiece.count({ where: { id: p.id } }), await prisma.adminDeposit.count({ where: { caseId: c.id } }), (await u.get(`${API}/pieces`)).body.items]).toEqual([0, 0, []]);
  });

  it('exemples pour l’app', () => {
    if (!process.env.FIXTURES) return;
    mkdirSync('../mobile/test/fixtures', { recursive: true });
    writeFileSync('../mobile/test/fixtures/admin_pieces.json', JSON.stringify(fixtures, null, 1));
  });
});
