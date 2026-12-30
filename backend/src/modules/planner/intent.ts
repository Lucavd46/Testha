import { addLocalDays, atLocalTime, DEFAULT_TZ, fmtHm, localParts, localWeekday, startOfLocalDay, zoned } from '../../lib/tz';
import type { PlaceCategory } from '@prisma/client';

/**
 * Analyse d'une envie exprimée en français (« Je veux aller à un concert samedi soir avec mes amis »).
 * Moteur déterministe, local, sans service externe : il fonctionne hors ligne et reste testable.
 * Un fournisseur IA peut l'enrichir, mais n'est jamais nécessaire.
 */
export interface ParsedIntent {
  categories: PlaceCategory[];
  activityLabel: string;
  /** Jour visé, à minuit (heure locale) */
  date: Date;
  dateLabel: string;
  dateExplicit: boolean;
  /** Heure de début (HH:MM) */
  startTime: string;
  timeExplicit: boolean;
  durationMinutes: number;
  withOthers: boolean;
  companionsLabel: string | null;
  city: string | null;
  keywords: string[];
  /** Nuits sur place : la sortie finit le lendemain (ou plus tard) à 11 h. Absent pour une sortie dans la journée. */
  nights?: number;
  /** Heure limite de retour dite dans la demande (« rentré avant 00 h 30 »). Jamais confondue avec l'heure de début. */
  returnBy?: string;
  /** Plafond dit dans la demande, en centimes. */
  budgetCents?: number;
}
/** Heure de fin d'un séjour, le dernier jour. */
export const STAY_END = '11:00';

