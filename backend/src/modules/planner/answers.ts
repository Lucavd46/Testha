import type { VenueAnswer } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { fromLocalDateStr, addLocalDays } from '../../lib/tz';
import type { NeedCheck } from '../places/accessibility';
import type { Sensitive } from '../profile/service';

/**
 * F9 : réponses obtenues d'un lieu et notées par la personne.
 *
 *  - strictement privées : elles ne changent que ses propres plans, jamais la fiche publique du lieu ;
 *  - jamais « vérifié » : une réponse notée lève une incertitude, elle ne prouve rien pour les autres ;
 *  - une réponse vaut pour un jour, ou pour le lieu jusqu'à une date ; ensuite elle redevient une question ;
 *  - deux informations opposées ne se départagent pas toutes seules : le point redevient à vérifier.
 */
export const TOPICS = {
  entrance: { label: 'Entrée', input: 'yesno', need: 'step_free_entrance', question: 'Peut-on entrer sans aucune marche ? Si c’est par une autre porte, laquelle, et qui l’ouvre ?' },
  door_width: { label: 'Largeur de passage de la porte', input: 'cm', need: 'wide_door', question: 'Quelle est la largeur de passage de la porte, en centimètres ?' },
  step_height: { label: 'Hauteur de la marche ou du seuil', input: 'cm', need: 'max_step', question: 'Quelle est la hauteur de la marche ou du seuil à l’entrée, en centimètres ?' },
  elevator: { label: 'Ascenseur', input: 'yesno', need: 'elevator', question: 'L’ascenseur sera-t-il en service, et dessert-il le bon étage ?' },
  wheelchair_spot: { label: 'Emplacement fauteuil', input: 'yesno', need: 'pmr_seating', question: 'Y a-t-il un emplacement pour un fauteuil, et comment le réserver ?' },
  companion: { label: 'Accompagnant·e', input: 'yesno', need: 'companion_allowed', question: 'Une personne accompagnante peut-elle entrer, et à quel tarif ?' },
  toilet: { label: 'Toilettes adaptées', input: 'yesno', need: 'accessible_toilet', question: 'Y a-t-il des toilettes adaptées, ouvertes pendant la sortie et accessibles sans marche ?' },
  parking: { label: 'Stationnement PMR', input: 'yesno', need: 'pmr_parking', question: 'Où se trouve la place de stationnement réservée la plus proche de l’entrée ?' },
  quiet_space: { label: 'Espace calme', input: 'yesno', need: 'quiet_space', question: 'Y a-t-il un endroit calme où faire une pause ?' },
  rest_seating: { label: 'Assises de repos', input: 'yesno', need: 'rest_seating', question: 'Peut-on s’asseoir pour attendre ou se reposer ?' },
  boarding: { label: 'Embarquement', input: 'yesno', need: null, question: 'Peut-on monter et descendre avec une rampe ou de plain-pied, à ces arrêts et à ces heures ?' },
  transport_booked: { label: 'Transport réservé', input: 'yesno', need: null, question: 'Mon transport est-il réservé pour l’aller et pour le retour ?' },
  ticket: { label: 'Billet', input: 'yesno', need: null, question: 'Reste-t-il des billets pour cette date ?' },
  pmr_request: { label: 'Demande de place PMR', input: 'yesno', need: null, question: 'Comment demander une place PMR ?' },
  pmr_confirmed: { label: 'Place PMR confirmée', input: 'yesno', need: 'pmr_seating', question: 'La place PMR est-elle confirmée à mon nom ?' },
} as const satisfies Record<string, { label: string; input: 'yesno' | 'cm'; need: string | null; question: string }>;
export type Topic = keyof typeof TOPICS;
export const TOPIC_KEYS = Object.keys(TOPICS) as [Topic, ...Topic[]];
export const BOOKING_TOPICS = ['ticket', 'pmr_request', 'pmr_confirmed'] as const;
export const SOURCES = { phone: 'au téléphone', email: 'par e-mail', onsite: 'sur place', website: 'sur le site officiel', other: 'autrement' } as const;

export interface AnswerContent {
  topic: Topic;
  /** Autre accès (« Entrée des artistes ») ; null : accès principal. */
  access: string | null;
  /** « yes », « no », « partial » ou un nombre de centimètres. Null tant que la réponse est attendue. */
  value: string | null;
  conditions: string | null;
  note: string | null;
  source: keyof typeof SOURCES;
  placeName: string;
}
export type Answer = Omit<VenueAnswer, 'content'> & { content: AnswerContent };

/** Durée de validité proposée pour une réponse qui vaut pour le lieu, et durée maximale (comme une donnée vérifiée). */
export const DEFAULT_VALID_DAYS = 180;
export const MAX_VALID_DAYS = 548;

export const loadAnswers = async (userId: string) => (await prisma.venueAnswer.findMany({ where: { userId }, orderBy: { createdAt: 'desc' } })) as unknown as Answer[];

