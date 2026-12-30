import 'dotenv/config';
import { z } from 'zod';

const schema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().default(3000),
  DATABASE_URL: z.string().min(1),
  JWT_ACCESS_SECRET: z.string().min(32),
  JWT_REFRESH_SECRET: z.string().min(32),
  FIELD_ENCRYPTION_KEY: z.string().regex(/^[0-9a-fA-F]{64}$/, 'FIELD_ENCRYPTION_KEY doit faire 64 caractères hexadécimaux'),
  CORS_ORIGINS: z.string().default('*'),
  TZ: z.string().default('Europe/Paris'),
  AI_PROVIDER: z.enum(['local', 'anthropic', 'openai-compatible']).default('local'),
  AI_MODEL: z.string().optional(),
  AI_API_KEY: z.string().optional(),
  AI_BASE_URL: z.string().optional(),
  /** Budget IA externe : nombre maximal d'appels par utilisateur et par jour. */
  AI_DAILY_CALLS_PER_USER: z.coerce.number().int().min(0).default(30),
  /** Afficher les données de démonstration. Par défaut : oui en dev/test, non en production. */
  SHOW_DEMO_DATA: z.enum(['true', 'false']).optional(),
  /** Les conversations inactives depuis plus longtemps sont supprimées (minimisation RGPD). */
  CONVERSATION_RETENTION_DAYS: z.coerce.number().int().min(1).default(90),
  /** Adresse publique de l'API pour les liens de partage (Freedom Pass, planning). Sinon déduite de la requête. */
  PUBLIC_BASE_URL: z.string().url().optional(),
  /** Bêta privée : si défini, l'inscription exige ce code d'invitation (12 caractères minimum). */
  BETA_INVITE_CODE: z.string().trim().min(12).optional().or(z.literal('').transform(() => undefined)),
  /** Bêta privée sur invitations personnelles (`npm run invite`) : l'inscription exige un code, même sans code commun. */
  BETA_INVITE_ONLY: z.enum(['true', 'false']).default('false'),
  /** Âge minimal déclaré à l'inscription. 15 = règle actuelle de Together ; 18 = bêta réservée aux adultes. */
  BETA_MIN_AGE: z.coerce.number().int().min(15).max(18).default(15),
  /** Notifications push (Google FCM) : clé du compte de service, en JSON ou en base64. Vide = aucune notification push. */
  FCM_SERVICE_ACCOUNT: z.string().optional(),
  /** Fonctions sociales (Together). Par défaut : fermées en production, ouvertes ailleurs. En production, il faut aussi deux modérateurs. */
  TOGETHER_ENABLED: z.enum(['true', 'false']).optional(),
  /** Production : la connexion à PostgreSQL doit être chiffrée (sslmode), sauf réseau privé déclaré. */
  DATABASE_TLS_OPTIONAL: z.enum(['true', 'false']).default('false'),
});

const parsed = schema.safeParse(process.env);
if (!parsed.success) {
  // Ne jamais afficher les valeurs : seulement les noms de variables en erreur.
  const names = parsed.error.issues.map((i) => i.path.join('.')).join(', ');
  throw new Error(`Configuration invalide : ${names}`);
}

/** SEUIL est réservé aux adultes. Les scénarios historiques restent rejouables hors production. */
export function registrationAge(environment: string, configured: number) {
  return environment === 'production' ? 18 : configured;
}

export const config = {
  ...parsed.data,
  BETA_MIN_AGE: registrationAge(parsed.data.NODE_ENV, parsed.data.BETA_MIN_AGE),
  SHOW_DEMO_DATA: parsed.data.SHOW_DEMO_DATA ? parsed.data.SHOW_DEMO_DATA === 'true' : parsed.data.NODE_ENV !== 'production',
  TOGETHER_ENABLED: parsed.data.TOGETHER_ENABLED ? parsed.data.TOGETHER_ENABLED === 'true' : parsed.data.NODE_ENV !== 'production',
};
process.env.TZ = config.TZ;

/** Règles propres à la production : vérifiées au démarrage, le serveur refuse de démarrer sinon. */
export function assertProductionConfig(c: typeof config) {
  if (c.NODE_ENV !== 'production') return;
  const problems: string[] = [];
  if (/^0+$/.test(c.FIELD_ENCRYPTION_KEY) || /^(.)\1+$/.test(c.FIELD_ENCRYPTION_KEY)) problems.push('FIELD_ENCRYPTION_KEY');
  if (c.JWT_ACCESS_SECRET.startsWith('change-me') || c.JWT_ACCESS_SECRET.startsWith('test-')) problems.push('JWT_ACCESS_SECRET');
  if (c.JWT_REFRESH_SECRET.startsWith('change-me') || c.JWT_REFRESH_SECRET.startsWith('test-')) problems.push('JWT_REFRESH_SECRET');
  if (c.JWT_ACCESS_SECRET === c.JWT_REFRESH_SECRET) problems.push('JWT secrets identiques');
  if (c.CORS_ORIGINS.trim() === '*') problems.push('CORS_ORIGINS (liste explicite requise)');
  if (c.CORS_ORIGINS.split(',').some((o) => o.trim().startsWith('http://'))) problems.push('CORS_ORIGINS (HTTPS requis)');
  if (c.DATABASE_TLS_OPTIONAL !== 'true' && !databaseUsesTls(c.DATABASE_URL)) problems.push('DATABASE_URL (sslmode=require requis)');
  if (problems.length) throw new Error(`Configuration de production refusée : ${problems.join(', ')}`);
}
assertProductionConfig(config);

/** Vrai si l'URL PostgreSQL impose TLS, ou vise la machine locale (même hôte, pas de réseau). */
export function databaseUsesTls(url: string) {
  try {
    const u = new URL(url);
    if (['localhost', '127.0.0.1', '::1'].includes(u.hostname)) return true;
    return ['require', 'verify-ca', 'verify-full'].includes(u.searchParams.get('sslmode') ?? '');
  } catch {
    return false;
  }
}
