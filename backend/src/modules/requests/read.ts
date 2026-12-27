import { createHash } from 'node:crypto';

/**
 * Lecture locale d'une réponse collée par la personne. Le texte est une donnée NON FIABLE : il est seulement comparé
 * à des tournures connues, jamais exécuté ni confié à une IA. Ce qui en sort est une proposition, avec le passage
 * exact ; rien n'est enregistré sans validation. Dans le doute, on propose moins.
 */
export type SegmentState = 'draft' | 'sent' | 'waiting' | 'confirmed' | 'refused' | 'cancelled';
export interface Subject { id: string | null; key: string; label: string }
export interface Proposal { key: string | null; segmentId: string | null; label: string | null; state: Exclude<SegmentState, 'draft' | 'sent'> | null; detail: string | null; quote: string; start: number; preselect: boolean; why: string | null }

/** Même message collé deux fois, avec d'autres espaces ou retours à la ligne : une seule réponse. */
export const fingerprint = (t: string) => createHash('sha256').update(t.normalize('NFKC').replace(/\s+/g, ' ').trim().toLowerCase()).digest('hex');

const W = '(?<!\\p{L})', E = '(?!\\p{L})';
const re = (s: string) => new RegExp(`${W}(?:${s})${E}`, 'iu');
const SUBJECTS: Record<string, RegExp> = {
  ticket: re('e-?billets?|billets?|tickets?'),
  seat: re('(?:places?|emplacements?|espaces?)\\s+(?:pmr|ufr|fauteuils?|adaptée?s?|handicapée?s?|pour (?:un |votre )?fauteuil)'),
  companion: re('accompagnat(?:eur|rice|eurs|rices)|accompagnante?s?'),
  meeting: re('rendez-vous|rdv|présentez-vous|vous présenter'),
  out: re("aller(?!\\s+(?:au|aux|à|en|vers|chez|chercher|sur|voir))"),
  back: new RegExp(`(?<!(?:^|\\P{L})(?:en|sans|un|notre|merci de votre|merci pour votre|attente de votre)\\s)${W}retour${E}(?!\\s+de (?:votre|notre) part)`, 'iu'),
  booking: re('réservations?|nuitées?|nuits?'),
  room: re('chambres?'),
};

