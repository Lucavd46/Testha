import { randomUUID } from 'node:crypto';
import type { Prisma, RequestFile } from '@prisma/client';
import { z } from 'zod';
import { HttpError, notFound } from '../../lib/errors';
import { prisma, type Tx } from '../../lib/prisma';
import { fmtDayFr, fromLocalDateStr, LOCAL_DATE_RE, localDateStr } from '../../lib/tz';
import { assertNeedsConsent } from '../profile/consent';
import { getFullProfile, type FullProfile } from '../profile/service';
import { board, DEFAULTS, KIND_TEXT, KINDS, SEGMENTS, type Content, type Segment } from './calc';
import { fingerprint, read } from './read';

/** Suivi privé d'une demande de place PMR ou d'assistance. L'app n'envoie rien et ne déduit jamais un envoi. */
const json = (v: unknown) => v as Prisma.InputJsonValue;
const MAX = { files: 100, replies: 15, segments: 12, log: 60 };
const day = z.string().regex(LOCAL_DATE_RE);
const label = (max = 80) => z.string().trim().min(1).max(max);
const text = (max: number) => z.string().trim().max(max).nullable().default(null).transform((t) => t || null);
const uuid = z.string().uuid();
const states = ['draft', 'sent', 'waiting', 'confirmed', 'refused', 'cancelled'] as const;
const sources = ['email', 'sms', 'web', 'phone', 'other'] as const;
const channel = z.discriminatedUnion('type', [
  z.object({ type: z.literal('phone'), value: z.string().trim().regex(/^\+?[\d .()-]{4,25}$/) }).strict(),
  z.object({ type: z.literal('email'), value: z.string().trim().email().max(200) }).strict(),
  // Seulement une adresse web chiffrée, tapée ou collée par la personne ; jamais tirée d'un message.
  z.object({ type: z.literal('web'), value: z.string().trim().url().max(500).refine((u) => u.startsWith('https://')) }).strict(),
]).nullable();
const links = { planId: uuid.nullable().default(null), tripId: uuid.nullable().default(null), itemId: uuid.nullable().default(null) };

export const requestSchema = z.object({ clientId: uuid, title: label(120), kind: z.enum(KINDS), provider: text(120), date: day.nullable().default(null), backDate: day.nullable().default(null), segments: z.array(z.string().max(20)).min(1).max(9).optional(), ...links }).strict();
export const readSchema = z.object({ text: z.string().trim().min(3).max(12_000) }).strict();
const accepted = z.object({ segmentId: uuid.nullable().default(null), key: z.string().max(20).nullable().default(null), state: z.enum(['waiting', 'confirmed', 'refused', 'cancelled']).nullable(), detail: text(400), quote: z.string().trim().min(1).max(2000), expiresOn: day.nullable().default(null) }).strict();
export const opSchema = z.discriminatedUnion('op', [
  z.object({ op: z.literal('edit'), title: label(120), provider: text(120), ref: text(40) }).strict(),
  z.object({ op: z.literal('dates'), date: day.nullable(), backDate: day.nullable() }).strict(),
  z.object({ op: z.literal('channel'), channel }).strict(),
  z.object({ op: z.literal('addSegment'), key: z.string().max(20).nullable().default(null), label: text(60) }).strict(),
  z.object({ op: z.literal('removeSegment'), segmentId: uuid }).strict(),
  /** La personne déclare avoir envoyé. Ouvrir sa messagerie ne suffit jamais. */
  z.object({ op: z.literal('sent'), on: day.nullable().default(null) }).strict(),
  z.object({ op: z.literal('set'), segmentId: uuid, state: z.enum(states), on: day.nullable().default(null), detail: text(400), expiresOn: day.nullable().default(null) }).strict(),
  z.object({ op: z.literal('keep'), segmentId: uuid }).strict(),
  z.object({ op: z.literal('import'), text: readSchema.shape.text, source: z.enum(sources), on: day.nullable().default(null), accepted: z.array(accepted).max(12), ref: text(40) }).strict(),
  z.object({ op: z.literal('removeReply'), replyId: uuid }).strict(),
  z.object({ op: z.literal('followUp'), on: day.nullable() }).strict(),
]);
type Op = z.infer<typeof opSchema>;
export const changeSchema = z.object({ version: z.number().int().positive(), change: opSchema }).strict();

