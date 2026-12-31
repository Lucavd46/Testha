import type { Plan } from '@prisma/client';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { HttpError, notFound } from '../../lib/errors';
import { addLocalDays, fmtDayFr, fmtHm, fromLocalDateStr, LOCAL_DATE_RE, localDateStr, pastDay } from '../../lib/tz';
import { NEED_KEY, type NeedCheck } from '../places/accessibility';
import { assertNeedsConsent } from '../profile/consent';
import { getFullProfile, type FullProfile } from '../profile/service';
import { answerStatus, BOOKING_TOPICS, DEFAULT_VALID_DAYS, describeAnswer, loadAnswers, MAX_VALID_DAYS, SOURCES, TOPIC_KEYS, TOPICS, type Answer, type AnswerContent, type Topic } from './answers';
import type { PlanContent } from './engine';

/** « Que demander au lieu ? » : questions tirées des points non sûrs d'un plan, et réponses notées en privé. */
const day = z.string().regex(LOCAL_DATE_RE);
const text = (max: number) => z.string().trim().max(max).nullable().optional().transform((v) => v || null);
const fields = {
  state: z.enum(['ASKED', 'ANSWERED']).default('ANSWERED'),
  access: text(80),
  value: z.string().max(10).nullable().optional(),
  conditions: text(300),
  note: text(1000),
  source: z.enum(Object.keys(SOURCES) as [keyof typeof SOURCES]).default('phone'),
  scope: z.enum(['OUTING', 'PLACE']).default('OUTING'),
  answeredOn: day.nullable().optional(),
  validUntil: day.nullable().optional(),
  remindAt: z.coerce.date().nullable().optional(),
};
export const answerSchema = z.object({ topic: z.enum(TOPIC_KEYS), ...fields }).strict();
export const answerUpdateSchema = z.object(fields).strict();

/** Une réponse sur un billet, une place ou un transport ne vaut jamais pour une autre date. */
const ONE_DAY = new Set<Topic>(['ticket', 'pmr_request', 'pmr_confirmed', 'transport_booked', 'boarding']);

function outingOf(plan: Plan, profile: FullProfile) {
  const c = plan.content as unknown as PlanContent;
  if (!c.place) throw new HttpError(422, 'plan_blocked', 'Ce plan n’a pas encore de lieu');
  const startsAt = new Date(c.window?.start ?? c.place.event?.startsAt ?? plan.date);
  return { c, place: c.place, startsAt, day: localDateStr(startsAt, profile.timeZone) };
}

const why = (n: NeedCheck) =>
  n.result === 'unmet' ? 'Non selon les informations connues : une autre entrée existe peut-être.' : n.reason === 'opposed' || n.reason === 'contested' ? 'Deux informations se contredisent.' : n.result === 'met' ? 'Déclaré, pas vérifié sur place.' : n.reason === 'partial' ? 'Réponse partielle notée : à préciser.' : n.reason === 'outdated' ? 'L’information connue est trop ancienne.' : 'Aucune information.';

