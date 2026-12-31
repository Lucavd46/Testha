import { AsyncLocalStorage } from 'node:async_hooks';
import type { RequestHandler } from 'express';
import { config } from '../config';

const scope = new AsyncLocalStorage<boolean>();
export const nancyOnly = () => scope.getStore() === true;
export const realNancy = { isDemo: false, city: { equals: 'Nancy', mode: 'insensitive' as const } };

// En production, aucun paramètre client ne peut élargir le catalogue.
// Hors production, les scénarios historiques sans cet en-tête restent rejouables.
export const catalogue: RequestHandler = (req, res, next) => {
  const strict = config.NODE_ENV === 'production' || req.get('X-Seuil-Catalogue') === 'nancy-v1';
  res.vary('X-Seuil-Catalogue');
  if (strict) res.set('X-Seuil-Catalogue', 'nancy-v1').set('X-Seuil-Evidence', 'v1');
  scope.run(strict, () => next());
};

// Vérification après déchiffrement, sans modifier les plans ni les exports.
export function visiblePlan(plan: { content: unknown }) {
  if (!nancyOnly()) return true;
  const hasDemo = (v: unknown): boolean => {
    if (!v || typeof v !== 'object') return false;
    const record = v as Record<string, unknown>;
    return record.isDemo === true || Object.values(record).some(hasDemo);
  };
  return !hasDemo(plan.content);
}