const contentOf = (r: Pick<RequestFile, 'content'>) => r.content as unknown as Content;
const segment = (key: string, name?: string): Segment => ({ id: randomUUID(), key, label: name ?? SEGMENTS[key].label, state: 'draft', on: null, expiresOn: null, detail: null, proof: null, recheck: null });
export const STATE_TEXT: Record<string, string> = { draft: 'À demander', sent: 'Demande envoyée, selon vous', waiting: 'En attente, pas confirmé', confirmed: 'Confirmé', refused: 'Refusé', cancelled: 'Annulé', expired: 'Expiré', check: 'À revérifier' };
const OVERALL_TEXT: Record<string, string> = { draft: 'Brouillon, rien d’envoyé', sent: 'Demande envoyée, selon vous', partial: 'Réponse partielle', confirmed: 'Tout est confirmé', refused: 'Demande refusée', cancelled: 'Demande annulée', expired: 'Une confirmation a expiré', check: 'Un point est à revérifier' };

export async function own(userId: string, id: string) {
  const r = await prisma.requestFile.findFirst({ where: { id, userId } });
  if (!r) throw notFound('Demande');
  return r;
}
const long = (d: string, tz: string) => fmtDayFr(fromLocalDateStr(d, tz), tz);

export async function view(r: RequestFile, p: FullProfile, now = new Date()) {
  const tz = p.timeZone, today = localDateStr(now, tz), c = contentOf(r);
  const b = board(c, today, (d) => long(d, tz));
  const linked = await linkedDates(r, tz);
  return {
    id: r.id, title: r.title, version: r.version, planId: r.planId, tripId: r.tripId, itemId: r.itemId, updatedAt: r.updatedAt,
    kind: c.kind, kindText: KIND_TEXT[c.kind], provider: c.provider, channel: c.channel, ref: c.ref, date: c.date, backDate: c.backDate,
    dateText: c.date ? `${long(c.date, tz)}${c.backDate && c.backDate !== c.date ? `, retour ${long(c.backDate, tz)}` : ''}` : null,
    state: b.overall, stateText: OVERALL_TEXT[b.overall], past: b.past, confirmed: b.confirmed, total: b.segments.length,
    segments: b.segments.map((s) => ({ ...s, stateText: STATE_TEXT[s.state], onText: s.on ? long(s.on, tz) : null, expiresText: s.expiresOn ? long(s.expiresOn, tz) : null, sourceText: s.state === 'draft' ? null : s.proof ? 'Selon le message gardé' : 'Noté par vous' })),
    addable: Object.entries(SEGMENTS).filter(([k]) => !c.segments.some((s) => s.key === k)).map(([key, s]) => ({ key, label: s.label })),
    replies: [...c.replies].sort((x, y) => y.on.localeCompare(x.on)).map(({ hash: _h, ...x }) => ({ ...x, onText: long(x.on, tz), used: c.segments.filter((s) => s.proof?.replyId === x.id).map((s) => s.label) })),
    log: c.log.slice().reverse(),
    followUpOn: r.followUpOn, followUpText: r.followUpOn ? long(r.followUpOn, tz) : null, followUpDue: !!r.followUpOn && r.followUpOn <= today,
    /** Le plan ou l'étape liée a changé de jour : la demande ne suit jamais toute seule. */
    moved: linked && (linked.date !== c.date || (linked.backDate ?? c.backDate) !== c.backDate) ? { ...linked, text: long(linked.date, tz) } : null,
    message: message(c, b.segments, tz),
    note: 'Suivi privé. L’app n’envoie rien et ne vérifie rien auprès du service : une confirmation notée ici vient de vous ou du message que vous avez collé.',
  };
}

