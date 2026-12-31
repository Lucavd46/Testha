import { Router, type Request } from 'express';
import { z } from 'zod';
import { uid } from '../../lib/auth';
import { decryptText, encryptText } from '../../lib/crypto';
import { ah, HttpError, notFound } from '../../lib/errors';
import { prisma } from '../../lib/prisma';
import { getFullProfile } from '../profile/service';
import { changeSchema, changeTrip, createTrip, deleteTrip, lateArrival, listTrips, ownTrip, summary, summaryQuery, tripSchema, view } from './service';

export const tripsRouter = Router();
const id = (req: Request, name = 'id') => z.string().uuid().parse(req.params[name]);
const MAX_BYTES = 2 * 1024 * 1024;
const MAX_DOCS = 8;

/** Le vrai type du fichier, lu dans ses premiers octets : le nom et le type annoncés ne suffisent pas. */
const KINDS = [
  { mime: 'application/pdf', test: (b: Buffer) => b.subarray(0, 5).toString('latin1') === '%PDF-' },
  { mime: 'image/png', test: (b: Buffer) => b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) },
  { mime: 'image/jpeg', test: (b: Buffer) => b.length > 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff },
] as const;
export const documentSchema = z.object({ itemId: z.string().uuid().nullable().default(null), name: z.string().trim().min(1).max(120), data: z.string().min(8).max(Math.ceil((MAX_BYTES * 4) / 3) + 8).regex(/^[A-Za-z0-9+/]+={0,2}$/, 'Fichier non compris') }).strict();

tripsRouter.get('/', ah(async (req, res) => void res.json({ items: await listTrips(uid(req)) })));
tripsRouter.post('/', ah(async (req, res) => {
  const profile = await getFullProfile(uid(req));
  const t = await createTrip(uid(req), tripSchema.parse(req.body), profile);
  res.status(201).json(await view(uid(req), await ownTrip(uid(req), t.id), profile));
}));
tripsRouter.get('/:id', ah(async (req, res) => void res.json(await view(uid(req), await ownTrip(uid(req), id(req)), await getFullProfile(uid(req))))));
tripsRouter.delete('/:id', ah(async (req, res) => {
  await deleteTrip(uid(req), id(req));
  res.status(204).end();
}));
/** Aperçu (`apply: false`) ou enregistrement. Un nouveau blocage doit avoir été vu : `acknowledge`. */
tripsRouter.post('/:id/changes', ah(async (req, res) => void res.json(await changeTrip(uid(req), id(req), changeSchema.parse(req.body)))));
/** Dossier complet, références comprises : pour l'appareil de la personne, jamais mis en cache en chemin. */
tripsRouter.get('/:id/dossier', ah(async (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.json({ ...(await view(uid(req), await ownTrip(uid(req), id(req)), await getFullProfile(uid(req)), true)), syncedAt: new Date().toISOString() });
}));
tripsRouter.get('/:id/summary', ah(async (req, res) => void res.json(await summary(uid(req), id(req), summaryQuery.parse(req.query)))));
tripsRouter.get('/:id/late-arrival/:itemId', ah(async (req, res) => void res.json(await lateArrival(uid(req), id(req), id(req, 'itemId')))));

// ── Billets, ajoutés volontairement ──
tripsRouter.post('/:id/documents', ah(async (req, res) => {
  const trip = await ownTrip(uid(req), id(req));
  const b = documentSchema.parse(req.body);
  const bytes = Buffer.from(b.data, 'base64');
  if (bytes.length > MAX_BYTES) throw new HttpError(413, 'too_big', 'Fichier trop lourd : 2 Mo au plus');
  const kind = KINDS.find((k) => k.test(bytes));
  if (!kind) throw new HttpError(422, 'bad_type', 'Seuls les PDF et les images JPEG ou PNG sont acceptés');
  if (b.itemId && !(trip.content as { items?: { id: string }[] }).items?.some((i) => i.id === b.itemId)) throw new HttpError(409, 'item_gone', 'Cette étape n’existe plus : rechargez le voyage');
  if (trip.documents.length >= MAX_DOCS) throw new HttpError(409, 'too_many', `Au plus ${MAX_DOCS} pièces par voyage`);
  const d = await prisma.tripDocument.create({ data: { tripId: trip.id, itemId: b.itemId, name: b.name, mime: kind.mime, size: bytes.length, data: encryptText(b.data) }, omit: { data: true, tripId: true } });
  res.status(201).json(d);
}));
tripsRouter.get('/:id/documents/:docId', ah(async (req, res) => {
  await ownTrip(uid(req), id(req));
  const d = await prisma.tripDocument.findFirst({ where: { id: id(req, 'docId'), tripId: id(req) } });
  if (!d) throw notFound('Pièce');
  res.setHeader('Cache-Control', 'no-store');
  res.json({ id: d.id, name: d.name, mime: d.mime, size: d.size, data: decryptText(d.data) });
}));
tripsRouter.delete('/:id/documents/:docId', ah(async (req, res) => {
  await ownTrip(uid(req), id(req));
  await prisma.tripDocument.deleteMany({ where: { id: id(req, 'docId'), tripId: id(req) } });
  res.status(204).end();
}));
