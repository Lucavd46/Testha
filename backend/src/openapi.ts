import { z } from 'zod';
import { contributionSchema, reportSchema, reviewSchema, searchSchema } from './modules/places/routes';
import { loginSchema, refreshSchema, registerSchema } from './modules/auth/routes';
import { decisionSchema } from './modules/moderation/routes';
import { messageSchema } from './modules/assistant/routes';
import { journeySchema, obstacleSchema } from './modules/move/routes';
import { eventSchema, rangeSchema } from './modules/calendar/routes';
import { eventSearchSchema } from './modules/events/routes';
import { profileUpdateSchema } from './modules/profile/service';

/**
 * Spécification OpenAPI 3.1 de l'API UNLIMITED, servie sur GET /api/v1/openapi.json.
 * Les schémas de requête sont dérivés des schémas Zod réellement utilisés pour la validation ;
 * un test vérifie que chaque route Express est documentée ici (et inversement).
 */
type Json = Record<string, unknown>;
const js = (s: z.ZodType, io: 'input' | 'output' = 'input'): Json => {
  const out = z.toJSONSchema(s, { io, unrepresentable: 'any' }) as Json;
  delete out.$schema;
  return out;
};
const queryParams = (s: z.ZodObject) =>
  Object.entries((js(s).properties ?? {}) as Record<string, Json>).map(([name, schema]) => ({ name, in: 'query', required: false, schema }));

interface Op {
  tag: string;
  summary: string;
  body?: z.ZodType;
  query?: z.ZodObject;
  public?: boolean;
  moderator?: boolean;
  status?: number;
}

const uuid = { type: 'string', format: 'uuid' };
const err = { $ref: '#/components/responses/Error' };