/** Texte à relire et à envoyer soi-même : demande, puis relance. Ni besoin, ni diagnostic, ni autre pièce du dossier. */
function message(c: Content, segments: ReturnType<typeof board>['segments'], tz: string) {
  const list = (s: typeof segments) => s.map((x) => `• ${SEGMENTS[x.key]?.ask ?? x.label}`).join('\n');
  const about = [c.date ? `pour le ${long(c.date, tz)}` : null, c.backDate && c.backDate !== c.date ? `retour le ${long(c.backDate, tz)}` : null, c.ref ? `référence ${c.ref}` : null].filter(Boolean).join(', ');
  const drafts = segments.filter((s) => s.state === 'draft'), wait = segments.filter((s) => ['sent', 'waiting', 'check', 'expired'].includes(s.state));
  if (!drafts.length && !wait.length) return null;
  const parts = [
    drafts.length ? `Je souhaite demander :\n${list(drafts)}` : null,
    wait.length ? `Pouvez-vous me dire si ces points sont confirmés ?\n${list(wait)}` : null,
  ].filter(Boolean);
  return { kind: wait.length ? ('followUp' as const) : ('first' as const), subject: `${KIND_TEXT[c.kind]}${c.date ? `, ${long(c.date, tz)}` : ''}`, text: `Bonjour,\n\n${about ? `Je vous écris ${about}.\n\n` : ''}${parts.join('\n\n')}\n\nMerci de me répondre par écrit, point par point.` };
}

async function linkedDates(r: Pick<RequestFile, 'userId' | 'planId' | 'tripId' | 'itemId'>, tz: string) {
  if (r.planId) {
    const plan = await prisma.plan.findFirst({ where: { id: r.planId, userId: r.userId }, select: { date: true } });
    return plan ? { date: localDateStr(plan.date, tz), backDate: null as string | null } : null;
  }
  if (!r.tripId || !r.itemId) return null;
  const t = await prisma.trip.findFirst({ where: { id: r.tripId, userId: r.userId } });
  const i = ((t?.content as { items?: { id: string; kind: string; date: string; endDate?: string }[] } | undefined)?.items ?? []).find((x) => x.id === r.itemId);
  return i ? { date: i.date, backDate: i.kind === 'stay' ? (i.endDate ?? null) : null } : null;
}
async function assertLink(userId: string, l: { planId: string | null; tripId: string | null; itemId: string | null }) {
  if (!l.planId && !l.tripId && !l.itemId) return;
  if (!(await linkedDates({ userId, ...l }, 'UTC'))) throw new HttpError(422, 'no_link', 'Cette sortie ou cette étape n’existe plus');
}

export async function create(userId: string, b: z.infer<typeof requestSchema>) {
  await assertNeedsConsent(userId);
  const { clientId, title, kind, provider, date, backDate, segments, ...link } = b;
  const where = { userId_clientId: { userId, clientId } };
  const same = await prisma.requestFile.findUnique({ where });
  if (same) return same;
  if ((await prisma.requestFile.count({ where: { userId } })) >= MAX.files) throw new HttpError(409, 'too_many', 'Supprimez une ancienne demande avant d’en ajouter');
  order(date, backDate);
  await assertLink(userId, link);
  const keys = [...new Set(segments ?? DEFAULTS[kind])];
  if (keys.some((k) => !SEGMENTS[k])) throw new HttpError(422, 'unknown_segment', 'Point à suivre inconnu');
  const content: Content = { kind, provider, channel: null, ref: null, date, backDate, segments: keys.map((k) => segment(k)), replies: [], log: [] };
  try {
    return await prisma.requestFile.create({ data: { userId, clientId, title, ...link, content: json(content) } });
  } catch (e) {
    if ((e as { code?: string }).code !== 'P2002') throw e;
    return prisma.requestFile.findUniqueOrThrow({ where });
  }
}
const order = (date: string | null, back: string | null) => {
  if (back && (!date || back < date)) throw new HttpError(422, 'bad_dates', date ? 'Le retour est avant l’aller' : 'Indiquez d’abord la date de l’aller');
};

/** Aperçu seulement : rien n'est gardé, pas même le texte. */
export function preview(r: RequestFile, body: z.infer<typeof readSchema>) {
  const c = contentOf(r);
  const x = read(body.text, c.segments, [c.date, c.backDate]);
  const hash = fingerprint(body.text);
  return {
    ...x,
    proposals: x.proposals.map((q) => {
      const now = c.segments.find((s) => s.id === q.segmentId);
      return { ...q, label: q.label ?? (q.key ? SEGMENTS[q.key].label : null), stateText: q.state ? STATE_TEXT[q.state] : null, now: now ? STATE_TEXT[now.state] : null };
    }),
    alreadyKept: c.replies.some((k) => k.hash === hash),
  };
}

