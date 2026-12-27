import { afterAll, vi } from 'vitest';

/**
 * Horloge des tests dont le scénario porte des dates écrites en dur (janvier 2027) : lundi 28 décembre 2026, 10 h à Paris.
 * Sans elle, ces tests échouent dès que la vraie date dépasse celle du scénario. L'heure continue d'avancer.
 * À importer en premier : `import './clock';`
 */
vi.useFakeTimers({ toFake: ['Date'], now: new Date('2026-12-28T10:00:00+01:00'), shouldAdvanceTime: true });
afterAll(() => { vi.useRealTimers(); });
