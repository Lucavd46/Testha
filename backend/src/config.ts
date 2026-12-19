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
});

const parsed = schema.safeParse(process.env);
if (!parsed.success) {
  // Ne jamais afficher les valeurs : seulement les noms de variables en erreur.
  const names = parsed.error.issues.map((i) => i.path.join('.')).join(', ');
  throw new Error(`Configuration invalide : ${names}`);
}

export const config = parsed.data;
process.env.TZ = config.TZ;

if (config.NODE_ENV === 'production') {
  if (/^0+$/.test(config.FIELD_ENCRYPTION_KEY) || config.JWT_ACCESS_SECRET.startsWith('change-me')) {
    throw new Error('Secrets par défaut interdits en production');
  }
}