function apply(c: Content, op: Op, r: { title: string; followUpOn: string | null }, today: string, dayText: (d: string) => string): Content {
  const find = (id: string) => {
    const s = c.segments.find((x) => x.id === id);
    if (!s) throw new HttpError(409, 'segment_gone', 'Ce point n’existe plus : rechargez la demande');
    return s;
  };
  const past = (d: string | null) => {
    if (d && d > today) throw new HttpError(422, 'future_date', 'Cette date est dans le futur');
    return d ?? today;
  };
  const log = (t: string) => [...c.log, { at: new Date().toISOString(), text: t }].slice(-MAX.log);
  const put = (id: string, o: Partial<Segment>) => c.segments.map((s) => (s.id === id ? { ...s, ...o } : s));
  const room = (n = 1) => { if (c.segments.length + n > MAX.segments) throw new HttpError(409, 'too_many', `Au plus ${MAX.segments} points par demande`); };
  switch (op.op) {
    case 'edit': r.title = op.title; return { ...c, provider: op.provider, ref: op.ref };
    case 'dates': {
      order(op.date, op.backDate);
      const going = op.date !== c.date, back = (op.backDate ?? op.date) !== (c.backDate ?? c.date);
      if (!going && !back && op.backDate === c.backDate) return c;
      // Une réponse portait sur l'ancien jour : elle n'est ni effacée ni reportée, elle est à relire.
      const touched = (s: Segment) => (s.key === 'back' ? back : s.key === 'booking' || s.key === 'ticket' || s.key === 'room' ? going || back : going);
      const segments = c.segments.map((s) => (touched(s) && (s.state === 'confirmed' || s.state === 'waiting' || s.state === 'sent') ? { ...s, recheck: { why: 'date' as const, from: s.recheck?.why === 'date' ? s.recheck.from : s.key === 'back' ? (c.backDate ?? c.date) : c.date } } : s));
      return { ...c, date: op.date, backDate: op.backDate, segments, log: log(`Date changée : ${op.date ? dayText(op.date) : 'non précisée'}`) };
    }
    case 'channel': return { ...c, channel: op.channel };
    case 'addSegment': {
      room();
      if (op.key ? !SEGMENTS[op.key] : !op.label) throw new HttpError(422, 'unknown_segment', 'Donnez un nom à ce point');
      const s = segment(op.key ?? `own:${randomUUID().slice(0, 8)}`, op.key ? undefined : op.label!);
      if (c.segments.some((x) => x.label.toLowerCase() === s.label.toLowerCase())) throw new HttpError(409, 'segment_exists', 'Ce point est déjà suivi');
      return { ...c, segments: [...c.segments, s] };
    }
    case 'removeSegment':
      find(op.segmentId);
      if (c.segments.length === 1) throw new HttpError(422, 'last_segment', 'Gardez au moins un point à suivre');
      return { ...c, segments: c.segments.filter((s) => s.id !== op.segmentId) };
    case 'sent': {
      if (!c.segments.some((s) => s.state === 'draft')) throw new HttpError(422, 'nothing_to_send', 'Tous les points ont déjà été demandés');
      const on = past(op.on);
      return { ...c, segments: c.segments.map((s) => (s.state === 'draft' ? { ...s, state: 'sent' as const, on } : s)), log: log('Envoi déclaré par vous') };
    }
    case 'set': {
      const s = find(op.segmentId);
      const same = s.state === op.state && s.proof;
      return { ...c, segments: put(s.id, { state: op.state, on: op.state === 'draft' ? null : past(op.on), detail: op.detail, expiresOn: op.expiresOn, proof: same ? s.proof : null, recheck: null }), log: log(`${s.label} : ${STATE_TEXT[op.state].toLowerCase()}, noté par vous`) };
    }
    case 'keep': {
      const s = find(op.segmentId);
      return { ...c, segments: put(s.id, { recheck: null }), log: log(`${s.label} : relu, toujours valable selon vous`) };
    }
    case 'import': {
      const on = past(op.on), hash = fingerprint(op.text);
      for (const a of op.accepted) if (!op.text.includes(a.quote)) throw new HttpError(422, 'bad_quote', 'Ce passage n’est pas dans le message');
      const kept = c.replies.find((x) => x.hash === hash);
      if (!kept && c.replies.length >= MAX.replies) throw new HttpError(409, 'too_many', 'Retirez une ancienne réponse avant d’en garder une autre');
      const reply = kept ?? { id: randomUUID(), hash, text: op.text, source: op.source, on };
      let segments = c.segments;
      const said: string[] = [];
      for (const a of op.accepted) {
        let s = a.segmentId ? segments.find((x) => x.id === a.segmentId) : segments.find((x) => a.key && x.key === a.key);
        if (a.segmentId && !s) throw new HttpError(409, 'segment_gone', 'Ce point n’existe plus : relisez le message');
        if (!s) {
          if (!a.key || !SEGMENTS[a.key]) throw new HttpError(422, 'unknown_segment', 'Choisissez le point concerné');
          room(segments.length - c.segments.length + 1);
          s = segment(a.key);
          segments = [...segments, s];
        }
        const id = s.id, next = { state: a.state ?? s.state, detail: a.detail ?? s.detail, proof: { replyId: reply.id, quote: a.quote } };
        if (s.proof?.replyId === reply.id && s.state === next.state && s.detail === next.detail && !s.recheck) continue;
        // Un détail seul (heure de rendez-vous) ne change pas l'état et ne prouve pas une confirmation.
        segments = segments.map((x) => (x.id === id ? { ...x, ...next, proof: a.state ? next.proof : x.proof, on: a.state ? reply.on : x.on, expiresOn: a.state ? a.expiresOn : x.expiresOn, recheck: a.state ? null : x.recheck } : x));
        said.push(`${s.label} : ${a.state ? STATE_TEXT[a.state].toLowerCase() : 'précision ajoutée'}`);
      }
      return { ...c, ref: op.ref ?? c.ref, segments, replies: kept ? c.replies : [...c.replies, reply], log: said.length || !kept ? log(said.length ? `Message validé. ${said.join(' ; ')}` : 'Message gardé, aucun point changé') : c.log };
    }
    case 'removeReply':
      if (!c.replies.some((x) => x.id === op.replyId)) throw new HttpError(409, 'reply_gone', 'Ce message n’est plus là : rechargez la demande');
      return { ...c, replies: c.replies.filter((x) => x.id !== op.replyId), segments: c.segments.map((s) => (s.proof?.replyId === op.replyId ? { ...s, proof: null, recheck: s.recheck ?? { why: 'proof' as const, from: null } } : s)), log: log('Message retiré') };
    case 'followUp': r.followUpOn = op.on; return c;
  }
}