export async function questionsFor(userId: string, plan: Plan) {
  const profile = await getFullProfile(userId);
  const tz = profile.timeZone;
  const { c, place, startsAt, day: outingDay } = outingOf(plan, profile);
  const answers = (await loadAnswers(userId)).filter((a) => a.placeKey === place.placeId);
  const status = new Map(answers.map((a) => [a.id, answerStatus(a, outingDay, tz)]));
  const has = (topic: Topic, s: string) => answers.some((a) => a.content.topic === topic && status.get(a.id) === s);

  // Points non sûrs, l'indispensable d'abord. Une réponse attendue n'est pas reposée.
  const byNeed = new Map(TOPIC_KEYS.filter((t) => TOPICS[t].need && t !== 'pmr_confirmed').map((t) => [TOPICS[t].need as string, t]));
  const open: { topic: Topic; why: string; essential: boolean; rank: number }[] = [];
  const add = (topic: Topic, reason: string, essential: boolean, rank: number) => {
    if (!has(topic, 'asked') && !open.some((o) => o.topic === topic)) open.push({ topic, why: reason, essential, rank });
  };
  for (const n of place.needs) {
    const topic = byNeed.get(n.need);
    if (!topic) continue;
    if (n.result === 'unmet') {
      // Porte trop étroite ou marches : demander s'il y a un autre accès.
      if (NEED_KEY[n.need] === 'ENTRANCE_STEP_FREE' || n.need === 'wide_door' || n.need === 'max_step') add('entrance', why(n), n.essential, n.essential ? 0 : 3);
    } else if (n.result === 'unknown') add(topic, why(n), n.essential, n.essential ? 1 : 3);
    else if (n.status === 'DECLARED' && !n.note && n.need !== 'max_step') add(topic, why(n), n.essential, n.essential ? 2 : 4);
  }
  const wheels = profile.mobilityModes.some((m) => ['manual_wheelchair', 'electric_wheelchair', 'scooter'].includes(m));
  if (!place.needs.some((n) => ['step_free_entrance', 'max_step'].includes(n.need)) && place.accessLevel !== 'verified_accessible') add('entrance', 'On ne sait pas s’il y a des marches.', wheels, wheels ? 1 : 3);
  const seated = c.intent.categories.some((x) => ['CONCERT_VENUE', 'FESTIVAL', 'CINEMA'].includes(x));
  if (seated && wheels && !has('wheelchair_spot', 'valid') && !has('pmr_confirmed', 'valid')) add('wheelchair_spot', 'Disponibilité non connue.', false, 2.5);
  open.sort((a, b) => a.rank - b.rank);
  const line = ({ topic, why: w, essential }: (typeof open)[number]) => ({ topic, label: TOPICS[topic].label, question: TOPICS[topic].question, why: w, essential });
  const top = open.slice(0, 3).map(line);

  const venue = place.virtualVenue ? null : await prisma.place.findUnique({ where: { id: place.placeId }, select: { phone: true, website: true } });
  const event = c.cultureEvent;
  const contact = { phone: venue?.phone ?? event?.phone ?? null, email: event?.email ?? null, website: venue?.website ?? event?.website ?? null };
  const when = `le ${fmtDayFr(startsAt, tz)} à ${fmtHm(startsAt, tz).replace(':', ' h ')}`;
  const boarding = (c.findings ?? []).find((f) => f.topic === 'Accessibilité du trajet' && f.state !== 'verified' && f.essential);
  const info = c.travel?.alternatives[0] ?? null;
  return {
    planId: plan.id,
    place: { name: place.name, title: place.event?.title ?? place.name },
    outingDay,
    when,
    contact: contact.phone || contact.email || contact.website ? contact : null,
    questions: top,
    more: open.slice(3).map(line),
    /** Texte à relire et à envoyer soi-même. Il ne dit rien du handicap ni des seuils de la personne. */
    message: top.length ? `Bonjour,\n\nJe prépare une sortie ${place.event ? `pour « ${place.event.title} », ` : ''}à ${place.name}, ${when}. Pouvez-vous me répondre sur ${top.length > 1 ? 'ces points' : 'ce point'} ?\n\n${top.map((q, i) => `${i + 1}. ${q.question}`).join('\n')}\n\nMerci beaucoup.` : null,
    transport: boarding && !has('boarding', 'valid') ? { topic: 'boarding', label: TOPICS.boarding.label, question: TOPICS.boarding.question, contact: info ? { name: info.name, phone: info.phone } : null } : null,
    bookings: (seated ? BOOKING_TOPICS : (['ticket'] as const)).map((t) => {
      const a = answers.find((x) => x.content.topic === t && ['valid', 'asked'].includes(status.get(x.id)!));
      return { topic: t, label: TOPICS[t].label, state: !a ? 'todo' : a.state === 'ASKED' ? 'asked' : a.content.value === 'yes' ? 'yes' : 'no', answerId: a?.id ?? null };
    }),
    answers: answers.map((a) => serializeAnswer(a, status.get(a.id)!, answers.some((b) => b !== a && b.content.topic === a.content.topic && b.content.access === a.content.access && status.get(b.id) === 'valid' && status.get(a.id) === 'valid' && b.content.value !== a.content.value))),
    topics: TOPIC_KEYS.map((t) => ({ topic: t, label: TOPICS[t].label, input: TOPICS[t].input, oneDay: ONE_DAY.has(t), access: ['entrance', 'door_width', 'step_height'].includes(t) })),
    note: 'Vos notes sont privées : ni le lieu, ni vos contacts, ni les autres personnes ne les voient. Rien n’est envoyé par l’application.',
  };
}

const serializeAnswer = (a: Answer, status: string, opposed: boolean) => ({
  id: a.id,
  ...a.content,
  label: TOPICS[a.content.topic].label,
  text: a.state === 'ASKED' ? 'Réponse attendue' : describeAnswer(a),
  status,
  opposed,
  scope: a.scope,
  outingDay: a.outingDay,
  answeredOn: a.answeredOn,
  validUntil: a.validUntil,
  remindAt: a.remindAt,
});