const strip = (s: string) =>
  s
    .toLowerCase()
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[’']/g, ' ');

interface Activity {
  match: RegExp;
  categories: PlaceCategory[];
  label: string;
  defaultTime: string;
  duration: number;
}

const ACTIVITIES: Activity[] = [
  // Avant « musée » : le lieu proposé n'est qu'un point de rendez-vous, à changer si besoin.
  { match: /\b((voyage|excursion|visite) .*\b(journee|aller[- ]retour|quelques heures|(pendant|durant) \d+ ?h(eures?)?)\b|journee sur place|excursion)/, categories: ['MUSEUM'], label: 'journée sur place', defaultTime: '10:00', duration: 420 },
  { match: /\bfestival/, categories: ['FESTIVAL', 'CONCERT_VENUE'], label: 'festival', defaultTime: '18:00', duration: 300 },
  { match: /\b(theatre|piece de theatre|humoriste|one[- ]man[- ]show|stand[- ]?up)\b/, categories: ['CONCERT_VENUE'], label: 'spectacle', defaultTime: '20:00', duration: 120 },
  { match: /\b(concert|live|spectacle|scene)/, categories: ['CONCERT_VENUE', 'FESTIVAL'], label: 'concert', defaultTime: '20:00', duration: 180 },
  { match: /\b(boite|club|danser|clubbing)/, categories: ['NIGHTCLUB'], label: 'soirée en club', defaultTime: '23:30', duration: 240 },
  { match: /\b(cinema|cine|film|seance)/, categories: ['CINEMA'], label: 'cinéma', defaultTime: '20:00', duration: 150 },
  { match: /\b(dejeuner|brunch)/, categories: ['RESTAURANT'], label: 'déjeuner', defaultTime: '12:30', duration: 105 },
  { match: /\b(restaurant|resto|diner|manger|repas)/, categories: ['RESTAURANT'], label: 'restaurant', defaultTime: '19:30', duration: 120 },
  { match: /\b(bar|verre|apero|cocktail|biere)/, categories: ['BAR'], label: 'bar', defaultTime: '19:00', duration: 150 },
  { match: /\b(musee|expo|exposition)/, categories: ['MUSEUM'], label: 'musée', defaultTime: '14:30', duration: 120 },
  { match: /\b(sport|piscine|match|stade|basket|foot|escalade)/, categories: ['SPORT'], label: 'activité sportive', defaultTime: '15:00', duration: 120 },
  { match: /\b(shopping|magasin|boutique|courses)/, categories: ['SHOP'], label: 'shopping', defaultTime: '15:00', duration: 120 },
  // « ce week-end » est une date, pas un séjour. La durée réelle vient du nombre de nuits (moteur).
  { match: /\b(hotel|sejour|voyage|nuit (a|sur place)|(un|en) week-?end|(?<!ce )week-?end a|\d+ nuits?)\b/, categories: ['HOTEL'], label: 'séjour', defaultTime: '15:00', duration: 180 },
  { match: /\b(soiree (etudiante|etudiants?|entre etudiants?|de la fac|bde)|gala etudiant)/, categories: ['BAR', 'NIGHTCLUB'], label: 'soirée étudiante', defaultTime: '21:00', duration: 240 },
  { match: /\b(sortie|soiree|sortir|moment)\b.*\b(entre|avec (mes|des)) (amis|amies|potes|copains|copines)\b/, categories: ['BAR', 'RESTAURANT'], label: 'sortie entre amis', defaultTime: '19:00', duration: 180 },
];

const WEEKDAYS = ['dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi'];
const MONTHS = ['janvier', 'fevrier', 'mars', 'avril', 'mai', 'juin', 'juillet', 'aout', 'septembre', 'octobre', 'novembre', 'decembre'];

const COUNT: Record<string, number> = { un: 1, une: 1, deux: 2, trois: 3, quatre: 4, cinq: 5, six: 6, sept: 7, huit: 8, neuf: 9, dix: 10, quinze: 15 };

const pad = (n: number) => String(n).padStart(2, '0');
function parseDate(t: string, now: Date, tz: string): { date: Date; explicit: boolean; weekday?: boolean } {
  // Jours calculés dans le fuseau de l'utilisateur (minuit local), pas celui du serveur.
  const today = startOfLocalDay(now, tz);
  const todayWd = localWeekday(today, tz);
  const add = (n: number) => addLocalDays(today, n, tz);
  if (/\bapres[- ]demain\b/.test(t)) return { date: add(2), explicit: true };
  if (/\bdemain\b/.test(t)) return { date: add(1), explicit: true };
  if (/\b(aujourd hui|ce soir|cet apres-midi|ce midi|ce matin|cette nuit)\b/.test(t)) return { date: today, explicit: true };
  // « dans 6 jours », « dans une semaine », « d'ici quinze jours » n'est pas une date : seulement « dans ».
  const within = t.match(/\bdans\s+(\d{1,3}|un|une|deux|trois|quatre|cinq|six|sept|huit|neuf|dix|quinze)\s+(jours?|semaines?)\b/);
  if (within) {
    const n = COUNT[within[1]] ?? Number(within[1]);
    // « huit jours » et « quinze jours » se disent pour une et deux semaines.
    const days = within[2].startsWith('semaine') ? n * 7 : within[1] === 'huit' ? 7 : within[1] === 'quinze' ? 14 : n;
    if (days <= 365) return { date: add(days), explicit: true };
  }
  // « le 24 décembre », « 24/12 »
  const dm = t.match(/\b(\d{1,2})\s+(janvier|fevrier|mars|avril|mai|juin|juillet|aout|septembre|octobre|novembre|decembre)\b/);
  const slash = t.match(/\b(\d{1,2})\/(\d{1,2})\b/);
  if (dm || slash) {
    const day = Number(dm ? dm[1] : slash![1]);
    const month = dm ? MONTHS.indexOf(dm[2]) : Number(slash![2]) - 1;
    if (day >= 1 && day <= 31 && month >= 0 && month <= 11) {
      const y = localParts(today, tz).year;
      let d = zoned(y, month + 1, day, 0, 0, tz);
      if (d < today) d = zoned(y + 1, month + 1, day, 0, 0, tz);
      return { date: d, explicit: true };
    }
  }
  for (let i = 0; i < 7; i++) {
    if (new RegExp(`\\b${WEEKDAYS[i]}\\b`).test(t)) {
      let delta = (i - todayWd + 7) % 7;
      if (/\bprochain\b/.test(t) && delta === 0) delta = 7;
      // « samedi en huit » : celui d'après.
      if (new RegExp(`\\b${WEEKDAYS[i]} en (huit|8)\\b`).test(t)) delta += 7;
      return { date: add(delta), explicit: true, weekday: true };
    }
  }
  // En dernier : « dimanche de ce week-end » reste un dimanche. « Un week-end à Lyon » vise aussi le samedi qui vient.
  if (/\bweek-?end\b/.test(t)) return { date: add((6 - todayWd + 7) % 7), explicit: true };
  return { date: today, explicit: false };
}

function parseTime(t: string, fallback: string): { time: string; explicit: boolean } {
  const m = t.match(/\b(?:a|vers|des)?\s*(\d{1,2})\s*(?:h|:(?=\d{2}\b))\s*(\d{2})?\b/);
  if (m) {
    // « 8 h du soir » : 20 h.
    const h = Number(m[1]) + (Number(m[1]) < 12 && Number(m[1]) > 4 && /\bdu soir\b/.test(t) ? 12 : 0);
    const min = Number(m[2] ?? 0);
    if (h <= 23 && min <= 59) return { time: `${pad(h)}:${pad(min)}`, explicit: true };
  }
  if (/\bminuit\b/.test(t)) return { time: '00:00', explicit: true };
  // « après-midi » contient « midi » : à reconnaître d'abord.
  if (/\bapres-midi\b/.test(t)) return { time: fallback >= '14:00' && fallback < '18:00' ? fallback : '15:00', explicit: true };
  if (/\bmidi\b/.test(t)) return { time: '12:30', explicit: true };
  if (/\bmatin(ee)?\b/.test(t)) return { time: '10:00', explicit: true };
  if (/\bnuit\b/.test(t) && !/\bnuit (a|sur place)\b/.test(t)) return { time: '23:00', explicit: true };
  if (/\bsoir(ee)?\b/.test(t) && fallback < '18:00') return { time: '19:30', explicit: true };
  return { time: fallback, explicit: false };
}

/** « dans 2 heures », « dans une demi-heure » : un délai depuis maintenant, jamais 02:00. */
function parseDelay(t: string): number | null {
  if (/\bdans une demi[- ]heure\b/.test(t)) return 30;
  const m = t.match(/\bdans (\d{1,3}|une?|deux|trois|quatre)\s*(h(?:eures?)?|min(?:utes?)?)\b(?:\s*(\d{2}|et demie)\b)?/);
  if (!m) return null;
  const n = COUNT[m[1]] ?? Number(m[1]);
  const minutes = m[2][0] === 'h' ? n * 60 + (m[3] === 'et demie' ? 30 : Number(m[3] ?? 0)) : n;
  return minutes > 0 && minutes <= 24 * 60 ? minutes : null;
}

/** « pendant 3 h », « j'ai 2 heures », « 2 nuits » : une durée, jamais une heure de début. */
function parseDuration(t: string): { rest: string; minutes: number | null; nights: number | null } {
  const nights = t.match(/\b(\d{1,2}) nuits?\b/);
  const d = t.match(/\b(?:(?:pendant|durant|j.?ai|il me reste|d.?ici)\s+(\d{1,2}|une|deux|trois|quatre)|pour\s+([1-4]))\s*h(?:eures?)?\s*(\d{2})?\b/);
  const minutes = d ? (COUNT[d[1]] ?? Number(d[1] ?? d[2])) * 60 + Number(d[3] ?? 0) : null;
  return {
    rest: d ? t.replace(d[0], ' ') : t,
    minutes: minutes && minutes <= 16 * 60 ? minutes : null,
    nights: nights ? Math.min(14, Math.max(1, Number(nights[1]))) : null,
  };
}

const HOME = String.raw`(?:(?:re)?rentre(?:r|e|es|s)?|(?<!aller[- ])retour|(?:de|du) retour|chez (?:moi|nous)|a la maison)`;
const RETURN_BY = new RegExp(
  String.raw`(?:\b(?:et |je (?:dois|veux) |il faut )*(?:etre )?)\b${HOME}(?: (?:chez (?:moi|nous)|a la maison))?(?: (?:au plus tard|maximum|max|imperativement))*,? (?:avant|pour|a|vers|d ici)(?: (?:au plus tard|maximum|max))? ` +
    String.raw`(?:(minuit(?: et demie?)?)|(une|deux|trois) heures? du mat(?:in)?|(\d{1,2}) ?(?:h(?:eures?)?|:(?=\d{2}\b)) ?(\d{2})?(?: (du soir|du matin))?)(?![a-z0-9])`,
);
const AMOUNT = String.raw`(\d{1,4})(?:[.,](\d{1,2}))?`;
const BUDGET = [
  new RegExp(String.raw`\bbudget(?: max(?:imum)?)?(?: de| d environ| :|:)? ?${AMOUNT}(?: ?(?:€|euros?|eur\b|balles))?(?! ?h)`),
  new RegExp(String.raw`\b(?:max(?:imum)?|moins de|pas plus de|au plus) ${AMOUNT} ?(?:€|euros?|eur\b|balles)`),
  new RegExp(String.raw`(?<![\d.,])${AMOUNT} ?(?:€|euros?|balles) (?:max(?:imum)?|de budget|au plus)\b`),
];

/** Heure de retour et budget : lus puis retirés du texte, pour que « rentré avant 00 h 30 » ne devienne pas l'heure du concert. */
export function parseConstraints(t: string): { rest: string; returnBy: string | null; budgetCents: number | null } {
  let rest = t;
  let returnBy: string | null = null;
  const r = rest.match(RETURN_BY);
  if (r) {
    if (r[1]) returnBy = r[1] === 'minuit' ? '00:00' : '00:30';
    else if (r[2]) returnBy = `0${COUNT[r[2]]}:00`;
    else {
      const h = Number(r[3]) + (r[5] === 'du soir' && Number(r[3]) < 12 ? 12 : 0);
      const min = Number(r[4] ?? 0);
      if ((h <= 23 || (h === 24 && min === 0)) && min <= 59) returnBy = `${pad(h % 24)}:${pad(min)}`;
    }
    if (returnBy) rest = rest.replace(r[0], ' ');
  }
  let budgetCents: number | null = null;
  for (const re of BUDGET) {
    const m = rest.match(re);
    const c = m ? Number(m[1]) * 100 + Number((m[2] ?? '0').padEnd(2, '0')) : 0;
    if (!m || c <= 0 || c > 200_000) continue;
    budgetCents = c;
    rest = rest.replace(m[0], ' ');
    break;
  }
  return { rest, returnBy, budgetCents };
}

const FRIENDS = /\b(\d{1,2}|deux|trois|quatre|cinq|six|sept|huit|neuf|dix) (?:de mes |autres )?(amis|amies|potes|copains|copines|personnes)\b/;
function parseCompanions(t: string): { withOthers: boolean; label: string | null } {
  const some = t.match(FRIENDS);
  if (some) return { withOthers: true, label: `avec ${COUNT[some[1]] ?? Number(some[1])} ${some[2]}` };
  const one = t.match(/\bavec (un|une) (ami|amie|pote|copain|copine)\b/);
  if (one) return { withOthers: true, label: `avec ${one[1]} ${one[2]}` };
  if (/\b(mes amis|mes amies|des amis|des potes|mes potes|entre amis|copains|copines)\b/.test(t)) return { withOthers: true, label: 'avec vos amis' };
  if (/\b(en famille|ma famille|mes parents)\b/.test(t)) return { withOthers: true, label: 'en famille' };
  if (/\b(mon copain|ma copine|mon mec|ma meuf|mon partenaire|ma partenaire|mon cheri|ma cherie)\b/.test(t)) return { withOthers: true, label: 'à deux' };
  const avec = t.match(/\bavec ([a-z][a-z-]+)/);
  if (avec && !['moi', 'mon', 'ma', 'mes'].includes(avec[1])) return { withOthers: true, label: `avec ${avec[1][0].toUpperCase()}${avec[1].slice(1)}` };
  if (/\b(seul|seule)\b/.test(t)) return { withOthers: false, label: 'seul·e' };
  return { withOthers: false, label: null };
}

export function parseIntent(text: string, now: Date, knownCities: string[] = [], tz: string = DEFAULT_TZ): ParsedIntent {
  const { rest: t, returnBy, budgetCents } = parseConstraints(strip(text));
  const activity = ACTIVITIES.find((a) => a.match.test(t));
  const parsedDate = parseDate(t, now, tz);
  const { explicit: dateExplicit } = parsedDate;
  let { date } = parsedDate;
  const length = parseDuration(t);
  const soon = parseDelay(length.rest);
  const at = soon == null ? null : new Date(now.getTime() + soon * 60_000);
  const { time, explicit: timeExplicit } = at ? { time: fmtHm(at, tz), explicit: true } : parseTime(length.rest, activity?.defaultTime ?? '19:00');
  // « dans 2 heures », dit à 23 h, tombe le lendemain.
  if (at && !dateExplicit) date = startOfLocalDay(at, tz);
  const nights = activity?.categories[0] === 'HOTEL' ? (length.nights ?? 1) : undefined;
  // « samedi soir » dit un samedi à 23 h : ce samedi-là est passé, on vise le suivant (jamais un plan dans le passé).
  if (parsedDate.weekday && date.getTime() === startOfLocalDay(now, tz).getTime()) {
    if (atLocalTime(date, time, tz) <= now) date = addLocalDays(date, 7, tz);
  }
  // « samedi soir à minuit » : la nuit de samedi à dimanche, donc le lendemain au calendrier.
  const eveningOf = time < '05:00' && dateExplicit && /\b(minuit|soir|soiree|nuit)\b/.test(t) ? date : null;
  if (eveningOf) date = addLocalDays(date, 1, tz);
  const comp = parseCompanions(t);
  const city = knownCities.find((c) => new RegExp(`\\b${strip(c)}\\b`).test(t)) ?? null;
  const keywords = t
    .split(/[^a-z0-9-]+/)
    .filter((w) => w.length > 3 && !['veux', 'aller', 'avec', 'samedi', 'soir', 'pour', 'faire', 'envie', 'voudrais'].includes(w));

  const dp = localParts(date, tz);
  const np = localParts(now, tz);
  const dayDiff = Math.round((Date.UTC(dp.year, dp.month - 1, dp.day) - Date.UTC(np.year, np.month - 1, np.day)) / 86400_000);
  const dayLabel = (d: typeof dp) => `${WEEKDAYS[d.weekday]} ${d.day} ${MONTHS[d.month - 1].replace('fevrier', 'février').replace('aout', 'août').replace('decembre', 'décembre')}`;
  const dateLabel = eveningOf
    ? `nuit du ${dayLabel(localParts(eveningOf, tz))} au ${dayLabel(dp)}`
    : dayDiff === 0 ? "aujourd'hui" : dayDiff === 1 ? 'demain' : dayLabel(dp);

  return {
    categories: activity?.categories ?? [],
    activityLabel: activity?.label ?? 'sortie',
    date: startOfLocalDay(date, tz),
    dateLabel,
    dateExplicit,
    startTime: time,
    timeExplicit,
    durationMinutes: length.minutes ?? activity?.duration ?? 150,
    withOthers: comp.withOthers,
    companionsLabel: comp.label,
    city,
    keywords,
    ...(nights ? { nights } : {}),
    ...(returnBy ? { returnBy } : {}),
    ...(budgetCents ? { budgetCents } : {}),
  };
}
