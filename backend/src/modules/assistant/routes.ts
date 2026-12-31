import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import type { Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { ah, notFound } from '../../lib/errors';
import { uid } from '../../lib/auth';
import { respond } from './orchestrator';
import type { DialogContext } from './dialog';
import { decryptJson, encryptJson } from '../../lib/crypto';

export const assistantRouter = Router();

assistantRouter.use(
  rateLimit({
    windowMs: 60_000,
    limit: process.env.NODE_ENV === 'test' ? 1000 : 20,
    keyGenerator: (req) => uid(req),
    message: { error: { code: 'rate_limited', message: 'Doucement ! Réessayez dans une minute.' } },
  }),
);

assistantRouter.get(
  '/conversations',
  ah(async (req, res) => {
    const items = await prisma.conversation.findMany({ where: { userId: uid(req) }, omit: { contextEnc: true }, orderBy: { updatedAt: 'desc' }, take: 30 });
    res.json({ items });
  }),
);

assistantRouter.get(
  '/conversations/:id',
  ah(async (req, res) => {
    const conv = await prisma.conversation.findFirst({
      where: { id: z.string().uuid().parse(req.params.id), userId: uid(req) },
      omit: { contextEnc: true },
      include: { messages: { orderBy: { createdAt: 'asc' } } },
    });
    if (!conv) throw notFound('Conversation');
    res.json(conv);
  }),
);

assistantRouter.delete(
  '/conversations/:id',
  ah(async (req, res) => {
    await prisma.conversation.deleteMany({ where: { id: z.string().uuid().parse(req.params.id), userId: uid(req) } });
    res.status(204).end();
  }),
);

/** Effacer tout l'historique Copilot. */
assistantRouter.delete(
  '/conversations',
  ah(async (req, res) => {
    await prisma.conversation.deleteMany({ where: { userId: uid(req) } });
    res.status(204).end();
  }),
);

export const messageSchema = z.object({
  conversationId: z.string().uuid().optional(),
  message: z.string().trim().min(1).max(2000),
  /** Plan ouvert à l'écran : « même sortie vendredi » parle de celui-ci. */
  planId: z.string().uuid().optional(),
});

assistantRouter.post(
  '/messages',
  ah(async (req, res) => {
    const userId = uid(req);
    const body = messageSchema.parse(req.body);
    const conv = body.conversationId
      ? await prisma.conversation.findFirst({ where: { id: body.conversationId, userId }, include: { messages: { orderBy: { createdAt: 'asc' }, take: 50 } } })
      : await prisma.conversation.create({ data: { userId, title: body.message.slice(0, 60) }, include: { messages: true } });
    if (!conv) throw notFound('Conversation');
    const history = conv.messages.map((m) => ({ role: m.role as 'user' | 'assistant', content: m.content }));
    const context = decryptJson<DialogContext>(conv.contextEnc, {});
    if (body.planId && body.planId !== context.last?.planId) {
      if (!(await prisma.plan.count({ where: { id: body.planId, userId } }))) throw notFound('Plan');
      context.last = { planId: body.planId, kind: 'plan' };
      context.edit = undefined;
      context.pending = undefined;
    }
    const reply = await respond(userId, body.message, history, context);
    const [userMsg, botMsg] = await prisma.$transaction([
      prisma.chatMessage.create({ data: { conversationId: conv.id, role: 'user', content: body.message } }),
      prisma.chatMessage.create({
        data: { conversationId: conv.id, role: 'assistant', content: reply.content, payload: (reply.payload ?? undefined) as Prisma.InputJsonValue | undefined },
      }),
      prisma.conversation.update({ where: { id: conv.id }, data: { updatedAt: new Date(), contextEnc: encryptJson(reply.context) } }),
    ]);
    res.status(201).json({ conversationId: conv.id, userMessage: userMsg, reply: botMsg, engine: reply.engine, tool: reply.tool ?? null, privacy: reply.privacy ?? null });
  }),
);
