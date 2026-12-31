/**
 * Constats d'un plan, rangés selon ce que l'on sait vraiment :
 *  - vérifié   : contrôlé sur place et daté, ou calculé à partir de ce que la personne a elle-même enregistré ;
 *  - incertain : déclaré, ancien, contesté ou estimé ;
 *  - manquant  : aucune information, ou disponibilité que l'application ne peut pas connaître ;
 *  - obstacle  : quelque chose s'oppose à la sortie selon les informations connues.
 * Aucun constat ne dit qu'une sortie est « accessible » dans son ensemble.
 */
export type FindingState = 'verified' | 'uncertain' | 'missing' | 'obstacle';
export interface FindingAction {
  label: string;
  /** Écran de l'application, ou numéro à appeler : l'application n'appelle jamais seule. */
  route?: string;
  phone?: string;
}
export interface Finding {
  state: FindingState;
  topic: string;
  text: string;
  /** D'où vient l'information, ou pourquoi elle est classée ainsi. */
  source: string | null;
  action: FindingAction | null;
  /** Porte sur quelque chose d'indispensable pour la personne. */
  essential: boolean;
}

const list = (f: Finding[]) => [...new Set(f.map((x) => x.topic.toLowerCase()))].join(', ');

/** Phrase de tête quand un point indispensable est bloqué ou n'est pas sûr ; null sinon. L'obstacle connu est dit en premier. */
export function trustHeadline(findings: Finding[]): string | null {
  const blocked = findings.filter((f) => f.essential && f.state === 'obstacle');
  const missing = findings.filter((f) => f.essential && f.state === 'missing');
  const doubtful = findings.filter((f) => f.essential && f.state === 'uncertain');
  const parts = [
    missing.length ? `Information indispensable manquante : ${list(missing)}.` : null,
    doubtful.length ? `Information indispensable à revérifier : ${list(doubtful)}.` : null,
  ].filter(Boolean);
  const unsure = parts.length ? `${parts.join(' ')} Ne partez pas sans l’avoir vérifiée.` : null;
  return [blocked.length ? `Obstacle connu : ${list(blocked)}.` : null, unsure].filter(Boolean).join(' ') || null;
}
