/** Une autre personne, telle que Together la décrit : son profil, l'autre membre d'une conversation, un membre d'un groupe. */
const OTHERS = new Set(['profile', 'peer', 'members']);

/**
 * Retire de l'export les identifiants internes des autres personnes (profils, places dans un groupe) :
 * ils ne disent rien au titulaire et permettraient de recouper des fichiers. Les pseudos restent.
 */
export function withoutOthersIds(value: unknown, other = false): unknown {
  if (Array.isArray(value)) return value.map((v) => withoutOthersIds(v, other));
  if (!value || typeof value !== 'object' || value instanceof Date) return value;
  return Object.fromEntries(
    Object.entries(value)
      .filter(([k]) => !(other && k === 'id'))
      .map(([k, v]) => [k, withoutOthersIds(v, OTHERS.has(k))]),
  );
}
