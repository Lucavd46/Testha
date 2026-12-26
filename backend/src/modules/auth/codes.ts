import { randomInt } from 'node:crypto';
import { sha256 } from '../../lib/crypto';

/** Sans caractères ambigus (0/O, 1/I/L, U/V) : ces codes se dictent et se recopient à la main. */
const ALPHABET = '23456789ABCDEFGHJKMNPQRSTWXYZ';

/** Code lisible en groupes de quatre, par exemple « 7KQ2-M9XT-… ». Environ 4,9 bits par caractère. */
export function readableCode(groups: number) {
  return Array.from({ length: groups }, () => Array.from({ length: 4 }, () => ALPHABET[randomInt(ALPHABET.length)]).join('')).join('-');
}

/** Empreinte d'un code, quels que soient les espaces, les tirets et la casse de la saisie. */
export const codeHash = (code: string) => sha256(code.toUpperCase().replace(/[^A-Z0-9]/g, ''));