export const OPERATIONS: Record<string, Op> = {
  'GET /health': { tag: 'Système', summary: 'État du service et de la base', public: true },
  'GET /api/v1/openapi.json': { tag: 'Système', summary: 'Cette spécification', public: true },
  'GET /api/v1/auth/config': { tag: 'Authentification', summary: 'Réglages publics de l’inscription (code d’invitation exigé pendant la bêta privée)', public: true },
  'POST /api/v1/auth/register': { tag: 'Authentification', summary: 'Créer un compte (acceptation de la politique de confidentialité requise ; code d’invitation si BETA_INVITE_CODE est défini)', body: registerSchema, public: true, status: 201 },
  'POST /api/v1/auth/login': { tag: 'Authentification', summary: 'Se connecter', body: loginSchema, public: true },
  'POST /api/v1/auth/refresh': { tag: 'Authentification', summary: 'Renouveler les jetons (rotation, détection de réutilisation)', body: refreshSchema, public: true },
  'POST /api/v1/auth/logout': { tag: 'Authentification', summary: 'Se déconnecter (révoque la session)', body: refreshSchema, public: true },
  'GET /api/v1/me/sessions': { tag: 'Compte', summary: 'Sessions actives (une par appareil)' },
  'DELETE /api/v1/me/sessions/{id}': { tag: 'Compte', summary: 'Révoquer une session', status: 204 },
  'POST /api/v1/me/sessions/revoke-others': { tag: 'Compte', summary: 'Déconnecter tous les autres appareils' },
  'POST /api/v1/me/password': { tag: 'Compte', summary: 'Changer de mot de passe (révoque les autres sessions)', status: 204 },
  'GET /api/v1/me/profile': { tag: 'Profil', summary: 'Profil complet (besoins déchiffrés pour le seul titulaire)' },
  'PATCH /api/v1/me/profile': { tag: 'Profil', summary: 'Mise à jour partielle : fuseau, besoins indispensables, mobilité, consentements…', body: profileUpdateSchema },
  'DELETE /api/v1/me/profile/sensitive': { tag: 'Profil', summary: 'Effacer toutes les informations sensibles' },
  'GET /api/v1/me/export': { tag: 'Profil', summary: 'Export RGPD de toutes les données personnelles' },
  'DELETE /api/v1/me': { tag: 'Profil', summary: 'Supprimer définitivement le compte (mot de passe requis)', status: 204 },
  'GET /api/v1/home': { tag: 'Accueil', summary: 'Tableau de bord personnalisé' },
  'GET /api/v1/places': { tag: 'Lieux', summary: 'Recherche de lieux (filtres, zone visible, pagination)', query: searchSchema },
  'GET /api/v1/places/{id}': { tag: 'Lieux', summary: 'Fiche d’un lieu avec Freedom Score expliqué' },
  'PUT /api/v1/places/{id}/review': { tag: 'Lieux', summary: 'Publier ou modifier mon avis', body: reviewSchema },
  'DELETE /api/v1/places/{id}/review': { tag: 'Lieux', summary: 'Supprimer mon avis', status: 204 },
  'POST /api/v1/places/{id}/reports': { tag: 'Lieux', summary: 'Signaler un problème d’accessibilité', body: reportSchema, status: 201 },
  'POST /api/v1/places/{id}/contributions': { tag: 'Lieux', summary: 'Proposer une information (appliquée après modération)', body: contributionSchema, status: 201 },
  'GET /api/v1/favorites': { tag: 'Lieux', summary: 'Mes lieux favoris' },
  'PUT /api/v1/favorites/{placeId}': { tag: 'Lieux', summary: 'Ajouter un favori', status: 204 },
  'DELETE /api/v1/favorites/{placeId}': { tag: 'Lieux', summary: 'Retirer un favori', status: 204 },
  'GET /api/v1/calendar': { tag: 'Planning', summary: 'Planning sur une période (événements, routines, conflits)', query: rangeSchema as unknown as z.ZodObject },
  'POST /api/v1/calendar': { tag: 'Planning', summary: 'Ajouter un événement', body: eventSchema, status: 201 },
  'PATCH /api/v1/calendar/{id}': { tag: 'Planning', summary: 'Modifier un événement (soins et aide humaine non déplaçables)' },
  'POST /api/v1/calendar/{id}/apply-slot': { tag: 'Planning', summary: 'Appliquer un créneau proposé (confirmation explicite)' },
  'DELETE /api/v1/calendar/{id}': { tag: 'Planning', summary: 'Supprimer un événement', status: 204 },
  'POST /api/v1/planner/plans': { tag: 'Freedom Planner', summary: 'Créer un plan depuis une envie ou un événement Freedom Night', status: 201 },
  'GET /api/v1/planner/plans': { tag: 'Freedom Planner', summary: 'Mes plans' },
  'GET /api/v1/planner/plans/{id}': { tag: 'Freedom Planner', summary: 'Détail d’un plan' },
  'POST /api/v1/planner/plans/{id}/replan': { tag: 'Freedom Planner', summary: 'Recalculer avec un autre lieu (verrou optimiste)' },
  'POST /api/v1/planner/plans/{id}/confirm': { tag: 'Freedom Planner', summary: 'Valider et ajouter au planning (sérialisé, recalcul avant écriture). Aucune réservation.' },
  'PUT /api/v1/planner/plans/{id}/checklist/{itemId}': { tag: 'Freedom Planner', summary: 'Cocher un élément de la checklist' },
  'POST /api/v1/planner/plans/{id}/cancel': { tag: 'Freedom Planner', summary: 'Annuler un plan' },
  'GET /api/v1/assistant/conversations': { tag: 'Freedom Copilot', summary: 'Historique des conversations' },
  'GET /api/v1/assistant/conversations/{id}': { tag: 'Freedom Copilot', summary: 'Messages d’une conversation' },
  'DELETE /api/v1/assistant/conversations/{id}': { tag: 'Freedom Copilot', summary: 'Supprimer une conversation', status: 204 },
  'DELETE /api/v1/assistant/conversations': { tag: 'Freedom Copilot', summary: 'Supprimer tout l’historique', status: 204 },
  'POST /api/v1/assistant/messages': { tag: 'Freedom Copilot', summary: 'Envoyer un message (outils métier typés, mode local par défaut)', body: messageSchema },
  'GET /api/v1/move/source': { tag: 'Freedom Move', summary: 'Source des horaires (validité, licence) et alternatives vérifiées' },
  'GET /api/v1/move/stops': { tag: 'Freedom Move', summary: 'Rechercher un arrêt STAN' },
  'POST /api/v1/move/journeys': { tag: 'Freedom Move', summary: 'Itinéraire calculé sur les horaires théoriques réels (accessibilité jamais supposée)', body: journeySchema },
  'GET /api/v1/move/obstacles': { tag: 'Freedom Move', summary: 'Obstacles publiés dans une zone (et les miens)' },
  'POST /api/v1/move/obstacles': { tag: 'Freedom Move', summary: 'Signaler un obstacle (publié après modération)', body: obstacleSchema, status: 201 },
  'POST /api/v1/move/obstacles/{id}/resolve': { tag: 'Freedom Move', summary: 'Déclarer levé / retirer mon signalement', status: 204 },
  'GET /api/v1/events': { tag: 'Freedom Night', summary: 'Rechercher des événements réels (artiste, ville, genre, dates, pagination)', query: eventSearchSchema },
  'GET /api/v1/events/facets': { tag: 'Freedom Night', summary: 'Villes et genres disponibles' },
  'GET /api/v1/events/favorites': { tag: 'Freedom Night', summary: 'Mes événements favoris' },
  'GET /api/v1/events/{id}': { tag: 'Freedom Night', summary: 'Fiche événement avec source officielle, contacts, accessibilité publiée' },
  'PUT /api/v1/events/{id}/favorite': { tag: 'Freedom Night', summary: 'Ajouter aux favoris', status: 204 },
  'DELETE /api/v1/events/{id}/favorite': { tag: 'Freedom Night', summary: 'Retirer des favoris', status: 204 },
  'GET /api/v1/moderation/contributions': { tag: 'Modération', summary: 'Contributions à traiter', moderator: true },
  'POST /api/v1/moderation/contributions/{id}/decision': { tag: 'Modération', summary: 'Approuver / rejeter une contribution', body: decisionSchema, moderator: true },
  'GET /api/v1/moderation/reports': { tag: 'Modération', summary: 'Signalements à traiter', moderator: true },
  'POST /api/v1/moderation/reports/{id}/decision': { tag: 'Modération', summary: 'Traiter un signalement', moderator: true },
  'GET /api/v1/moderation/obstacles': { tag: 'Modération', summary: 'Obstacles à traiter', moderator: true },
  'POST /api/v1/moderation/obstacles/{id}/decision': { tag: 'Modération', summary: 'Publier / rejeter un obstacle', body: decisionSchema, moderator: true },
};

