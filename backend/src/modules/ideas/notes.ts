import type { Prisma } from '@prisma/client';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { HttpError } from '../../lib/errors';
import { assertNeedsConsent } from '../profile/consent';
import { cents, costsSchema, type Costs } from './budget';

/** Ce que la personne note sur une idée : l'écarter (avec une raison modifiable) ou donner ses prix. Privé et chiffré. */
export const REASONS = {
  NOT_INTERESTED: 'Ça ne m’intéresse pas',
  TOO_FAR: 'Trop loin',
  TOO_EXPENSIVE: 'Trop cher',
  NOT_ADAPTED: 'Pas adapté pour moi',
  ALREADY_DONE: 'Déjà fait',
  OTHER: 'Autre raison',
} as const;
export type Reason = keyof typeof REASONS;

export const ideaKey = z.string().regex(/^(place|event|culture):[0-9a-f-]{36}$/, 'Idée inconnue');
export const dismissSchema = z.object({ key: ideaKey, title: z.string().trim().min(1).max(200), reason: z.enum(Object.keys(REASONS) as [Reason, ...Reason[]]), note: z.string().trim().max(200).nullable().optional() }).strict();
export const ideaCostsSchema = z.object({ key: ideaKey, title: z.string().trim().min(1).max(200), costs: costsSchema }).strict();
export const settingsSchema = z
  .object({
    budgetCents: cents.nullable(),
    reserveCents: cents.nullable(),
    maxTripMinutes: z.number().int().min(5).max(240).nullable(),
    /** Prix habituels : appliqués à toutes les idées, sauf prix noté pour l'une d'elles. */
    costs: costsSchema.omit({ ticket: true }),
    /** Raccourci « J'ai 2 heures » de l'accueil ; null : masqué. */
    quickMinutes: z.number().int().min(30).max(480).nullable().default(120),
  })
  .strict();
export type IdeaSettings = z.infer<typeof settingsSchema>;
export const DEFAULTS: IdeaSettings = { budgetCents: null, reserveCents: null, maxTripMinutes: null, costs: {}, quickMinutes: 120 };

interface Note {
  title: string;
  dismissed?: { reason: Reason; note: string | null; at: string };
  costs?: Costs;
}
const SETTINGS = 'settings';
const MAX_NOTES = 300;
const json = (v: unknown) => v as Prisma.InputJsonValue;

export async function readNotes(userId: string) {
  const rows = await prisma.ideaNote.findMany({ where: { userId }, orderBy: { updatedAt: 'desc' } });
  const own = settingsSchema.safeParse(rows.find((r) => r.ref === SETTINGS)?.content);
  return { settings: own.success ? own.data : DEFAULTS, notes: new Map(rows.filter((r) => r.ref !== SETTINGS).map((r) => [r.ref, r.content as unknown as Note])) };
}

export async function saveSettings(userId: string, s: IdeaSettings) {
  await prisma.ideaNote.upsert({ where: { userId_ref: { userId, ref: SETTINGS } }, create: { userId, ref: SETTINGS, content: json(s) }, update: { content: json(s) } });
  return s;
}

async function change(userId: string, ref: string, edit: (n: Note | null) => Note | null) {
  const row = await prisma.ideaNote.findUnique({ where: { userId_ref: { userId, ref } } });
  const next = edit((row?.content as unknown as Note) ?? null);
  if (!next || (!next.dismissed && !next.costs)) return void (await prisma.ideaNote.deleteMany({ where: { userId, ref } }));
  if (!row && (await prisma.ideaNote.count({ where: { userId } })) >= MAX_NOTES) throw new HttpError(409, 'too_many', 'Reprenez d’anciennes idées écartées avant d’en ajouter');
  await prisma.ideaNote.upsert({ where: { userId_ref: { userId, ref } }, create: { userId, ref, content: json(next) }, update: { content: json(next) } });
}

export async function dismiss(userId: string, b: z.infer<typeof dismissSchema>) {
  // « Pas adapté pour moi » parle des besoins : même accord que pour eux.
  if (b.reason === 'NOT_ADAPTED' || b.note) await assertNeedsConsent(userId);
  await change(userId, b.key, (n) => ({ ...n, title: b.title, dismissed: { reason: b.reason, note: b.note || null, at: new Date().toISOString() } }));
}
export const restore = (userId: string, key: string) => change(userId, key, (n) => n && { title: n.title, costs: n.costs });
export const setCosts = (userId: string, b: z.infer<typeof ideaCostsSchema>) =>
  change(userId, b.key, (n) => ({ ...n, title: b.title, costs: Object.keys(b.costs).length ? b.costs : undefined }));

export async function dismissedList(userId: string) {
  const { notes } = await readNotes(userId);
  return [...notes].filter(([, n]) => n.dismissed).map(([key, n]) => ({ key, title: n.title, reason: n.dismissed!.reason, reasonLabel: REASONS[n.dismissed!.reason], note: n.dismissed!.note, at: n.dismissed!.at }));
}