export type AnswerStatus = 'asked' | 'valid' | 'expired' | 'other_day';
export function answerStatus(a: Answer, day: string, tz: string): AnswerStatus {
  if (a.state === 'ASKED') return 'asked';
  if (a.scope === 'OUTING') return a.outingDay === day ? 'valid' : 'other_day';
  return a.validUntil && a.validUntil < addLocalDays(fromLocalDateStr(day, tz), 1, tz) ? 'expired' : 'valid';
}
/** Réponses utilisables pour ce lieu, ce jour-là. */
export const usable = (answers: Answer[], placeKey: string, day: string, tz: string) => answers.filter((a) => a.placeKey === placeKey && answerStatus(a, day, tz) === 'valid');

const frDate = (d: string) => d.split('-').reverse().join('/');
export function describeAnswer(a: Answer) {
  const c = a.content;
  const v = TOPICS[c.topic].input === 'cm' ? `${c.value} cm` : c.value === 'yes' ? 'oui' : c.value === 'no' ? 'non' : 'en partie';
  return `Votre note : ${v}, obtenu ${SOURCES[c.source]}${a.answeredOn ? ` le ${frDate(a.answeredOn)}` : ''}${a.scope === 'OUTING' ? ', pour cette sortie seulement' : ''}`;
}

type Limits = Pick<Sensitive, 'minDoorWidthCm'> & { maxStepCm?: number | null };
function judge(a: Answer, limits: Limits): NeedCheck['result'] {
  const { topic, value } = a.content;
  if (TOPICS[topic].input === 'cm') {
    const cm = Number(value);
    if (value == null || !Number.isFinite(cm)) return 'unknown';
    if (topic === 'door_width') return cm >= (limits.minDoorWidthCm ?? 80) ? 'met' : 'unmet';
    return limits.maxStepCm == null ? 'unknown' : cm <= limits.maxStepCm ? 'met' : 'unmet';
  }
  return value === 'yes' ? 'met' : value === 'no' ? 'unmet' : 'unknown';
}

/** Réponses concordantes sur un besoin, pour un même accès ; « opposed » si elles se contredisent. */
function verdict(list: Answer[], limits: Limits): { result: NeedCheck['result'] | 'opposed' | 'partial'; from: Answer } | null {
  if (!list.length) return null;
  const results = new Set(list.map((a) => judge(a, limits)));
  // « En partie » laisse un doute, même à côté d'un « oui ». Seule une place PMR confirmée à son nom le lève.
  const partial = list.find((a) => a.content.value === 'partial');
  const booked = list.some((a) => a.content.topic === 'pmr_confirmed' && a.content.value === 'yes');
  if (partial && !booked && !results.has('unmet')) return { result: 'partial', from: partial };
  return { result: results.has('met') && results.has('unmet') ? 'opposed' : results.has('unmet') ? 'unmet' : results.has('met') ? 'met' : 'unknown', from: list.find((a) => judge(a, limits) === 'unmet') ?? list[0] };
}

const ACCESS_NEEDS = ['step_free_entrance', 'wide_door', 'max_step'];
const noteOf = (a: Answer) => ({ text: describeAnswer(a), conditions: a.content.conditions, access: a.content.access });

/** Besoins du lieu, complétés par les notes privées valables ce jour-là. */
export function withAnswers(needs: NeedCheck[], answers: Answer[], limits: Limits): NeedCheck[] {
  if (!answers.length) return needs;
  const about = (need: string, access: string | null) => answers.filter((a) => TOPICS[a.content.topic].need === need && a.content.access === access);
  const main = needs.map((n): NeedCheck => {
    // Une place PMR confirmée répond aussi à « y a-t-il un emplacement ? ».
    const v = verdict(about(n.need, null), limits);
    if (!v || v.result === 'unknown') return n;
    // Une réponse partielle ne confirme jamais un besoin, et n'efface pas un « non » connu.
    if (v.result === 'partial') return n.result === 'unmet' ? n : { ...n, result: 'unknown', reason: 'partial', note: noteOf(v.from) };
    if (v.result === 'opposed' || (n.result !== 'unknown' && n.result !== v.result)) return { ...n, result: 'unknown', reason: 'opposed', note: noteOf(v.from) };
    return { ...n, result: v.result, status: n.status ?? 'DECLARED', reason: null, note: noteOf(v.from) };
  });
  // Entrée secondaire : elle ne remplace l'entrée principale que si elle répond, seule, à tous les besoins d'accès.
  const wanted = main.filter((n) => ACCESS_NEEDS.includes(n.need));
  if (!wanted.length || wanted.every((n) => n.result === 'met')) return main;
  for (const access of new Set(answers.map((a) => a.content.access).filter((x): x is string => !!x))) {
    const checks = wanted.map((n) => ({ need: n.need, v: verdict(about(n.need, access), limits) }));
    // De plain-pied par cette porte : aucune hauteur de seuil à demander en plus.
    const flat = checks.some((c) => c.need === 'step_free_entrance' && c.v?.result === 'met');
    if (!checks.every((c) => c.v?.result === 'met' || (c.need === 'max_step' && flat && !c.v))) continue;
    const all = answers.filter((a) => a.content.access === access);
    const conditions = [...new Set(all.map((a) => a.content.conditions).filter(Boolean))].join(' ') || null;
    return main.map((n) => {
      const c = checks.find((x) => x.need === n.need);
      return c ? { ...n, result: 'met', status: 'DECLARED', reason: null, note: { ...noteOf(c.v?.from ?? all[0]), conditions, access } } : n;
    });
  }
  return main;
}
