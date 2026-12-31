/**
 * Lire une annonce collée par la personne : des propositions à confirmer, avec le passage lu.
 * Des règles simples, ici : aucun service externe, et aucune adresse web n'est ouverte.
 */
export interface Found { field: 'rent' | 'charges' | 'deposit' | 'floor' | 'available' | 'street_path' | 'lift' | 'shower'; value: number | string; text: string; excerpt: string }

const AMOUNT = String.raw`(\d{1,3}(?:[ .\u00a0\u202f]\d{3})+|\d{2,5})(?:,(\d{1,2}))?\s*(?:€|euros?\b|eur\b)`;
const cents = (whole: string, dec?: string) => Number(whole.replace(/\D/g, '')) * 100 + (dec ? Number(dec.padEnd(2, '0')) : 0);
const MONTHS = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
const plain = (s: string) => s.normalize('NFD').replace(/\p{M}/gu, '');

export function readAd(raw: string, today: string): Found[] {
  // Les adresses web sont ôtées de la lecture : leurs chiffres ne sont pas des montants.
  const s = raw.replace(/https?:\/\/\S+/gi, ' ').replace(/[\u00a0\u202f]/g, ' ').replace(/\s+/g, ' ');
  const out: Found[] = [];
  const around = (m: RegExpMatchArray) => s.slice(Math.max(0, m.index! - 15), m.index! + m[0].length + 15).trim();
  const add = (field: Found['field'], value: Found['value'], text: string, m: RegExpMatchArray) => out.push({ field, value, text, excerpt: around(m) });
  const money = (n: number) => `${(n / 100).toLocaleString('fr-FR').replace(/[\u202f\u00a0]/g, ' ')} €`;

  const included = s.match(/charges (?:sont )?(?:comprises|incluses)|toutes charges|\b(?:CC|TCC)\b/i);
  const rent = s.match(new RegExp(String.raw`loyer[^\d€]{0,40}${AMOUNT}`, 'i')) ?? s.match(new RegExp(String.raw`${AMOUNT}\s*(?:par mois|/ ?mois|mensuels?|CC\b|TCC\b|charges comprises|HC\b|hors charges)`, 'i'));
  if (rent) add('rent', cents(rent[1], rent[2]), money(cents(rent[1], rent[2])), rent);
  const charges = s.match(new RegExp(String.raw`charges(?! comprises| incluses)[^\d€.]{0,25}${AMOUNT}`, 'i')) ?? s.match(new RegExp(String.raw`${AMOUNT} de (?:provisions? (?:sur|pour) )?charges`, 'i'));
  // Comprises et chiffrées à la fois : la personne tranche, rien n'est proposé.
  if (included && !charges) add('charges', 0, 'Comprises dans le loyer', included);
  else if (charges && !included) add('charges', cents(charges[1], charges[2]), money(cents(charges[1], charges[2])), charges);
  const deposit = s.match(new RegExp(String.raw`(?:dépôt de garantie|caution)[^\d€]{0,25}${AMOUNT}`, 'i'));
  if (deposit) add('deposit', cents(deposit[1], deposit[2]), money(cents(deposit[1], deposit[2])), deposit);

  const ground = s.match(/rez[- ]de[- ]chaussée|\bRDC\b/i), floor = s.match(/\b(\d{1,2}) ?(?:er|e|è|ème|eme|ième)\s+(?:et dernier )?étage/i);
  if (ground && !floor) add('floor', 0, 'Rez-de-chaussée', ground);
  else if (floor && !ground) add('floor', Number(floor[1]), `Étage ${floor[1]}`, floor);

  const noLift = s.match(/(?:sans|pas d[’']) ?ascenseur/i), lift = s.match(/ascenseur/i);
  if (noLift) add('lift', 'no', 'Pas d’ascenseur', noLift);
  else if (lift) add('lift', 'yes', 'Ascenseur', lift);
  const flat = s.match(/douche (?:à l[’']italienne|italienne|de plain[- ]pied)/i);
  if (flat) add('shower', 'yes', 'Douche sans marche', flat);
  const steps = s.match(/(?:une|deux|trois|quelques|\d+) marches?\b/i);
  if (steps && !/sans $/i.test(s.slice(0, steps.index))) add('street_path', 'no', 'Des marches sont citées', steps);

  const day = (y: number, m: number, d: number) => {
    const iso = `${y}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`;
    return new Date(`${iso}T00:00:00Z`).toJSON()?.slice(0, 10) === iso ? iso : null;
  };
  const num = s.match(/(?:disponible|libre)[^\d.]{0,25}(\d{1,2})[/.](\d{1,2})[/.](20\d\d)/i);
  const word = s.match(new RegExp(String.raw`(?:disponible|libre)[^\d.]{0,25}(\d{1,2})(?:er)? (${MONTHS.join('|')}|${MONTHS.map(plain).join('|')})(?: (20\d\d))?`, 'i'));
  const now = s.match(/(?:disponible|libre) (?:immédiatement|de suite|tout de suite|dès maintenant)/i);
  let iso: string | null = null;
  if (num) iso = day(+num[3], +num[2], +num[1]);
  else if (word) {
    const month = MONTHS.findIndex((x) => plain(x) === plain(word[2].toLowerCase())) + 1;
    iso = day(word[3] ? +word[3] : +today.slice(0, 4), month, +word[1]);
    // Sans année, une date déjà loin derrière nous est celle de l'an prochain.
    if (iso && !word[3] && Date.parse(today) - Date.parse(iso) > 90 * 864e5) iso = day(+today.slice(0, 4) + 1, month, +word[1]);
  } else if (now) iso = today;
  if (iso) add('available', iso, new Date(`${iso}T12:00:00Z`).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }), (num ?? word ?? now)!);
  return out;
}
