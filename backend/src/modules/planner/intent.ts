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
}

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
  { match: /\bfestival/, categories: ['FESTIVAL', 'CONCERT_VENUE'], label: 'festival', defaultTime: '18:00', duration: 300 },
  { match: /\b(concert|live|spectacle|scene)/, categories: ['CONCERT_VENUE', 'FESTIVAL'], label: 'concert', defaultTime: '20:00', duration: 180 },
  { match: /\b(boite|club|danser|clubbing)/, categories: ['NIGHTCLUB'], label: 'soirée en club', defaultTime: '23:30', duration: 240 },
  { match: /\b(cinema|cine|film|seance)/, categories: ['CINEMA'], label: 'cinéma', defaultTime: '20:00', duration: 150 },
  { match: /\b(dejeuner|brunch)/, categories: ['RESTAURANT'], label: 'déjeuner', defaultTime: '12:30', duration: 105 },
  { match: /\b(restaurant|resto|diner|manger|repas)/, categories: ['RESTAURANT'], label: 'restaurant', defaultTime: '19:30', duration: 120 },
  { match: /\b(bar|verre|apero|cocktail|biere)/, categories: ['BAR'], label: 'bar', defaultTime: '19:00', duration: 150 },
  { match: /\b(musee|expo|exposition)/, categories: ['MUSEUM'], label: 'musée', defaultTime: '14:30', duration: 120 },
  { match: /\b(sport|piscine|match|stade|basket|foot|escalade)/, categories: ['SPORT'], label: 'activité sportive', defaultTime: '15:00', duration: 120 },
  { match: /\b(shopping|magasin|boutique|courses)/, categories: ['SHOP'], label: 'shopping', defaultTime: '15:00', duration: 120 },
  { match: /\b(hotel|week-?end|weekend|nuit a|sejour)/, categories: ['HOTEL'], label: 'séjour', defaultTime: '15:00', duration: 180 },
];

const WEEKDAYS = ['dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi'];
const MONTHS = ['janvier', 'fevrier', 'mars', 'avril', 'mai', 'juin', 'juillet', 'aout', 'septembre', 'octobre', 'novembre', 'decembre'];

const pad = (n: number) => String(n).padStart(2, '0');
const startOfDay = (d: Date) => {
  const x = new Date(d);
  x.setHours(0, 0, 0, 0);
  return x;
};

function parseDate(t: string, now: Date): { date: Date; explicit: boolean } {
  const today = startOfDay(now);
  const add = (n: number) => {
    const d = new Date(today);
    d.setDate(d.getDate() + n);
    return d;
  };
  if (/\bapres[- ]demain\b/.test(t)) return { date: add(2), explicit: true };
  if (/\bdemain\b/.test(t)) return { date: add(1), explicit: true };
  if (/\b(aujourd hui|ce soir|cet apres-midi|ce midi|ce matin|cette nuit)\b/.test(t)) return { date: today, explicit: true };
  if (/\bce week-?end\b/.test(t)) {
    const delta = (6 - today.getDay() + 7) % 7;
    return { date: add(delta), explicit: true };
  }
  // « le 24 décembre », « 24/12 »
  const dm = t.match(/\b(\d{1,2})\s+(janvier|fevrier|mars|avril|mai|juin|juillet|aout|septembre|octobre|novembre|decembre)\b/);
  const slash = t.match(/\b(\d{1,2})\/(\d{1,2})\b/);
  if (dm || slash) {
    const day = Number(dm ? dm[1] : slash![1]);
    const month = dm ? MONTHS.indexOf(dm[2]) : Number(slash![2]) - 1;
    if (day >= 1 && day <= 31 && month >= 0 && month <= 11) {
      let d = new Date(today.getFullYear(), month, day);
      if (d < today) d = new Date(today.getFullYear() + 1, month, day);
      return { date: d, explicit: true };
    }
  }
  for (let i = 0; i < 7; i++) {
    if (new RegExp(`\\b${WEEKDAYS[i]}\\b`).test(t)) {
      let delta = (i - today.getDay() + 7) % 7;
      if (/\bprochain\b/.test(t) && delta === 0) delta = 7;
      return { date: add(delta), explicit: true };
    }
  }
  return { date: today, explicit: false };
}