let cached: Json | null = null;
export function openApiSpec(): Json {
  if (cached) return cached;
  const paths: Record<string, Record<string, Json>> = {};
  for (const [key, op] of Object.entries(OPERATIONS)) {
    const [method, p] = key.split(' ');
    const params = [...p.matchAll(/\{(\w+)\}/g)].map((m) => ({ name: m[1], in: 'path', required: true, schema: m[1] === 'itemId' ? { type: 'string' } : uuid }));
    const status = String(op.status ?? 200);
    paths[p] ??= {};
    paths[p][method.toLowerCase()] = {
      tags: [op.tag],
      summary: op.summary,
      operationId: `${method.toLowerCase()}${p.replace(/\/api\/v1/, '').replace(/[{}]/g, '').replace(/[^a-zA-Z0-9]+(.)?/g, (_m, c: string) => (c ? c.toUpperCase() : ''))}`,
      ...(op.public ? { security: [] } : {}),
      ...(params.length || op.query ? { parameters: [...params, ...(op.query ? queryParams(op.query) : [])] } : {}),
      ...(op.body ? { requestBody: { required: true, content: { 'application/json': { schema: js(op.body) } } } } : {}),
      responses: {
        [status]: status === '204' ? { description: 'Succès, sans contenu' } : { description: 'Succès', content: { 'application/json': { schema: { type: 'object' } } } },
        '400': err,
        ...(op.public ? {} : { '401': err }),
        ...(op.moderator ? { '403': err } : {}),
      },
      ...(op.moderator ? { 'x-required-role': 'MODERATOR' } : {}),
    };
  }
  cached = {
    openapi: '3.1.0',
    info: {
      title: 'UNLIMITED API',
      version: '2.0.0-p2',
      description:
        'API du compagnon d’autonomie UNLIMITED. Aucune réservation ni action externe n’est effectuée par l’API. Les données d’accessibilité, horaires et événements proviennent de sources citées ; rien n’est inventé.',
    },
    servers: [{ url: '/' }],
    security: [{ bearer: [] }],
    tags: [...new Set(Object.values(OPERATIONS).map((o) => o.tag))].map((name) => ({ name })),
    paths,
    components: {
      securitySchemes: { bearer: { type: 'http', scheme: 'bearer', bearerFormat: 'JWT' } },
      schemas: {
        Error: {
          type: 'object',
          required: ['error'],
          properties: { error: { type: 'object', required: ['code', 'message'], properties: { code: { type: 'string' }, message: { type: 'string' }, details: {} } } },
        },
      },
      responses: { Error: { description: 'Erreur', content: { 'application/json': { schema: { $ref: '#/components/schemas/Error' } } } } },
    },
  };
  return cached;
}
