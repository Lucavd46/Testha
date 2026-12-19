import { prisma } from '../../lib/prisma';
import { config } from '../../config';
import type { LlmMessage } from './providers/types';

/**
 * Filtre de confidentialité avant tout appel à un fournisseur d'IA externe (audit V2).
 *
 * Règles :
 *  1. aucun appel sans consentement explicite (Profile.aiExternalConsent, false par défaut) ;
 *  2. un message qui contient des données de santé n'est jamais envoyé : réponse locale ;
 *  3. les identifiants directs (e-mail, téléphone, n° de sécurité sociale, IBAN, adresse postale) sont masqués ;
 *  4. l'historique est limité (6 derniers messages, 4 000 caractères) et filtré selon les mêmes règles ;
 *  5. budget quotidien d'appels par utilisateur (AI_DAILY_CALLS_PER_USER), compté en base sans contenu.
 */

// Limites de mot Unicode : \b ne reconnaît pas les lettres accentuées (ex. « épilepsie »).
const HEALTH_RE =
  /(?<!\p{L})(traitements?|m[ée]dicaments?|m[ée]dic(al|ale|aux)|ordonnances?|posologie|doses?|diagnostic|pathologies?|maladies?|sympt[oô]mes?|crises?|douleurs?|th[ée]rapie|psychiatr\w*|psycholog\w*|d[ée]pression|anxi[ée]t[ée]|[ée]pilep\w*|scl[ée]rose|myopathie|parapl[ée]gi\w*|t[ée]trapl[ée]gi\w*|autis\w*|trisomie|diab[eè]te|cancer|chimio\w*|dialyse|insuline|sonde|escarres?|incontinence|hospitali\w*|mdph|aah|pch|taux d.incapacit[ée])(?!\p{L})/iu;

const PATTERNS: Array<[RegExp, string]> = [
  [/[\w.+-]+@[\w-]+\.[\w.-]+/g, '[e-mail masqué]'],
  [/\bFR\d{2}(?:\s?[\dA-Z]{4}){5}\s?[\dA-Z]{3}\b/gi, '[IBAN masqué]'],
  [/\b[12]\s?\d{2}\s?(?:0[1-9]|1[0-2])\s?(?:\d{2}|2[AB])\s?\d{3}\s?\d{3}(?:\s?\d{2})?\b/g, '[n° de sécurité sociale masqué]'],
  [/(?:\+33\s?|0)[1-9](?:[\s.-]?\d{2}){4}\b/g, '[téléphone masqué]'],
  [/\b\d{1,4}\s?(?:bis|ter)?,?\s(?:rue|avenue|av\.|boulevard|bd|place|all[ée]e|chemin|impasse|quai|route)\s[^,.\n]{2,60}/gi, '[adresse masquée]'],
];

export const containsHealthData = (text: string) => HEALTH_RE.test(text);

export function redact(text: string): string {
  return PATTERNS.reduce((t, [re, rep]) => t.replace(re, rep), text);
}

export const MAX_HISTORY_MESSAGES = 6;
export const MAX_HISTORY_CHARS = 4000;

/** Historique transmissible : sans message de santé, masqué, borné. */
export function filterHistory(history: LlmMessage[]): LlmMessage[] {
  const kept = history
    .filter((m) => !containsHealthData(m.content))
    .slice(-MAX_HISTORY_MESSAGES)
    .map((m) => ({ role: m.role, content: redact(m.content) }));
  let total = 0;
  const out: LlmMessage[] = [];
  for (let i = kept.length - 1; i >= 0; i--) {
    total += kept[i].content.length;
    if (total > MAX_HISTORY_CHARS) break;
    out.unshift(kept[i]);
  }
  // L'API attend un échange qui commence par l'utilisateur.
  while (out.length && out[0].role !== 'user') out.shift();
  return out;
}

export type ExternalDecision =
  | { allowed: true; message: string; history: LlmMessage[] }
  | { allowed: false; reason: 'no_consent' | 'health_data' | 'budget_exceeded' };

const today = () => {
  const d = new Date();
  return new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
};

/** Décide si un appel externe est permis, et réserve une unité de budget si oui. */
export async function prepareExternalCall(userId: string, consent: boolean, message: string, history: LlmMessage[]): Promise<ExternalDecision> {
  if (!consent) return { allowed: false, reason: 'no_consent' };
  if (containsHealthData(message)) return { allowed: false, reason: 'health_data' };
  const day = today();
  const usage = await prisma.aiUsage.upsert({
    where: { userId_day: { userId, day } },
    create: { userId, day, calls: 1 },
    update: { calls: { increment: 1 } },
  });
  if (usage.calls > config.AI_DAILY_CALLS_PER_USER) return { allowed: false, reason: 'budget_exceeded' };
  return { allowed: true, message: redact(message), history: filterHistory(history) };
}
