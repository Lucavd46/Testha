import { containsHealthData } from './privacy';

/**
 * Classification de sensibilité (au-delà du filtrage par mots-clés), appliquée avant tout appel externe.
 *
 * 1. Catégories particulières du RGPD (art. 9) : santé, handicap, religion, opinions politiques,
 *    syndicat, orientation sexuelle, origine, données biométriques/génétiques, justice.
 * 2. Indices contextuels plutôt que mots isolés : posologie chiffrée, rendez-vous médicaux,
 *    professions de soin, parties du corps + douleur, aides techniques, structures médico-sociales,
 *    « je suis / j'ai + condition ».
 * 3. Identifiants indirects : dates de naissance, numéros de dossier, plaques, coordonnées GPS.
 * 4. Contamination de la conversation : une fois un message sensible, toute la conversation reste
 *    en mode local (les messages suivants peuvent y faire référence implicitement : « et pour ça ? »).
 */
export type SensitiveCategory = 'health' | 'disability_detail' | 'religion' | 'politics' | 'union' | 'sexuality' | 'ethnicity' | 'biometric' | 'justice' | 'identifier';

const RULES: Array<[SensitiveCategory, RegExp]> = [
  // Posologie et soins (indices contextuels)
  ['health', /\d+(?:[.,]\d+)?\s?(?:mg|ml|µg|mcg|ui|gouttes?|comprim[ée]s?|g[ée]lules?)(?!\p{L})/iu],
  ['health', /(?<!\p{L})(?:rdv|rendez-vous|consultation|s[ée]ance|bilan)\s+(?:chez|avec|au|à la|a la)\s+(?:le |la |l'|mon |ma )?(?:dr|docteur|m[ée]decin|kin[ée]|infirmi[eè]re?|orthophoniste|ergoth[ée]rapeute|psy\w*|neurolog\w*|cardiolog\w*|h[oô]pital|chu|clinique|cmp|samsah|sessad|ssiad)/iu],
  ['health', /(?<!\p{L})(?:mon|ma|mes)\s+(?:m[ée]decin|traitant|neurologue|psychiatre|psychologue|kin[ée]|infirmi[eè]re?|aide-soignante?|auxiliaire de vie|traitement|pilulier|fauteuil (?:roulant|[ée]lectrique)|appareillage|proth[eè]se|orth[eè]se|sonde|stomie|respirateur)(?!\p{L})/iu],
  ['health', /(?<!\p{L})(?:j'ai|jai|je suis|je souffre d['e]|atteinte? d['e]|diagnostiqu[ée]e?)\s+(?:un |une |de la |du |des )?(?:handicap\w*|maladie|syndrome|trouble|l[ée]sion|paralys\w*|amput\w*|sourde?|aveugle|malvoyante?|malentendante?|bipolaire|schizophr\w*|tsa|tdah|dys\w+|enceinte|s[ée]ropositi\w*|vih|hiv)/iu],
  ['health', /(?<!\p{L})(?:mal|douleurs?)\s+(?:au|à la|a la|aux|dans le|dans la)\s+(?:dos|t[eê]te|ventre|jambes?|bras|genou|hanche|poitrine|cou|nuque|[ée]paule)/iu],
  ['health', /(?<!\p{L})(?:ehpad|foyer m[ée]dicalis[ée]|mas|fam|esat|ime|itep|centre de r[ée][ée]ducation|unit[ée] de soins|urgences|bloc op[ée]ratoire)(?!\p{L})/iu],
  // « Je suis en fauteuil » révèle un handicap au même titre que « mon fauteuil roulant ».
  ['health', /(?<!\p{L})(?:suis|me d[ée]place|roule|sors|vis)\s+(?:toujours\s+|souvent\s+)?en\s+fauteuil(?!\p{L})/iu],
  ['disability_detail', /(?<!\p{L})(?:taux d'incapacit[ée]|carte (?:mobilit[ée] )?inclusion|invalidit[ée]|reconnaissance (?:de )?travailleur handicap[ée]|rqth|orientation (?:en )?(?:esat|mas|fam))(?!\p{L})/iu],
  ['religion', /(?<!\p{L})(?:je suis|en tant que|ma foi|ma religion|je pratique|pratiquante?)\s+(?:\p{L}+\s)?(?:musulmane?|juive?|chr[ée]tienne?|catholique|protestante?|bouddhiste|hindoue?|ath[ée]e|croyante?|islam|ramadan|shabbat|car[eê]me)/iu],
  ['religion', /(?<!\p{L})(?:mosqu[ée]e|synagogue|[ée]glise|temple)\s+(?:o[uù] je vais|habituelle|de mon quartier)/iu],
  ['politics', /(?<!\p{L})(?:je vote|j'ai vot[ée]|militante?|adh[ée]rente?|encart[ée]e?)\s+(?:pour |au |à |a |chez )?(?:\p{L}+\s?){0,3}(?:parti|lfi|rn|ps|lr|eelv|renaissance|reconqu[eê]te|npa|pcf|insoumis|front national|r[ée]publicains|[ée]cologistes)/iu],
  ['union', /(?<!\p{L})(?:syndiqu[ée]e?|d[ée]l[ée]gu[ée]e? syndical|cgt|cfdt|unsa|cfe-cgc)(?!\p{L})/iu],
  ['sexuality', /(?<!\p{L})(?:je suis|en tant que|mon copain|ma copine|mon mari|ma femme)\s*(?:\p{L}+\s)?(?:gay|lesbienne|bi(?:sexuel(?:le)?)?|homo(?:sexuel(?:le)?)?|trans(?:genre)?|queer|non[- ]binaire|asexuel(?:le)?)(?!\p{L})/iu],
  ['ethnicity', /(?<!\p{L})(?:mes origines|je suis d'origine|ma communaut[ée])\s+\p{L}+/iu],
  ['biometric', /(?<!\p{L})(?:empreintes? digitales?|adn|g[ée]n[ée]tique|groupe sanguin)(?!\p{L})/iu],
  ['justice', /(?<!\p{L})(?:casier judiciaire|condamn[ée]e?|garde à vue|garde a vue|bracelet [ée]lectronique|sous tutelle|sous curatelle|mesure de protection)(?!\p{L})/iu],
  ['identifier', /(?<!\d)(?:0[1-9]|[12]\d|3[01])[/.-](?:0[1-9]|1[0-2])[/.-](?:19|20)\d{2}(?!\d)/],
  ['identifier', /(?<!\p{L})(?:n°|num[ée]ro|dossier)\s*(?:de dossier|mdph|caf|allocataire|s[ée]cu)?\s*:?\s*\d{5,}/iu],
  ['identifier', /(?<!\p{L})[A-Z]{2}-\d{3}-[A-Z]{2}(?!\p{L})/u],
  ['identifier', /-?\d{1,2}\.\d{4,},\s*-?\d{1,3}\.\d{4,}/],
];

export interface SensitivityResult {
  sensitive: boolean;
  categories: SensitiveCategory[];
}

export function classifySensitivity(text: string): SensitivityResult {
  const cats = new Set<SensitiveCategory>();
  if (containsHealthData(text)) cats.add('health');
  for (const [cat, re] of RULES) if (re.test(text)) cats.add(cat);
  return { sensitive: cats.size > 0, categories: [...cats] };
}