const NEGATED = /(?<!\p{L})(?:pas|non|jamais|ni)\s+(?:(?:encore|été|être|pu|définitivement|totalement)\s+)*(?:confirm|valid|accept|réserv|garanti|attribu)/iu;
const WAITING = /liste d'attente|en attente(?! de votre)|à confirmer|sous réserve|(?:sera|seront|serez|être)\s+(?:\p{L}+\s+)?(?:confirm|valid|recontact)|confirmerons|reviendrons vers|en cours (?:de |d')(?:traitement|étude|examen|validation)|(?:à titre )?provisoire/iu;
const UNDONE = /(?<!\p{L})(?:pas|non)\s+(?:été\s+)?(?:refus|annul)/iu;
const CANCELLED = /(?:(?:est|sont|été|avons|êtes)\s+(?:\p{L}+\s+)?annulée?s?|^\P{L}*(?:\p{L}+\s+){1,3}annulée?s?)(?!\p{L})/iu;
const REFUSED = /(?<!\p{L})(?:refusée?s?|refus|impossible|indisponibles?|complets?|complètes?)(?!\p{L})|ne (?:pouvons|pourrons|sommes|sera|seront|pourra|pourront) (?:donc )?pas|n'avons (?:plus|pas) (?:de|d'|pu)|plus (?:de|d'|aucune?) (?:place|disponibilité|emplacement)|pas (?:possible|disponibles?)/iu;
const RECEIVED = /réception|(?<!\p{L})reçue?s?(?!\p{L})|pris(?:e|es)? en compte|enregistrée?s?(?!\p{L})/iu;
const CONFIRMED = /(?<!\p{L})(?:(?:confirm|valid|accept|accord|attribu)(?:é|ée|és|ées)|réserv(?:é|ée|és|ées)(?!\s+(?:aux?|à)(?!\p{L}))|confirmons|validons)(?!\p{L})/iu;
const PLURAL = /(?:és|ées)(?!\p{L})/iu;
const CONDITION = /(?<!\p{L})(?:si|dès que|lorsque|une fois|à condition|avant d'être)(?!\p{L})/iu;
/** Consigne adressée au lecteur ou à un logiciel : jamais une réponse du service. */
const ORDER = /(?<!\p{L})(?:ignore[zr]?|oublie[zr]?|marque[zr]?|considère|considére[zr]|enregistre[zr]?|note[zr]|mets|mettez|valide[zr]?|coche[zr]?|instructions?|prompt|système|assistant ia|(?:l'|une? )ia)(?!\p{L})/iu;

function stateOf(s: string): Proposal['state'] | 'received' | null {
  if (/\?\s*$/.test(s) || ORDER.test(s) || UNDONE.test(s)) return null;
  if (NEGATED.test(s) || WAITING.test(s)) return 'waiting';
  if (CANCELLED.test(s)) return 'cancelled';
  if (REFUSED.test(s) && !/dossier (?:est )?complet/iu.test(s)) return 'refused';
  if (RECEIVED.test(s)) return 'received';
  if (CONFIRMED.test(s)) return CONDITION.test(s) ? 'waiting' : 'confirmed';
  return null;
}

interface Bit { s: string; start: number }
function cut(b: Bit, by: RegExp): Bit[] {
  const out: Bit[] = [];
  let at = 0;
  for (const m of b.s.matchAll(by)) {
    out.push({ s: b.s.slice(at, m.index), start: b.start + at });
    at = m.index + m[0].length;
  }
  out.push({ s: b.s.slice(at), start: b.start + at });
  return out.filter((x) => /\p{L}/u.test(x.s));
}

/** Partie citée d'un ancien message : masquée sans changer les positions. */
function withoutQuoted(t: string) {
  const mask = (s: string) => s.replace(/[^\n]/g, ' ');
  const cutAt = t.search(/^[ \t]*(?:Le .{4,120} a écrit ?:|-{2,} ?(?:Message d['’]origine|Message transféré|Original Message).*|_{10,})[ \t]*$/imu);
  const live = cutAt > 0 ? t.slice(0, cutAt) + mask(t.slice(cutAt)) : t;
  return live.replace(/^[ \t]*>.*$/gmu, mask);
}

const MONTHS = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
const iso = (y: number, m: number, d: number) => {
  const x = new Date(Date.UTC(y, m - 1, d));
  return x.getUTCMonth() === m - 1 && x.getUTCDate() === d ? x.toISOString().slice(0, 10) : null;
};
/** Dates françaises, jour d'abord. Sans année : celle de la demande. */
export function datesIn(t: string, year: number) {
  const out: { day: string; until: boolean; quote: string }[] = [];
  const all = new RegExp(`(jusqu'au |valable jusqu'au |avant le |d'ici (?:le |au ))?(?:(?:lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche) )?(?<!\\d)(?:(\\d{1,2})(?:er)? (${MONTHS.join('|')})(?: (20\\d\\d))?|(\\d{1,2})[/.](\\d{1,2})[/.](20\\d\\d))(?!\\d)`, 'giu');
  for (const m of t.matchAll(all)) {
    const day = m[2] ? iso(Number(m[4] ?? year), MONTHS.indexOf(m[3].toLowerCase()) + 1, Number(m[2])) : iso(Number(m[7]), Number(m[6]), Number(m[5]));
    if (day) out.push({ day, until: !!m[1], quote: m[0].trim() });
  }
  return out;
}

const TIME = /(?<!\d)([01]?\d|2[0-3])\s?(?:h|:)\s?([0-5]\d)?(?!\d)/iu;

export function read(raw: string, subjects: Subject[], days: (string | null)[]) {
  const t = withoutQuoted(raw.replace(/[’ʼ]/g, "'").replace(/\u00a0|\u202f/g, ' '));
  const own = subjects.filter((s) => !SUBJECTS[s.key]);
  const subjectsIn = (s: string): Subject[] => {
    const known = Object.entries(SUBJECTS).filter(([, r]) => r.test(s)).map(([key]) => subjects.find((x) => x.key === key) ?? { id: null, key, label: '' });
    if (/(?<!\p{L})aller[- ]retour(?!\p{L})/iu.test(s)) for (const key of ['out', 'back']) if (!known.some((k) => k.key === key)) known.push(subjects.find((x) => x.key === key) ?? { id: null, key, label: '' });
    // Une chambre « réservée » ou une « réservation de billet » ne désigne pas deux choses.
    const named = known.filter((k) => k.key !== 'booking' || known.length === 1);
    return [...named, ...own.filter((o) => s.toLowerCase().includes(o.label.toLowerCase()))];
  };
  const found: Proposal[] = [];
  let received: string | null = null;
  const sentences = cut({ s: t, start: 0 }, /(?<=[.!?])\s+|;|\n(?!\p{Ll})/gu);
  for (const line of sentences) {
    if (ORDER.test(line.s)) continue;
    let bits = cut(line, /,(?!\d)|(?<!\p{L})(?:mais|tandis que|alors que|en revanche|par contre)(?!\p{L})/giu);
    // « aller confirmé et retour refusé » : deux faits. « aller et retour confirmés » : un seul.
    bits = bits.flatMap((b) => {
      const parts = cut(b, /(?<!\p{L})et(?!\p{L})/giu);
      return parts.length > 1 && parts.every((x) => stateOf(x.s) && subjectsIn(x.s).length) ? parts : [b];
    });
    let pending: { subject: Subject; start: number }[] = [];
    let last: Proposal[] = [];
    for (const b of bits) {
      const subs = subjectsIn(b.s), state = stateOf(b.s);
      const end = b.start + b.s.length;
      const quote = (from: number) => raw.slice(from, end).trim();
      if (state === 'received') { received ??= quote(b.start); pending = []; continue; }
      if (!state) {
        const meeting = subs.find((x) => x.key === 'meeting');
        const time = meeting && TIME.exec(b.s);
        if (meeting && time) found.push({ key: 'meeting', segmentId: meeting.id, label: meeting.label, state: null, detail: quote(b.start), quote: quote(b.start), start: b.start, preselect: true, why: null });
        else pending.push(...subs.map((subject) => ({ subject, start: b.start })));
        continue;
      }
      if (!subs.length && !pending.length && last.length) {
        // « …est confirmé, sous réserve de… » : la réserve porte sur ce qui précède.
        if (state === 'waiting') for (const p of last) { p.state = 'waiting'; p.quote = quote(p.start); }
        continue;
      }
      const carried = !subs.length || PLURAL.test(b.s) ? pending : [];
      const targets = [...carried, ...subs.map((subject) => ({ subject, start: carried[0]?.start ?? b.start }))];
      pending = [];
      last = (targets.length ? targets : [{ subject: null, start: b.start }]).map(({ subject, start }) => {
        const time = subject?.key === 'meeting' && TIME.test(b.s);
        return { key: subject?.key ?? null, segmentId: subject?.id ?? null, label: subject?.label || null, state, detail: time ? quote(start) : null, quote: quote(start), start, preselect: true, why: null } satisfies Proposal;
      });
      found.push(...last);
    }
  }

  const year = Number((days.find(Boolean) ?? new Date().toISOString()).slice(0, 4));
  const dates = datesIn(t, year);
  const spoken = dates.filter((d) => !d.until);
  const other = days.some(Boolean) && spoken.length && !spoken.some((d) => days.includes(d.day)) ? spoken[0] : null;
  const seen = new Set<string>();
  const proposals = found.filter((p) => {
    const k = `${p.key}|${p.segmentId}|${p.state}|${p.detail ?? ''}`;
    return !seen.has(k) && seen.add(k);
  });
  for (const p of proposals) {
    const rival = p.state && proposals.some((x) => x !== p && x.state && x.key === p.key && x.segmentId === p.segmentId && x.state !== p.state);
    if (!p.key) p.why = 'Le message ne dit pas clairement de quoi il parle. Choisissez.';
    else if (rival) p.why = 'Le message dit deux choses différentes sur ce point.';
    else if (other) p.why = `Le message parle du ${other.quote.replace(/^(?:le )/i, '')} : ce n’est pas la date de votre demande.`;
    else if (!p.segmentId) p.why = 'Ce point n’est pas encore dans votre suivi. Il y sera ajouté.';
    p.preselect = p.why === null;
  }
  const ref = [...t.matchAll(/(?<!\p{L})(?:références?|réf\.?|dossier|pnr|n°|numéro(?: de \p{L}+)?)\s*(?:n°\s*)?(?:est\s*|:\s*)?([A-Z0-9][A-Z0-9-]{3,19})(?![\p{L}\d])/giu)].map((m) => m[1]).find((x) => /\d/.test(x) && x === x.toUpperCase() && !/^0\d{9}$/.test(x)) ?? null;
  return { proposals, received, ref, expiresOn: dates.find((d) => d.until)?.day ?? null, otherDate: other?.day ?? null };
}
