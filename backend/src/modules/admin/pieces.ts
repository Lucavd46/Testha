import type { Prisma } from '@prisma/client';
import { Router } from 'express';
import { z } from 'zod';
import { uid } from '../../lib/auth';
import { ah, HttpError, notFound } from '../../lib/errors';
import { prisma, type Tx } from '../../lib/prisma';
import { LOCAL_DATE_RE, localDateStr } from '../../lib/tz';
import { addMonths } from './deadlines';
import { guideFor } from './guide';
import { fullCase, ownCase, STATUS_FR, syncAuto } from './routes';

/**
 * F25 : pièces réutilisables d'un dossier à l'autre. Le serveur ne reçoit JAMAIS le contenu d'un fichier, seulement son nom,
 * son type et sa taille : la copie reste chiffrée sur le téléphone (voir DOCUMENT_STORAGE).
 * Un dépôt fige la liste des versions remises ; remplacer ou effacer une pièce ensuite ne le change pas.
 */
export const CATEGORIES = ['identity', 'address', 'medical', 'form', 'decision', 'income', 'bank', 'proof', 'other'] as const;
const line = (max: number) => z.string().trim().min(1).max(max);
const day = z.string().regex(LOCAL_DATE_RE, 'Date attendue au format AAAA-MM-JJ');
const file = z.object({ name: line(120), mime: z.enum(['application/pdf', 'image/png', 'image/jpeg']), size: z.number().int().min(1).max(10 * 1024 * 1024) }).strict();
const datesOk = (v: { issuedOn?: string | null; validUntil?: string | null }) => !v.issuedOn || !v.validUntil || v.issuedOn <= v.validUntil;
const DATES = 'La fin de validité précède la date du document';
/** L'identifiant vient du téléphone : il nomme la copie locale, et un envoi répété ne crée pas de doublon. */
const version = z.object({ id: z.string().uuid(), issuedOn: day.nullable().default(null), validUntil: day.nullable().default(null), file: file.nullable().default(null) }).strict();
export const pieceSchema = z.object({ name: line(80), category: z.enum(CATEGORIES), version: version.refine(datesOk, DATES), use: z.object({ caseId: z.string().uuid(), slot: line(40) }).strict().optional() }).strict();
export const pieceUpdateSchema = z.object({ name: line(80), category: z.enum(CATEGORIES) }).partial().strict();
export const pieceVersionSchema = version.refine(datesOk, DATES);
export const pieceDatesSchema = z.object({ issuedOn: day.nullable(), validUntil: day.nullable() }).strict().refine(datesOk, DATES);
export const slotSchema = z.object({ slot: line(40), pieceId: z.string().uuid().nullable() }).strict();
export const caseItemSchema = z.object({ kind: z.enum(['piece', 'step']), label: line(120) }).strict();
export const caseItemUpdateSchema = z.object({ done: z.boolean() }).strict();
export const depositSchema = z.object({ id: z.string().uuid(), on: day, how: z.enum(['online', 'mail', 'desk', 'other']), reference: line(60).nullable().default(null), proofId: z.string().uuid().nullable().default(null) }).strict();

export interface Deposited { slot: string; label: string; pieceId: string; versionId: string; name: string; number: number; issuedOn: string | null; validUntil: string | null; file: string | null }
export interface DepositContent { reference: string | null; pieces: Deposited[]; missing: string[]; proof: Pick<Deposited, 'pieceId' | 'versionId' | 'name' | 'number'> | null }

const MAX = { pieces: 200, versions: 30, items: 40, deposits: 20 };
const id = (v: unknown) => z.string().uuid().parse(v);
const today = async (userId: string) => localDateStr(new Date(), (await prisma.profile.findUnique({ where: { userId }, select: { timeZone: true } }))?.timeZone ?? 'Europe/Paris');
export const LATEST = { orderBy: { number: 'desc' } } as const;
const limit = (n: number, max: number, what: string) => { if (n >= max) throw new HttpError(409, 'too_many', `Au plus ${max} ${what}`); };