export async function change(userId: string, id: string, b: z.infer<typeof changeSchema>) {
  await assertNeedsConsent(userId);
  const [r, p] = await Promise.all([own(userId, id), getFullProfile(userId)]);
  const moved = () => new HttpError(409, 'request_changed', 'Cette demande a changé entre-temps : rechargez-la');
  if (r.version !== b.version) throw moved();
  const today = localDateStr(new Date(), p.timeZone);
  if (b.change.op === 'followUp' && b.change.on && b.change.on < today) throw new HttpError(422, 'past_date', 'Choisissez un jour à venir');
  const head = { title: r.title, followUpOn: r.followUpOn };
  const content = apply(contentOf(r), b.change, head, today, (d) => long(d, p.timeZone));
  const done = await prisma.requestFile.updateMany({ where: { id, userId, version: b.version }, data: { ...head, content: json(content), version: { increment: 1 } } });
  if (!done.count) throw moved();
  return view(await own(userId, id), p);
}

export async function list(userId: string, q: { planId?: string; tripId?: string }) {
  const p = await getFullProfile(userId);
  const rows = await prisma.requestFile.findMany({ where: { userId, ...q }, orderBy: { updatedAt: 'desc' } });
  return Promise.all(rows.map(async (r) => {
    const v = await view(r, p);
    return { id: v.id, title: v.title, kindText: v.kindText, provider: v.provider, dateText: v.dateText, state: v.state, stateText: v.stateText, confirmed: v.confirmed, total: v.total, past: v.past, moved: !!v.moved, followUpDue: v.followUpDue, planId: v.planId, tripId: v.tripId, itemId: v.itemId };
  }));
}
export const eraseRequests = (tx: Tx, userId: string) => tx.requestFile.deleteMany({ where: { userId } });
export const requestsExport = (userId: string) => prisma.requestFile.findMany({ where: { userId }, omit: { userId: true } });
