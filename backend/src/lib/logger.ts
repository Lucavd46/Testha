import pino from 'pino';

/**
 * Journalisation sans données sensibles : les en-têtes d'authentification,
 * mots de passe, jetons et contenus de profil/messages sont masqués.
 */
export const logger = pino({
  level: process.env.NODE_ENV === 'test' ? 'silent' : process.env.LOG_LEVEL ?? 'info',
  redact: {
    paths: [
      'req.headers.authorization',
      'req.headers.cookie',
      '*.password',
      '*.passwordHash',
      '*.refreshToken',
      '*.accessToken',
      '*.sensitive',
      '*.content',
    ],
    censor: '[masqué]',
  },
});

/** Adresse sans paramètres ni jeton : qui lit un journal ne doit pas pouvoir ouvrir une carte ou un planning partagé. */
export const loggedUrl = (url?: string) => url?.split('?')[0].replace(/^(\/+(?:p|s|api\/v1\/public\/[^/]+)\/+).+$/i, '$1[masqué]');
