import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { uid, type AuthedRequest } from '../../lib/auth';
import { encryptText, sha256 } from '../../lib/crypto';
import { ah, HttpError } from '../../lib/errors';
import { pushEnabled } from './fcm';

export const pushRouter = Router();
const sid = (req: unknown) => (req as AuthedRequest).sessionId!;

export const pushDeviceSchema = z.object({
  /** Identifiant d'installation Firebase, créé sur l'appareil après l'accord. */
  fid: z.string().regex(/^[\w-]{10,200}$/),
  acceptGoogle: z.literal(true, { message: 'Votre accord explicite est requis' }),
}).strict();

pushRouter.get('/push', ah(async (req, res) => {
  res.json({ available: pushEnabled(), active: (await prisma.pushDevice.count({ where: { userId: uid(req), sessionId: sid(req) } })) > 0 });
}));

pushRouter.put('/push', ah(async (req, res) => {
  const { fid } = pushDeviceSchema.parse(req.body);
  if (!pushEnabled()) throw new HttpError(409, 'push_unavailable', 'Les notifications push ne sont pas disponibles sur ce serveur');
  const [userId, sessionId, fidHash] = [uid(req), sid(req), sha256(fid)];
  await prisma.$transaction(async (tx) => {
    // Un seul appareil par session, et un appareil n'appartient qu'au dernier compte connecté dessus.
    await tx.pushDevice.deleteMany({ where: { OR: [{ sessionId, fidHash: { not: fidHash } }, { fidHash, userId: { not: userId } }] } });
    await tx.pushDevice.upsert({ where: { fidHash }, create: { userId, sessionId, fidHash, fidEnc: encryptText(fid) }, update: { sessionId } });
  });
  res.status(204).end();
}));

pushRouter.delete('/push', ah(async (req, res) => {
  await prisma.pushDevice.deleteMany({ where: { userId: uid(req), sessionId: sid(req) } });
  res.status(204).end();
}));
