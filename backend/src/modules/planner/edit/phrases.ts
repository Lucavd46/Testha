import { localDateStr } from '../../../lib/tz';
import { parseIntent } from '../intent';
import type { ChoiceOption, Lock, Op } from './ops';

/**
 * Demandes de modification en français courant, comprises sur le serveur, sans service externe.
 * Seul le message de la personne est lu : le nom d'un lieu, un programme ou un commentaire n'est jamais une commande.
 */
export type EditPhrase =
  | { kind: 'ops'; ops: Op[]; assumed?: string }
  | { kind: 'undo' }
  | { kind: 'apply' }
  | { kind: 'other_place' }
  | { kind: 'ask'; question: string; options: ChoiceOption[]; discard?: string };

const norm = (s: string) => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[’']/g, ' ').replace(/\s+/g, ' ').trim();
const NUMBERS: Record<string, number> = { un: 1, une: 1, deux: 2, trois: 3, quatre: 4, cinq: 5, six: 6, sept: 7, huit: 8, neuf: 9, dix: 10, quinze: 15, vingt: 20, trente: 30, quarante: 40, 'quarante-cinq': 45 };
const N = `(\\d{1,3}|${Object.keys(NUMBERS).sort((a, b) => b.length - a.length).join('|')})`;
const num = (s: string) => NUMBERS[s] ?? Number(s);
const PEOPLE = '(?:ami|amie|amis|amies|pote|potes|copain|copains|copine|copines|personne|personnes|invite|invites)';
const LOCK_WORDS: [RegExp, Lock][] = [
  [/\b(salle|lieu|endroit|restaurant|resto|bar|cinema|musee|adresse)\b/, 'place'],
  [/\b(retour|rentree)\b/, 'home'],
  [/\b(jour|date)\b/, 'date'],
  [/\b(heure|horaire|horaires)\b/, 'time'],
  [/\b(transport|trajet|bus|tram|taxi|voiture)\b/, 'transport'],
];
const MODES: [RegExp, string][] = [
  [/\btransport adapte\b/, 'adapted_transport'],
  [/\btaxi\b/, 'taxi'],
  [/\b(voiture|auto)\b/, 'car'],
  [/\b(bus|tram|metro|transports? en commun)\b/, 'public_transport'],
];

/** « 20 minutes », « une heure et demie », « 1h30 » : la durée et le texte sans elle. */
export function duration(t: string): { minutes: number; rest: string } | null {
  const half = /\b(?:une |d une )?demi[- ]?heure\b/.exec(t);
  if (half) return { minutes: 30, rest: t.replace(half[0], ' ') };
  const quarter = /\b(?:un |d un )?quart d heure\b/.exec(t);
  if (quarter) return { minutes: 15, rest: t.replace(quarter[0], ' ') };
  const min = new RegExp(`\\b${N} ?(?:min|mins|minutes?)\\b`).exec(t);
  const h = new RegExp(`(?<!\\b(?:a|vers|des) )\\b${N} ?(?:h|heures?)(?: et (demie?|quart)| ?(\\d{2})\\b)?(?= (?:plus|avant|de plus|en avance)|$)`).exec(t);
  if (h) return { minutes: num(h[1]) * 60 + (h[2]?.startsWith('demi') ? 30 : h[2] === 'quart' ? 15 : Number(h[3] ?? 0)), rest: t.replace(h[0], ' ') };
  if (min) return { minutes: num(min[1]), rest: t.replace(min[0], ' ') };
  return null;
}
const clock = (t: string) => {
  const m = /\b(?:a|vers|des|avant) (\d{1,2}) ?(?:h|:|heures?) ?(\d{2})?\b/.exec(t);
  return m && Number(m[1]) < 24 && Number(m[2] ?? 0) < 60 ? `${m[1].padStart(2, '0')}:${m[2] ?? '00'}` : null;
};

/** null : ce n'est pas une modification. `strict` : aucun plan n'est ouvert, il faut une demande sans équivoque. */
export function parseEdit(message: string, now: Date, tz: string): EditPhrase | null {
  const t = norm(message);
  if (/^(ok |oui |d accord )?,? ?(applique|appliquer|appliquez|valide|validez|confirme)( ca| ces changements| ce changement| les changements| la modification| les modifications)?[ .!]*$/.test(t)) return { kind: 'apply' };
  if (/^(non[ ,]+)?(annule|annuler|annulez|defais|enleve|retire)( juste| seulement)?( ca| (ce|le|mon)( dernier)? changement| (cette|la)( derniere)? modification)?[ .!]*$/.test(t) || /\breviens (en arriere|a la version (d avant|precedente))\b/.test(t)) return { kind: 'undo' };
  if (/^(annule|annuler|abandonne|efface) (tout|toutes les modifications|tous les changements)[ .!]*$/.test(t)) {
    return { kind: 'ask', question: 'Voulez-vous abandonner les changements en préparation ? Pour annuler la sortie elle-même, ouvrez le plan.', options: [], discard: 'Abandonner les changements' };
  }
  if (/\b(un autre (lieu|endroit|restaurant|bar|cinema|musee)|une autre salle|ailleurs|pas ce lieu)\b/.test(t)) return { kind: 'other_place' };

  const ops: Op[] = [];
  let assumed: string | undefined;
  let rest = t;

  // « Prépare un message pour le groupe » : un brouillon, même si la personne dit « envoie ».
  const write = /\b(prepare|preparer|ecris|ecrire|redige|rediger|envoie|envoyer|fais)\b[^,;.]*?\b(message|mot)\b([^,;.]*?\b(groupe|amis|amies|autres)\b)?/.exec(rest);
  if (write) rest = rest.replace(write[0], ' ');
  const warn = /\b(previens|prevenir|avertis) (le |mon )?groupe\b/.exec(rest);
  if (warn) rest = rest.replace(warn[0], ' ');
  const letter: Op[] = write || warn ? [{ type: 'message', on: true }] : [];

  // « Garde la salle », « libère l'heure »
  const keep = /\b(garde|gardez|garder|conserve|verrouille|bloque|ne change pas|ne touche pas)\b([^,;.]*?)(?=,|;|\.|\bmais\b|\bet (?!l|la|le)\b|$)/.exec(rest);
  const free = /\b(libere|deverrouille|debloque)\b([^,;.]*)/.exec(rest);
  for (const [m, on] of [[keep, true], [free, false]] as const) {
    if (!m) continue;
    const found = LOCK_WORDS.filter(([re]) => re.test(m[2]));
    for (const [, field] of found) ops.push({ type: 'lock', field, on });
    if (found.length) rest = rest.replace(m[0], ' ');
  }

  // « Ajoute deux amis », « avec trois amis », « sans mes amis »
  const people = new RegExp(`\\b${N} ${PEOPLE}\\b`).exec(rest);
  const adding = /\b(ajoute|ajouter|ajoutez|invite|inviter|rajoute|en plus|de plus)\b/.test(rest);
  if (/\b(sans (mes |les )?(amis|amies|potes)|finalement seule?)\b/.test(rest)) ops.push({ type: 'friends', count: 0 });
  else if (people) {
    const n = Math.min(10, num(people[1]));
    if (/\b(retire|enleve|en moins|de moins)\b/.test(rest)) ops.push({ type: 'friends', add: -n });
    else if (adding) ops.push({ type: 'friends', add: n });
    else if (/\bavec\b/.test(rest)) ops.push({ type: 'friends', count: n });
    rest = rest.replace(people[0], ' ');
  } else if (adding && /\b(des|mes|quelques) (amis|amies|potes|copains|copines)\b/.test(rest)) {
    return { kind: 'ask', question: 'Combien d’ami·e·s voulez-vous ajouter ?', options: [1, 2, 3, 4].map((n) => ({ label: `${n}`, ops: [...ops, ...letter, { type: 'friends', add: n }] })) };
  }

  // « Et si je pars 20 minutes plus tôt ? » : de chez soi, sauf si le lieu ou le retour est nommé.
  const goes = /\b(pars|partir|parte|part|quitte|quitter|sors|sortir|rentre|rentrer)\b/.test(rest);
  const fromVenue = /\b(quitte|quitter|sors|rentre|rentrer|(pars|partir|parte) (de la|du|de l) ?\w+)\b/.test(rest) && !/\b(chez moi|maison)\b/.test(rest);
  if (goes) {
    const d = duration(rest);
    const sign = /\bplus tard\b/.test(rest) ? -1 : /\b(plus tot|en avance|avant)\b/.test(rest) ? 1 : 0;
    const type = fromVenue ? ('leave' as const) : ('departure' as const);
    if (d && sign) {
      ops.push({ type, minutes: d.minutes * sign });
      rest = '';
    } else if (sign && !d && !clock(rest)) {
      return { kind: 'ask', question: `De combien de temps voulez-vous partir plus ${sign > 0 ? 'tôt' : 'tard'} ?`, options: [10, 20, 30, 60].map((m) => ({ label: `${m} minutes`, ops: [...ops, ...letter, { type, minutes: m * sign }] })) };
    } else if (clock(rest) && !/\b(plutot|decale|deplace)\b/.test(rest)) {
      // « Rentrer à 22 h » dit une arrivée chez soi, pas une sortie du lieu : le formulaire fait la différence.
      if (/\b(rentre|rentrer)\b/.test(rest)) return { kind: 'ask', question: `${clock(rest)!.replace(':', ' h ')} : l’heure où vous quittez le lieu ?`, options: [{ label: 'Oui, je quitte le lieu', ops: [...ops, ...letter, { type: 'leave', at: clock(rest)! }] }] };
      ops.push({ type, at: clock(rest)! });
      rest = '';
    }
  }

  // « Même sortie vendredi », « plutôt à 21 h », « décale d'une heure plus tard »
  const changes = /\b(meme (sortie|chose|plan)|plutot|change|changer|modifie|modifier|decale|decaler|deplace|deplacer|avance|avancer|recule|reculer)\b/.test(rest) || /^et (si on |si c etait |pour )?(le )?(demain|apres[- ]demain|ce soir|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche|\d)/.test(rest) || (ops.length > 0 && /\b(mais|et)\b/.test(rest));
  const later = /\b(plus tard|recule)\b/.test(rest) ? 1 : /\b(plus tot|avance|avancer)\b/.test(rest) ? -1 : 0;
  if (changes || (later && !goes)) {
    const mode = MODES.find(([re]) => new RegExp(`\\b(en|prends|prendre|plutot( le| un)?) .*${re.source}`).test(rest));
    if (mode) ops.push({ type: 'transport', mode: mode[1] });
    const d = duration(rest);
    if (d) {
      // « Décale de 30 minutes et garde mon retour » : plus tard, dit tel quel dans la réponse. Seule, la même phrase pose la question.
      const assume = !later && /\b(decale|decaler)\b/.test(rest) && (ops.length > 0 || letter.length > 0);
      if (assume) assumed = `Compris : ${d.minutes} minutes plus tard. Si c’est plus tôt, dites « annule », puis « ${d.minutes} minutes plus tôt ».`;
      if (!later && !assume) return { kind: 'ask', question: 'Plus tôt ou plus tard ?', options: [{ label: 'Plus tôt', ops: [...ops, ...letter, { type: 'move', shiftMinutes: -d.minutes }] }, { label: 'Plus tard', ops: [...ops, ...letter, { type: 'move', shiftMinutes: d.minutes }] }] };
      ops.push({ type: 'move', shiftMinutes: d.minutes * (later || 1) });
      rest = d.rest;
    }
    const i = parseIntent(rest, now, [], tz);
    // « Vendredi soir » garde l'heure du plan ; seule une heure dite la change.
    const at = clock(rest) ?? (/\b\d{1,2} ?h\b|\b\d{1,2}:\d{2}\b|\bminuit\b|(?<!apres[- ])\bmidi\b/.test(rest) && i.timeExplicit ? i.startTime : null);
    if (i.dateExplicit || (at && !d)) ops.push({ type: 'move', ...(i.dateExplicit ? { date: localDateStr(i.date, tz) } : {}), ...(at && !d ? { startTime: at } : {}) });
    if (!ops.length && /\b(date|jour)\b/.test(rest)) return { kind: 'ask', question: 'Quel jour voulez-vous ?', options: [] };
    if (!ops.length && /\b(heure|horaire)\b/.test(rest)) return { kind: 'ask', question: 'À quelle heure ?', options: [] };
  }
  // « Écris un message » tout court ne parle pas forcément d'un plan : il faut un changement avec.
  if (!ops.length && !(write?.[3] || warn)) return null;
  return { kind: 'ops', ops: [...ops, ...letter], ...(assumed ? { assumed } : {}) };
}

/** Demande qui parle clairement d'un plan existant, même sans plan ouvert dans la conversation. */
export const aboutPlan = (message: string) => /\b(meme sortie|ma sortie|cette sortie|mon plan|ce plan|le plan|meme plan)\b/.test(norm(message));
