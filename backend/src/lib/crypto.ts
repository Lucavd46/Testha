import crypto from 'node:crypto';
import { config } from '../config';

const key = () => Buffer.from(config.FIELD_ENCRYPTION_KEY, 'hex');

/** Chiffre un objet JSON en AES-256-GCM. Format : v1.iv.tag.ciphertext (base64url). */
export function encryptJson(value: unknown): string {
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', key(), iv);
  const data = Buffer.concat([cipher.update(JSON.stringify(value), 'utf8'), cipher.final()]);
  const tag = cipher.getAuthTag();
  return ['v1', iv.toString('base64url'), tag.toString('base64url'), data.toString('base64url')].join('.');
}

export function decryptJson<T>(payload: string | null | undefined, fallback: T): T {
  if (!payload) return fallback;
  const [v, iv, tag, data] = payload.split('.');
  if (v !== 'v1' || !iv || !tag || !data) throw new Error('Format chiffré inconnu');
  const decipher = crypto.createDecipheriv('aes-256-gcm', key(), Buffer.from(iv, 'base64url'));
  decipher.setAuthTag(Buffer.from(tag, 'base64url'));
  const out = Buffer.concat([decipher.update(Buffer.from(data, 'base64url')), decipher.final()]);
  return JSON.parse(out.toString('utf8')) as T;
}

export const sha256 = (s: string) => crypto.createHash('sha256').update(s).digest('hex');
export const randomToken = () => crypto.randomBytes(48).toString('base64url');

const PREFIX = 'v1.';

/** Chiffre une chaîne (null conservé). Utilisé pour titres, notes, messages et intentions. */
export function encryptText(value: string): string;
export function encryptText(value: string | null | undefined): string | null;
export function encryptText(value: string | null | undefined): string | null {
  if (value == null) return null;
  return encryptJson(value);
}

/** Déchiffre ; une valeur héritée en clair (créée avant le chiffrement) est renvoyée telle quelle. */
export function decryptText(value: string): string;
export function decryptText(value: string | null | undefined): string | null;
export function decryptText(value: string | null | undefined): string | null {
  if (value == null) return null;
  if (!value.startsWith(PREFIX)) return value;
  return decryptJson<string>(value, '');
}