function check(topic: Topic, b: z.infer<typeof answerUpdateSchema>, outingDay: string, tz: string, now: Date) {
  const input = TOPICS[topic].input;
  if (b.state === 'ANSWERED') {
    const ok = input === 'cm' ? /^\d{1,3}([.,]\d)?$/.test(b.value ?? '') && Number(b.value!.replace(',', '.')) <= 500 : ['yes', 'no', 'partial'].includes(b.value ?? '');
    if (!ok) throw new HttpError(422, 'value_needed', input === 'cm' ? 'Indiquez une mesure en centimètres' : 'Indiquez la réponse obtenue');
  }
  const today = localDateStr(now, tz);
  const said = b.answeredOn ? pastDay(b.answeredOn, now, tz) : today;
  if (!said) throw new HttpError(422, 'future_answer', 'La date de la réponse est dans le futur');
  const scope = ONE_DAY.has(topic) ? 'OUTING' : b.scope;
  const answeredOn = b.state === 'ANSWERED' ? said : null;
  const end = (d: string) => addLocalDays(fromLocalDateStr(d, tz), 1, tz);
  let validUntil: Date | null = null;
  if (scope === 'PLACE' && answeredOn) {
    const from = fromLocalDateStr(answeredOn, tz);
    const max = addLocalDays(from, MAX_VALID_DAYS, tz);
    const asked = b.validUntil ? end(b.validUntil) : addLocalDays(from, DEFAULT_VALID_DAYS, tz);
    if (asked <= from) throw new HttpError(422, 'validity', 'La date de fin est avant la réponse');
    validUntil = asked < max ? asked : max;
  }
  if (b.remindAt && b.remindAt <= now) throw new HttpError(422, 'past_reminder', 'Choisissez un rappel à venir');
  return { scope, answeredOn, validUntil, outingDay: scope === 'OUTING' ? outingDay : null, remindAt: b.state === 'ASKED' ? (b.remindAt ?? null) : null, state: b.state } as const;
}

const contentOf = (topic: Topic, b: z.infer<typeof answerUpdateSchema>, placeName: string): AnswerContent => ({
  topic,
  access: ['entrance', 'door_width', 'step_height'].includes(topic) ? b.access : null,
  value: b.state === 'ANSWERED' ? (b.value?.replace(',', '.') ?? null) : null,
  conditions: b.conditions,
  note: b.note,
  source: b.source,
  placeName,
});

const MAX_ANSWERS = 300;
export async function addAnswer(userId: string, plan: Plan, body: z.infer<typeof answerSchema>, now = new Date()) {
  await assertNeedsConsent(userId);
  const profile = await getFullProfile(userId);
  const { place, day: outingDay } = outingOf(plan, profile);
  if ((await prisma.venueAnswer.count({ where: { userId } })) >= MAX_ANSWERS) throw new HttpError(409, 'too_many', 'Supprimez d’anciennes notes avant d’en ajouter');
  const { topic, ...b } = body;
  await prisma.venueAnswer.create({ data: { userId, placeKey: place.placeId, content: { ...contentOf(topic, b, place.name) }, ...check(topic, b, outingDay, profile.timeZone, now) } });
}

async function ownAnswer(userId: string, plan: Plan, id: string) {
  const a = (await prisma.venueAnswer.findFirst({ where: { id, userId } })) as unknown as Answer | null;
  if (!a || a.placeKey !== (plan.content as unknown as PlanContent).place?.placeId) throw notFound('Note');
  return a;
}

export async function updateAnswer(userId: string, plan: Plan, id: string, b: z.infer<typeof answerUpdateSchema>, now = new Date()) {
  await assertNeedsConsent(userId);
  const a = await ownAnswer(userId, plan, id);
  const profile = await getFullProfile(userId);
  // Une réponse reçue pour une autre sortie garde son jour : la modifier ne la fait pas valoir pour celle-ci.
  const outingDay = a.outingDay ?? outingOf(plan, profile).day;
  await prisma.venueAnswer.updateMany({ where: { id, userId }, data: { content: { ...contentOf(a.content.topic, b, a.content.placeName) }, ...check(a.content.topic, b, outingDay, profile.timeZone, now) } });
}

export async function removeAnswer(userId: string, plan: Plan, id: string) {
  await ownAnswer(userId, plan, id);
  await prisma.venueAnswer.deleteMany({ where: { id, userId } });
}