type Version = { issuedOn: string | null; validUntil: string | null };
/** Dernier jour où la pièce peut servir : date écrite dessus, ou âge maximal demandé par la liste officielle. */
export function usableUntil(v: Version, maxAgeMonths?: number): string | null {
  const byAge = v.issuedOn && maxAgeMonths ? addMonths(v.issuedOn, maxAgeMonths) : null;
  return [v.validUntil, byAge].filter((d): d is string => !!d).sort()[0] ?? null;
}
/** `unknown` : rien n'a été renseigné. L'app ne suppose jamais qu'une pièce est valable. */
export function validity(v: Version, now: string, maxAgeMonths?: number) {
  const until = usableUntil(v, maxAgeMonths);
  return { until, state: !until ? 'unknown' : until < now ? 'expired' : until <= addMonths(now, 1) ? 'soon' : 'ok' };
}

/** Listes d'un dossier : l'officielle, datée, et celle de la personne, jamais mêlées. */
export async function caseLists(c: { id: string; kind: Parameters<typeof guideFor>[0]; checklist: unknown }, now: string) {
  const [items, links, deposits] = await Promise.all([
    prisma.adminCaseItem.findMany({ where: { caseId: c.id }, orderBy: { createdAt: 'asc' } }),
    prisma.adminCasePiece.findMany({ where: { caseId: c.id }, include: { piece: { include: { versions: { ...LATEST, take: 1 } } } } }),
    prisma.adminDeposit.findMany({ where: { caseId: c.id }, orderBy: [{ on: 'desc' }, { createdAt: 'desc' }], omit: { caseId: true } }),
  ]);
  const checked = (c.checklist ?? {}) as Record<string, boolean>;
  const piece = (slot: string, maxAge?: number) => {
    const p = links.find((l) => l.slot === slot)?.piece;
    if (!p) return null;
    const { copyRemovedAt, name: fileName, ...v } = p.versions[0];
    return { id: p.id, name: p.name, category: p.category, version: { ...v, fileName: copyRemovedAt ? null : fileName, ...validity(v, now, maxAge) } };
  };
  const official = guideFor(c.kind).checklist.map((i) => { const p = piece(i.key, i.maxAgeMonths); return { ...i, done: checked[i.key] === true || p !== null, piece: p }; });
  const mine = items.map((i) => { const p = piece(i.id); return { key: i.id, kind: i.kind, label: i.label, done: i.doneAt !== null || p !== null, piece: p }; });
  return { official, mine, deposits: deposits.map(({ content, ...d }) => ({ ...d, ...(content as unknown as DepositContent) })) };
}

/** Échéances de validité, pour les dossiers encore à préparer. Le texte ne nomme pas la pièce : il sert aussi au rappel. */
export async function pieceDeadlines(tx: Tx, c: { id: string; kind: Parameters<typeof guideFor>[0]; status: string }) {
  if (c.status !== 'TO_PREPARE' && c.status !== 'APPEAL') return [];
  const links = await tx.adminCasePiece.findMany({ where: { caseId: c.id }, include: { piece: { include: { versions: { ...LATEST, take: 1 } } } } });
  const days = links.map((l) => usableUntil(l.piece.versions[0], guideFor(c.kind).checklist.find((i) => i.key === l.slot)?.maxAgeMonths)).filter((d): d is string => !!d).sort();
  return days[0] ? [{ autoKey: 'pieces', label: 'Une pièce de ce dossier ne sera plus valable après cette date', dueOn: days[0] }] : [];
}
async function syncCasesOf(tx: Tx, pieceId: string) {
  for (const l of await tx.adminCasePiece.findMany({ where: { pieceId }, include: { case: true } })) await syncAuto(tx, l.case);
}

const history = (tx: Tx, caseId: string, note: string) => tx.adminHistory.create({ data: { caseId, kind: 'pieces', note } });
async function ownPiece(userId: string, pieceId: string) {
  const p = await prisma.adminPiece.findFirst({ where: { id: pieceId, userId }, include: { versions: LATEST } });
  if (!p) throw notFound('Pièce');
  return p;
}
async function slotLabel(c: Awaited<ReturnType<typeof ownCase>>, slot: string) {
  const label = guideFor(c.kind).checklist.find((i) => i.key === slot)?.label ?? (await prisma.adminCaseItem.findFirst({ where: { id: slot, caseId: c.id, kind: 'piece' } }))?.label;
  if (!label) throw new HttpError(400, 'unknown_item', 'Pièce inconnue pour cette démarche');
  return label;
}