function parseTime(t: string, fallback: string): { time: string; explicit: boolean } {
  const m = t.match(/\b(?:a|vers|des)?\s*(\d{1,2})\s*h\s*(\d{2})?\b/);
  if (m) {
    const h = Number(m[1]);
    const min = Number(m[2] ?? 0);
    if (h <= 23 && min <= 59) return { time: `${pad(h)}:${pad(min)}`, explicit: true };
  }
  if (/\bmidi\b/.test(t)) return { time: '12:30', explicit: true };
  if (/\bmatin(ee)?\b/.test(t)) return { time: '10:00', explicit: true };
  if (/\bapres-midi\b/.test(t)) return { time: '15:00', explicit: true };
  if (/\bnuit\b/.test(t) && !/\bnuit a\b/.test(t)) return { time: '23:00', explicit: true };
  if (/\bsoir(ee)?\b/.test(t) && fallback < '18:00') return { time: '19:30', explicit: true };
  return { time: fallback, explicit: false };
}

function parseCompanions(t: string): { withOthers: boolean; label: string | null } {
  if (/\b(mes amis|mes amies|des amis|des potes|mes potes|entre amis|copains|copines)\b/.test(t)) return { withOthers: true, label: 'avec vos amis' };
  if (/\ben famille|ma famille|mes parents\b/.test(t)) return { withOthers: true, label: 'en famille' };
  if (/\b(mon copain|ma copine|mon mec|ma meuf|mon partenaire|ma partenaire|mon chéri|ma cherie)\b/.test(t)) return { withOthers: true, label: 'à deux' };
  const avec = t.match(/\bavec ([a-z][a-z-]+)/);
  if (avec && !['moi', 'mon', 'ma', 'mes'].includes(avec[1])) return { withOthers: true, label: `avec ${avec[1][0].toUpperCase()}${avec[1].slice(1)}` };
  if (/\b(seul|seule)\b/.test(t)) return { withOthers: false, label: 'seul·e' };
  return { withOthers: false, label: null };
}

export function parseIntent(text: string, now: Date, knownCities: string[] = []): ParsedIntent {
  const t = strip(text);
  const activity = ACTIVITIES.find((a) => a.match.test(t));
  const { date, explicit: dateExplicit } = parseDate(t, now);
  const { time, explicit: timeExplicit } = parseTime(t, activity?.defaultTime ?? '19:00');
  const comp = parseCompanions(t);
  const city = knownCities.find((c) => new RegExp(`\\b${strip(c)}\\b`).test(t)) ?? null;
  const keywords = t
    .split(/[^a-z0-9-]+/)
    .filter((w) => w.length > 3 && !['veux', 'aller', 'avec', 'samedi', 'soir', 'pour', 'faire', 'envie', 'voudrais'].includes(w));

  const dayDiff = Math.round((startOfDay(date).getTime() - startOfDay(now).getTime()) / 86400_000);
  const dateLabel =
    dayDiff === 0 ? "aujourd'hui" : dayDiff === 1 ? 'demain' : `${WEEKDAYS[date.getDay()]} ${date.getDate()} ${MONTHS[date.getMonth()].replace('fevrier', 'février').replace('aout', 'août').replace('decembre', 'décembre')}`;

  return {
    categories: activity?.categories ?? [],
    activityLabel: activity?.label ?? 'sortie',
    date: startOfDay(date),
    dateLabel,
    dateExplicit,
    startTime: time,
    timeExplicit,
    durationMinutes: activity?.duration ?? 150,
    withOthers: comp.withOthers,
    companionsLabel: comp.label,
    city,
    keywords,
  };
}
