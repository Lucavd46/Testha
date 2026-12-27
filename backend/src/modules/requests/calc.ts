import type { SegmentState } from './read';

export const KINDS = ['concert', 'train', 'transport', 'lodging', 'other'] as const;
export type Kind = (typeof KINDS)[number];
export const KIND_TEXT: Record<Kind, string> = { concert: 'Concert ou spectacle', train: 'Train', transport: 'Transport adapté', lodging: 'Hébergement', other: 'Autre demande' };
/** Ce qui se suit séparément : un billet n'est pas une place PMR, un aller n'est pas un retour. */
export const SEGMENTS: Record<string, { label: string; ask: string }> = {
  ticket: { label: 'Billet', ask: 'le billet' },
  seat: { label: 'Place PMR', ask: 'une place PMR' },
  companion: { label: 'Accompagnateur', ask: 'la place de la personne qui m’accompagne' },
  out: { label: 'Aller', ask: 'l’aller' },
  back: { label: 'Retour', ask: 'le retour' },
  booking: { label: 'Réservation', ask: 'la réservation' },
  room: { label: 'Chambre adaptée', ask: 'une chambre adaptée' },
  meeting: { label: 'Rendez-vous', ask: 'l’heure et le lieu du rendez-vous' },
  request: { label: 'Demande', ask: 'ma demande' },
};
export const DEFAULTS: Record<Kind, string[]> = {
  concert: ['ticket', 'seat', 'companion', 'meeting'], train: ['ticket', 'out', 'back', 'meeting'], transport: ['out', 'back', 'meeting'], lodging: ['booking', 'room', 'meeting'], other: ['request'],
};
/** Sans le premier, le second ne tient plus. L'aller et le retour restent indépendants. */
const NEEDS: Record<string, string[]> = { seat: ['ticket'], companion: ['ticket', 'seat'], out: ['ticket'], back: ['ticket'], room: ['booking'], meeting: ['ticket', 'booking', 'out', 'seat'] };

export interface Segment {
  id: string;
  key: string;
  label: string;
  state: SegmentState;
  /** Jour de la réponse ou de l'envoi déclaré. */
  on: string | null;
  expiresOn: string | null;
  detail: string | null;
  /** Passage d'une réponse gardée ; null : noté par la personne. */
  proof: { replyId: string; quote: string } | null;
  /** La personne doit relire ce point : la date a bougé ou le justificatif est parti. */
  recheck: { why: 'date' | 'proof'; from: string | null } | null;
}
export interface Reply { id: string; hash: string; text: string; source: 'email' | 'sms' | 'web' | 'phone' | 'other'; on: string }
export interface Content {
  kind: Kind;
  provider: string | null;
  channel: { type: 'phone' | 'email' | 'web'; value: string } | null;
  ref: string | null;
  date: string | null;
  backDate: string | null;
  segments: Segment[];
  replies: Reply[];
  log: { at: string; text: string }[];
}
export type Effective = SegmentState | 'expired' | 'check';
export type Overall = 'draft' | 'sent' | 'partial' | 'confirmed' | 'refused' | 'cancelled' | 'expired' | 'check';

const DEAD = new Set<Effective>(['refused', 'cancelled', 'expired', 'check']);
export function board(c: Content, today: string, dayText: (d: string) => string) {
  const done = new Map<string, { state: Effective; why: string | null }>();
  const at = (s: Segment): { state: Effective; why: string | null } => {
    const known = done.get(s.id);
    if (known) return known;
    const settle = (state: Effective, why: string | null) => { const v = { state, why }; done.set(s.id, v); return v; };
    if (s.state === 'cancelled' || s.state === 'refused') return settle(s.state, null);
    if (s.recheck) return settle('check', s.recheck.why === 'proof' ? 'Le justificatif a été retiré. Est-ce toujours confirmé ?' : `La date a changé${s.recheck.from ? ` (avant : ${dayText(s.recheck.from)})` : ''}. ${s.state === 'sent' ? 'La demande envoyée vaut-elle encore ?' : 'La réponse vaut-elle encore ?'}`);
    if (s.state !== 'confirmed') return settle(s.state, null);
    if (s.expiresOn && s.expiresOn < today) return settle('expired', `Valable jusqu’au ${dayText(s.expiresOn)}.`);
    // Une demande seulement envoyée n'appuyait rien : la relire ne fait pas tomber ce qui est déjà confirmé.
    const broken = (NEEDS[s.key] ?? []).flatMap((k) => c.segments.filter((x) => x.key === k)).find((x) => DEAD.has(at(x).state) && !(x.recheck && x.state === 'sent'));
    return broken ? settle('check', `Dépend de « ${broken.label} », qui ne tient plus.`) : settle('confirmed', null);
  };
  const segments = c.segments.map((s) => ({ ...s, stored: s.state, ...at(s) }));
  const is = (...x: Effective[]) => segments.filter((s) => x.includes(s.state));
  const live = segments.filter((s) => s.state !== 'cancelled');
  const overall: Overall = !live.length ? 'cancelled'
    : is('check').length ? 'check'
    : is('expired').length ? 'expired'
    : live.every((s) => s.state === 'confirmed') ? 'confirmed'
    : live.every((s) => s.state === 'refused') ? 'refused'
    : is('confirmed', 'waiting', 'refused').length ? 'partial'
    : is('sent').length ? 'sent' : 'draft';
  const last = [c.date, c.backDate].filter((d): d is string => !!d).sort().at(-1) ?? null;
  return { segments, overall, open: is('draft', 'sent', 'waiting', 'check', 'expired'), confirmed: is('confirmed').length, past: !!last && last < today };
}
