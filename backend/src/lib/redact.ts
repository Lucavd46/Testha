/**
 * Texte destiné à être publié : retire ce qui peut identifier une personne, son domicile ou ses habitudes.
 * L'aperçu montre exactement ce qui sera envoyé ; la relecture humaine reste obligatoire avant publication.
 */
export type Removed = 'email' | 'phone' | 'link' | 'address' | 'time' | 'name' | 'private';
export const REMOVED_LABEL: Record<Removed, string> = {
  email: 'une adresse e-mail',
  phone: 'un numéro de téléphone',
  link: 'un lien',
  address: 'une adresse',
  time: 'une heure',
  name: 'votre nom',
  private: 'une phrase sur votre domicile, vos soins ou vos habitudes',
};

const PRIVATE = /(?<![\p{L}])(?:chez moi|mon domicile|ma maison|mon appartement|j['’]habite|je vis (?:au|à|dans)|mon (?:kin[ée]\w*|infirmi\p{L}*|auxiliaire|médecin|traitement|aidant\p{L}*)|ma (?:kin[ée]\w*|soignante|maladie|dialyse|infirmi\p{L}*)|mes (?:soins|médicaments)|tous les (?:jours|matins|soirs|lundis|mardis|mercredis|jeudis|vendredis|samedis|dimanches|week-ends)|chaque (?:jour|matin|soir|semaine|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche))(?![\p{L}])/iu;
const RULES: [Exclude<Removed, 'name' | 'private'>, RegExp][] = [
  ['email', /[\w.+-]+@[\w-]+(?:\.[\w-]+)+/g],
  ['link', /(?:https?:\/\/|www\.)\S+/gi],
  ['phone', /(?<![\d])(?:\+\d{2}[\s.]?(?:\(0\)[\s.]?)?|0)[1-9](?:[\s.-]?\d{2}){4}(?!\d)/g],
  ['address', /(?:(?<![\p{L}])(?:(?:près|devant|derrière|à côté|en face)\s+)?(?:au|du|le)\s+)?(?<![\d])\d{1,4}(?:\s?(?:bis|ter))?,?\s+(?:rue|avenue|av\.|boulevard|bd|place|chemin|allées?|impasse|quai|cours|route|square|passage)\s+(?:(?:de|du|des|la|le|les|l['’]|d['’])\s*)*[\p{L}'’-]+(?:\s+\p{Lu}[\p{L}'’-]*)*/giu],
  // « 24h/24 » décrit une ouverture, pas un passage.
  ['time', /(?:(?<![\p{L}])(?:à|vers|depuis|dès|avant|après)\s+)?(?<![\d/])(?:[01]?\d|2[0-3])\s?(?:h|:)\s?(?:[0-5]\d)?(?![\d/\p{L}])/giu],
];

export function redact(input: string | null | undefined, own: string[] = []): { text: string | null; removed: Removed[] } {
  const removed = new Set<Removed>();
  let text = (input ?? '').trim();
  text = text
    .split(/(?<=[.!?\n])\s+/)
    .filter((s) => !PRIVATE.test(s) || !removed.add('private'))
    .join(' ');
  for (const [kind, re] of RULES) {
    text = text.replace(re, () => {
      removed.add(kind);
      return ' ';
    });
  }
  for (const n of own.map((x) => x.trim()).filter((x) => x.length >= 3)) {
    const re = new RegExp(`(?<![\\p{L}])${n.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(?![\\p{L}])`, 'giu');
    text = text.replace(re, () => {
      removed.add('name');
      return ' ';
    });
  }
  text = text.replace(/\s+([,.;:!?])/g, '$1').replace(/([,;:])(?=[.!?])/g, '').replace(/\s{2,}/g, ' ').trim();
  // Il ne reste que de la ponctuation : rien à publier.
  return { text: /[\p{L}\d]/u.test(text) ? text : null, removed: [...removed] };
}