async function listPieces(userId: string, only?: string) {
  const [now, rows, deposits] = await Promise.all([
    today(userId),
    prisma.adminPiece.findMany({ where: { userId, id: only }, omit: { userId: true }, include: { versions: { ...LATEST, omit: { pieceId: true } }, uses: { include: { case: { select: { id: true, title: true, status: true } } } } }, orderBy: { createdAt: 'desc' } }),
    prisma.adminDeposit.findMany({ where: { case: { userId } }, include: { case: { select: { id: true, title: true } } }, orderBy: { on: 'asc' } }),
  ]);
  const used = deposits.flatMap((d) => {
    const c = d.content as unknown as DepositContent;
    return [...c.pieces, ...(c.proof ? [c.proof] : [])].map((p) => ({ versionId: p.versionId, caseId: d.case.id, title: d.case.title, on: d.on }));
  });
  return rows.map(({ versions, uses, ...p }) => ({
    ...p,
    versions: versions.map(({ name, copyRemovedAt, ...v }) => ({ ...v, fileName: copyRemovedAt ? null : name, copyRemoved: copyRemovedAt !== null, ...validity(v, now), deposits: used.filter((u) => u.versionId === v.id).map(({ versionId: _v, ...u }) => u) })),
    cases: uses.map((u) => ({ id: u.case.id, title: u.case.title, statusLabel: STATUS_FR[u.case.status], slot: u.slot })),
  }));
}
const onePiece = async (userId: string, pieceId: string) => (await listPieces(userId, pieceId))[0];

const row = (v: z.infer<typeof version>, number: number) => ({ id: v.id, number, issuedOn: v.issuedOn, validUntil: v.validUntil, name: v.file?.name ?? null, mime: v.file?.mime ?? null, size: v.file?.size ?? null });
/** Envoi répété après une coupure : la version existe déjà chez cette personne. */
const already = (userId: string, versionId: string) => prisma.adminPieceVersion.findFirst({ where: { id: versionId, piece: { userId } }, select: { pieceId: true } });
const taken = (e: { code?: string }) => { throw e.code === 'P2002' ? new HttpError(409, 'piece_changed', 'Cette pièce vient de changer. Rouvrez-la.') : e; };

async function attach(tx: Tx, c: { id: string }, slot: string, label: string, p: { id: string; name: string }) {
  await tx.adminCasePiece.upsert({ where: { caseId_slot: { caseId: c.id, slot } }, create: { caseId: c.id, slot, pieceId: p.id }, update: { pieceId: p.id } });
  await history(tx, c.id, `Pièce rattachée : ${label}`);
}

