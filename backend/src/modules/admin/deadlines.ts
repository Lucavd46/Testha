import type { AdminCase, AdminKind, AdminStatus } from '@prisma/client';
import { guideFor } from './guide';

/** Ajoute des mois à une date locale AAAA-MM-JJ (jour ramené au dernier jour du mois si besoin). */
export function addMonths(date: string, months: number): string {
  const [y, m, d] = date.split('-').map(Number);
  const total = y * 12 + (m - 1) + months;
  const ny = Math.floor(total / 12);
  const nm = (total % 12) + 1;
  const last = new Date(Date.UTC(ny, nm, 0)).getUTCDate();
  return `${ny}-${String(nm).padStart(2, '0')}-${String(Math.min(d, last)).padStart(2, '0')}`;
}

export interface AutoDeadline {
  autoKey: 'silence' | 'rapo' | 'renewal';
  label: string;
  dueOn: string;
}

type CaseDates = Pick<AdminCase, 'kind' | 'status' | 'submittedOn' | 'decidedOn' | 'rightsEndOn'>;

/**
 * Échéances calculées à partir des dates saisies par la personne.
 *  - silence : 4 mois après le dépôt (la demande est réputée rejetée sans réponse) ;
 *  - rapo    : 2 mois après la notification de la décision (date de décision saisie) ;
 *  - renewal : N mois avant la fin des droits (N selon la source ou une marge conseillée).
 */
export function autoDeadlines(c: CaseDates): AutoDeadline[] {
  const out: AutoDeadline[] = [];
  const open = (s: AdminStatus) => s === 'SUBMITTED' || s === 'IN_REVIEW';
  if (c.submittedOn && open(c.status)) {
    out.push({ autoKey: 'silence', label: 'Sans réponse à cette date, la demande est considérée comme rejetée (4 mois après le dépôt)', dueOn: addMonths(c.submittedOn, 4) });
  }
  if (c.decidedOn && c.status === 'DECIDED' && c.kind !== 'OTHER') {
    out.push({ autoKey: 'rapo', label: 'Dernier jour pour contester la décision (recours préalable, 2 mois après la notification)', dueOn: addMonths(c.decidedOn, 2) });
  }
  if (c.rightsEndOn && c.status !== 'CLOSED') {
    const g = guideFor(c.kind as AdminKind);
    out.push({ autoKey: 'renewal', label: `Déposer la demande de renouvellement (${g.renewal.monthsBefore} mois avant la fin des droits)`, dueOn: addMonths(c.rightsEndOn, -g.renewal.monthsBefore) });
  }
  return out;
}

const MONTHS = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
/** « 2027-05-10 » → « 10 mai 2027 » (lecture naturelle, aussi par un lecteur d'écran). */
export function frDate(d: string): string {
  const [y, m, day] = d.split('-').map(Number);
  return `${day} ${MONTHS[m - 1]} ${y}`;
}
