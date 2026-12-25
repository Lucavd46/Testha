// Envoi par Google FCM (API HTTP v1). Seul endroit du serveur qui parle à Google.
// Le message est toujours le même : ni pseudo, ni titre, ni extrait, ni identifiant de compte n'est transmis.
import jwt from 'jsonwebtoken';
import { z } from 'zod';
import { config } from '../../config';
import { logger } from '../../lib/logger';

const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';
const TIMEOUT_MS = 10_000;

const accountSchema = z.object({
  project_id: z.string().regex(/^[a-z0-9-]+$/),
  client_email: z.string().email(),
  private_key: z.string().includes('PRIVATE KEY'),
  // Adresse fixe : une clé modifiée ne peut pas faire envoyer la signature ailleurs.
  token_uri: z.literal('https://oauth2.googleapis.com/token'),
});
type Account = z.infer<typeof accountSchema>;

/** Lit la clé (JSON ou base64). Une clé illisible désactive les notifications, sans jamais l'afficher. */
export function parseServiceAccount(raw: string | undefined): Account | null {
  const text = raw?.trim();
  if (!text) return null;
  try {
    return accountSchema.parse(JSON.parse(text.startsWith('{') ? text : Buffer.from(text, 'base64').toString('utf8')));
  } catch {
    logger.warn('FCM_SERVICE_ACCOUNT illisible : notifications push désactivées');
    return null;
  }
}

let account = parseServiceAccount(config.FCM_SERVICE_ACCOUNT);
let token: { value: string; until: number } | null = null;

export const pushEnabled = () => account !== null;

/** Réservé aux tests. */
export function setServiceAccount(raw: string | undefined) {
  account = parseServiceAccount(raw);
  token = null;
}

async function accessToken(a: Account): Promise<string> {
  if (token && token.until > Date.now()) return token.value;
  const assertion = jwt.sign({ scope: SCOPE }, a.private_key, { algorithm: 'RS256', issuer: a.client_email, audience: a.token_uri, expiresIn: '1h' });
  const r = await fetch(a.token_uri, {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }).toString(),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  if (!r.ok) throw new Error(`jeton Google refusé (${r.status})`);
  const body = (await r.json()) as { access_token: string; expires_in: number };
  token = { value: body.access_token, until: Date.now() + (body.expires_in - 60) * 1000 };
  return token.value;
}

/** Même extra que le widget Android (ShortcutsWidgetProvider.EXTRA_ROUTE) : toucher la notification ouvre Together. */
const LAUNCH_EXTRA = 'unlimited_route';
export const PUSH_TITLE = 'UNLIMITED';
export const PUSH_BODY = 'Du nouveau dans Together';

/** « gone » : l'appareil n'existe plus chez Google, il faut l'oublier. « failed » : à retenter à la prochaine nouveauté. */
export async function sendPush(fid: string): Promise<'sent' | 'gone' | 'failed'> {
  if (!account) return 'failed';
  try {
    const r = await fetch(`https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`, {
      method: 'POST',
      headers: { authorization: `Bearer ${await accessToken(account)}`, 'content-type': 'application/json' },
      body: JSON.stringify({
        message: {
          fid,
          notification: { title: PUSH_TITLE, body: PUSH_BODY },
          data: { [LAUNCH_EXTRA]: '/together' },
          android: {
            priority: 'HIGH',
            ttl: '86400s',
            collapse_key: 'together',
            // Même étiquette : une nouvelle notification remplace la précédente au lieu de s'empiler.
            notification: { channel_id: 'together', tag: 'together', visibility: 'PRIVATE' },
          },
        },
      }),
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
    if (r.ok) return 'sent';
    if (r.status === 401) token = null;
    if (r.status === 404) {
      // 404 peut aussi vouloir dire « projet inconnu » : on n'oublie l'appareil que sur le code prévu.
      const body = (await r.json().catch(() => null)) as { error?: { details?: { errorCode?: string }[] } } | null;
      if (body?.error?.details?.some((d) => d.errorCode === 'UNREGISTERED')) return 'gone';
    }
    logger.warn({ status: r.status }, 'notification push refusée');
    return 'failed';
  } catch (err) {
    logger.warn({ err: (err as Error).message }, 'notification push non envoyée');
    return 'failed';
  }
}