export const piecesRouter = Router();
piecesRouter.get('/pieces', ah(async (req, res) => void res.json({ items: await listPieces(uid(req)) })));
piecesRouter.get('/pieces/:id', ah(async (req, res) => {
  const p = await onePiece(uid(req), id(req.params.id));
  if (!p) throw notFound('Pièce');
  res.json(p);
}));
piecesRouter.post('/pieces', ah(async (req, res) => {
  const userId = uid(req), b = pieceSchema.parse(req.body);
  const old = await already(userId, b.version.id);
  if (old) return void res.status(200).json(await onePiece(userId, old.pieceId));
  limit(await prisma.adminPiece.count({ where: { userId } }), MAX.pieces, 'pièces');
  const c = b.use && (await ownCase(userId, b.use.caseId));
  const label = c && (await slotLabel(c, b.use!.slot));
  const made = await prisma.$transaction(async (tx) => {
    const p = await tx.adminPiece.create({ data: { userId, name: b.name, category: b.category } });
    await tx.adminPieceVersion.create({ data: { pieceId: p.id, ...row(b.version, 1) } });
    if (c) { await attach(tx, c, b.use!.slot, label!, p); await syncAuto(tx, c); }
    return p.id;
  }).catch(taken);
  res.status(201).json(await onePiece(userId, made as string));
}));
piecesRouter.patch('/pieces/:id', ah(async (req, res) => {
  const userId = uid(req), p = await ownPiece(userId, id(req.params.id));
  await prisma.adminPiece.update({ where: { id: p.id }, data: pieceUpdateSchema.parse(req.body) });
  res.json(await onePiece(userId, p.id));
}));
/** Effacer une pièce : ses versions et ses rattachements. Les dépôts gardent la liste écrite de ce qui a été remis. */
piecesRouter.delete('/pieces/:id', ah(async (req, res) => {
  const userId = uid(req), p = await ownPiece(userId, id(req.params.id));
  await prisma.$transaction(async (tx) => {
    const cases = await tx.adminCasePiece.findMany({ where: { pieceId: p.id }, include: { case: true } });
    await tx.adminPiece.delete({ where: { id: p.id } });
    for (const l of cases) await syncAuto(tx, l.case);
  });
  res.status(204).end();
}));
piecesRouter.post('/pieces/:id/versions', ah(async (req, res) => {
  const userId = uid(req), b = pieceVersionSchema.parse(req.body), p = await ownPiece(userId, id(req.params.id));
  const old = await already(userId, b.id);
  if (old && old.pieceId !== p.id) throw new HttpError(409, 'piece_changed', 'Cette pièce vient de changer. Rouvrez-la.');
  if (!old) {
    limit(p.versions.length, MAX.versions, 'versions par pièce');
    await prisma.$transaction(async (tx) => {
      await tx.adminPieceVersion.create({ data: { pieceId: p.id, ...row(b, p.versions[0].number + 1) } });
      await syncCasesOf(tx, p.id);
    }).catch(taken);
  }
  res.status(old ? 200 : 201).json(await onePiece(userId, p.id));
}));
piecesRouter.patch('/pieces/:id/versions/:versionId', ah(async (req, res) => {
  const userId = uid(req), b = pieceDatesSchema.parse(req.body), p = await ownPiece(userId, id(req.params.id));
  await prisma.$transaction(async (tx) => {
    if (!(await tx.adminPieceVersion.updateMany({ where: { id: id(req.params.versionId), pieceId: p.id }, data: b })).count) throw notFound('Version');
    await syncCasesOf(tx, p.id);
  });
  res.json(await onePiece(userId, p.id));
}));
/** « Retirer la copie » : le téléphone efface le fichier ; ici, son nom, son type et sa taille disparaissent aussi. */
piecesRouter.delete('/pieces/:id/versions/:versionId/copy', ah(async (req, res) => {
  const userId = uid(req), p = await ownPiece(userId, id(req.params.id));
  if (!(await prisma.adminPieceVersion.updateMany({ where: { id: id(req.params.versionId), pieceId: p.id }, data: { name: null, mime: null, size: null, copyRemovedAt: new Date() } })).count) throw notFound('Version');
  res.json(await onePiece(userId, p.id));
}));

piecesRouter.put('/cases/:id/pieces', ah(async (req, res) => {
  const userId = uid(req), c = await ownCase(userId, id(req.params.id)), b = slotSchema.parse(req.body), label = await slotLabel(c, b.slot);
  const p = b.pieceId ? await ownPiece(userId, b.pieceId) : null;
  await prisma.$transaction(async (tx) => {
    if (p) await attach(tx, c, b.slot, label, p);
    else if ((await tx.adminCasePiece.deleteMany({ where: { caseId: c.id, slot: b.slot } })).count) await history(tx, c.id, `Pièce détachée : ${label}`);
    await syncAuto(tx, c);
  });
  res.json(await fullCase(userId, c.id));
}));
piecesRouter.post('/cases/:id/items', ah(async (req, res) => {
  const userId = uid(req), c = await ownCase(userId, id(req.params.id)), b = caseItemSchema.parse(req.body);
  limit(await prisma.adminCaseItem.count({ where: { caseId: c.id } }), MAX.items, 'lignes dans votre liste');
  await prisma.adminCaseItem.create({ data: { ...b, caseId: c.id } });
  res.status(201).json(await fullCase(userId, c.id));
}));
piecesRouter.patch('/cases/:id/items/:itemId', ah(async (req, res) => {
  const userId = uid(req), c = await ownCase(userId, id(req.params.id)), { done } = caseItemUpdateSchema.parse(req.body);
  if (!(await prisma.adminCaseItem.updateMany({ where: { id: id(req.params.itemId), caseId: c.id }, data: { doneAt: done ? new Date() : null } })).count) throw notFound('Ligne');
  res.json(await fullCase(userId, c.id));
}));
piecesRouter.delete('/cases/:id/items/:itemId', ah(async (req, res) => {
  const userId = uid(req), c = await ownCase(userId, id(req.params.id)), itemId = id(req.params.itemId);
  await prisma.$transaction(async (tx) => {
    await tx.adminCasePiece.deleteMany({ where: { caseId: c.id, slot: itemId } });
    await tx.adminCaseItem.deleteMany({ where: { id: itemId, caseId: c.id } });
    await syncAuto(tx, c);
  });
  res.json(await fullCase(userId, c.id));
}));

