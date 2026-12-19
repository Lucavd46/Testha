import { describe, expect, it } from 'vitest';
import { assertProductionConfig, config } from '../src/config';

const prod = {
  ...config,
  NODE_ENV: 'production' as const,
  JWT_ACCESS_SECRET: 'a'.repeat(20) + 'x1',
  JWT_REFRESH_SECRET: 'b'.repeat(20) + 'y2',
  FIELD_ENCRYPTION_KEY: '3f'.repeat(32).replace(/^3f/, 'a1'),
  CORS_ORIGINS: 'https://app.exemple.fr',
};

describe('P0 — configuration de production', () => {
  it('accepte une configuration correcte', () => {
    expect(() => assertProductionConfig(prod)).not.toThrow();
  });
  it.each([
    ['secret de test', { JWT_ACCESS_SECRET: 'test-secret-1234567890' }],
    ['secrets identiques', { JWT_REFRESH_SECRET: prod.JWT_ACCESS_SECRET }],
    ['clé triviale', { FIELD_ENCRYPTION_KEY: '0'.repeat(64) }],
    ['CORS *', { CORS_ORIGINS: '*' }],
    ['CORS en HTTP', { CORS_ORIGINS: 'http://app.exemple.fr' }],
  ])('refuse : %s', (_, patch) => {
    expect(() => assertProductionConfig({ ...prod, ...patch })).toThrow(/Configuration de production refusée/);
  });
  it('ne s’applique pas hors production', () => {
    expect(() => assertProductionConfig({ ...prod, NODE_ENV: 'development', CORS_ORIGINS: '*' })).not.toThrow();
  });
});
