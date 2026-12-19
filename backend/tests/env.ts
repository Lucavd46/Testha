// Base de test dédiée : jamais la base de développement.
process.env.NODE_ENV = 'test';
process.env.DATABASE_URL = process.env.TEST_DATABASE_URL ?? 'postgresql://postgres:postgres@localhost:5432/unlimited_test';
process.env.JWT_ACCESS_SECRET ??= 'test-access-secret-0123456789abcdef0123';
process.env.JWT_REFRESH_SECRET ??= 'test-refresh-secret-0123456789abcdef012';
process.env.FIELD_ENCRYPTION_KEY = 'a'.repeat(64);
process.env.AI_PROVIDER = 'local';
process.env.TZ = 'Europe/Paris';