/** Noter un dépôt fait par la personne. L'application n'envoie rien à l'administration. */
piecesRouter.post('/cases/:id/deposits', ah(async (req, res) => {
  const userId = uid(req), c = await ownCase(userId, id(req.params.id)), b = depositSchema.parse(req.body), now = await today(userId);
  if (b.on > now) throw new HttpError(400, 'future_deposit', 'La date de dépôt est dans le futur');
  const old = await prisma.adminDeposit.findUnique({ where: { id: b.id } });
  if (old && old.caseId !== c.id) throw new HttpError(409, 'deposit_changed', 'Ce dépôt existe déjà ailleurs');
  if (!old) {
    const lists = await caseLists(c, now), proof = b.proofId ? await ownPiece(userId, b.proofId) : null;
    limit(lists.deposits.length, MAX.deposits, 'dépôts par démarche');
    const slots = [...lists.official.map((i) => ({ ...i, needed: i.required })), ...lists.mine.filter((i) => i.kind === 'piece').map((i) => ({ ...i, needed: true }))];
    const content: DepositContent = {
      reference: b.reference,
      pieces: slots.flatMap((i) => i.piece ? [{ slot: i.key, label: i.label, pieceId: i.piece.id, versionId: i.piece.version.id, name: i.piece.name, number: i.piece.version.number, issuedOn: i.piece.version.issuedOn, validUntil: i.piece.version.validUntil, file: i.piece.version.fileName }] : []),
      missing: slots.filter((i) => i.needed && !i.done).map((i) => i.label),
      proof: proof && { pieceId: proof.id, versionId: proof.versions[0].id, name: proof.name, number: proof.versions[0].number },
    };
    const first = c.status === 'TO_PREPARE';
    await prisma.$transaction(async (tx) => {
      await tx.adminDeposit.create({ data: { id: b.id, caseId: c.id, on: b.on, how: b.how, content: content as unknown as Prisma.InputJsonValue } });
      const next = first ? await tx.adminCase.update({ where: { id: c.id }, data: { status: 'SUBMITTED', submittedOn: b.on, ...(b.reference && !c.reference ? { reference: b.reference } : {}) } }) : c;
      await history(tx, c.id, first ? 'Dépôt noté. Statut : À préparer → Déposé' : 'Dépôt complémentaire noté');
      await syncAuto(tx, next);
    }).catch(taken);
  }
  res.status(old ? 200 : 201).json(await fullCase(userId, c.id));
}));
piecesRouter.delete('/cases/:id/deposits/:depositId', ah(async (req, res) => {
  const userId = uid(req), c = await ownCase(userId, id(req.params.id));
  await prisma.adminDeposit.deleteMany({ where: { id: id(req.params.depositId), caseId: c.id } });
  res.json(await fullCase(userId, c.id));
}));

export const erasePieces = (tx: Tx, userId: string) => tx.adminPiece.deleteMany({ where: { userId } });
export const piecesExport = (userId: string) => prisma.adminPiece.findMany({ where: { userId }, omit: { userId: true }, include: { versions: { omit: { pieceId: true } } } });
