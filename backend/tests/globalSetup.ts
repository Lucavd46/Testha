// Base de test dédiée : migrations appliquées sans réinitialisation, puis données de démo (idempotentes).
import { execSync } from 'node:child_process';

export default function setup() {
  const env = {
    ...process.env,
    DATABASE_URL: process.env.TEST_DATABASE_URL ?? 'postgresql://postgres:postgres@localhost:5432/unlimited_test',
    FIELD_ENCRYPTION_KEY: 'a'.repeat(64),
    TZ: 'Europe/Paris',
  };
  execSync('npx prisma migrate deploy', { env, stdio: 'pipe' });
  execSync('npx tsx prisma/seed.ts', { env, stdio: 'pipe' });
}
