import { z } from 'zod';
import { contributionSchema, reviewSchema, searchSchema } from './modules/places/routes';
import { loginSchema, refreshSchema, registerSchema, resetSchema } from './modules/auth/routes';
import { passwordChangeSchema } from './modules/auth/sessionRoutes';
import { feedbackSchema, feedbackStatusSchema, inboxQuery } from './modules/beta/service';
import { decisionSchema } from './modules/moderation/routes';
import { appealDecisionSchema, togetherDecisionSchema } from './modules/moderation/together';
import { historyQuery, liftSchema } from './modules/moderation/workspace';
import { textDecisionSchema } from './modules/moderation/texts';
import { appealSchema } from './modules/together/safety';
import { togetherProfileSchema, togetherDiscoverSchema, togetherTargetSchema, togetherReportSchema, togetherOutingSchema, togetherOutingDecisionSchema, togetherGroupSchema, togetherGroupOutingSchema, togetherRsvpSchema } from './modules/together/routes';
import { messageReportSchema as togetherMessageReportSchema, messageSchema as togetherMessageSchema, readSchema as togetherReadSchema, threadQuery as togetherThreadQuery } from './modules/together/core';
import {
  groupPreferencesSchema, groupSettingsSchema, notificationPrefsSchema, outingPlaceSchema, pollSchema, rideAnswerSchema, rideSchema, sharingSchema, taskActionSchema, taskSchema, voteSchema,
  outingChangeSchema,
} from './modules/together/groupLife';
import { linkJoinSchema, linkPreviewSchema, linkSchema } from './modules/together/links';
import { helpAnswerSchema, helpAskSchema, helpDaySchema, helpDecisionSchema, helpNeedSchema } from './modules/help/routes';
import { meetAlternativesSchema, meetAnswerSchema, meetChooseSchema, meetFeasibilitySchema, meetOptionSchema, meetPointSchema, meetPreviewSchema, meetSchema, memberRoleSchema } from './modules/together/meets';
import { costChangeSchema, costPreviewSchema, costPrivateSchema } from './modules/together/costs';
import { consultAnswerSchema, consultConfirmSchema, consultGuestsSchema, consultSchema } from './modules/together/consults';
import { pushDeviceSchema } from './modules/push/routes';
import { messageSchema } from './modules/assistant/routes';
import { journeySchema, obstacleSchema } from './modules/move/routes';
import { eventSchema, rangeSchema } from './modules/calendar/routes';
import { fallbackApplySchema, fallbackSchema } from './modules/planner/routes';
import { applySchema, remindersSchema, replanSchema, restoreSchema, startSchema, stepSchema } from './modules/outing/routes';
import { answerSchema, answerUpdateSchema } from './modules/planner/questions';
import { editActionsSchema, editApplySchema, editRevisionSchema, editSchema } from './modules/planner/edit/service';
import { dismissSchema, ideaCostsSchema, settingsSchema as ideaSettingsSchema } from './modules/ideas/notes';
import { changeSchema, tripSchema } from './modules/trips/service';
import { changeSchema as accessChangeSchema, viewQuery as accessQuery } from './modules/accesses/service';
import { breakdownQuery, changeSchema as equipmentChangeSchema, previewQuery as equipmentPreviewQuery, switchSchema as equipmentSwitchSchema } from './modules/equipment/service';
import { phrasesSchema } from './modules/phrases/routes';
import { changeSchema as requestChangeSchema, readSchema as requestReadSchema, requestSchema } from './modules/requests/service';
import { listQuery as homesQuery, readSchema as homeReadSchema } from './modules/homes/routes';
import { homeChangeSchema, homeSchema, searchChangeSchema as homeSearchChangeSchema, visitSchema as homeVisitSchema } from './modules/homes/service';
import { changeSchema as lodgingChangeSchema, lodgingSchema } from './modules/lodgings/service';
import { documentSchema } from './modules/trips/routes';
import { ideasSchema } from './modules/ideas/search';
import { spontaneousSchema } from './modules/ideas/spontaneous';
import { marginSchema, reviewSchema as outingReviewSchema, reviewSettingsSchema } from './modules/outing/reviews';
import { templateNameSchema, templateSchema } from './modules/outing/templates';
import { denialSchema, reportSchema } from './modules/places/reports';
import { outingIntentSchema } from './modules/planner/outingIntent';
import { outingCheckSchema, outingSaveSchema } from './modules/planner/outingCheck';
import { eventSearchSchema } from './modules/events/routes';
import { profileUpdateSchema } from './modules/profile/service';
import {
  absenceSchema,
  agendaRangeSchema,
  exceptionSchema,
  exportQuerySchema, itemExportSchema,
  helperSchema,
  importSchema,
  remindersRangeSchema,
  resolveSchema,
  routineSchema,
  scheduleShareSchema,
} from './modules/life/routes';
import { passShareSchema, previewSchema } from './modules/pass/routes';
import { passContentSchema } from './modules/pass/content';
import { caseItemSchema, caseItemUpdateSchema, depositSchema, pieceDatesSchema, pieceSchema, pieceUpdateSchema, pieceVersionSchema, slotSchema } from './modules/admin/pieces';
import { adminCaseSchema, adminCaseUpdateSchema, adminChecklistSchema, adminDeadlineSchema, adminDeadlineUpdateSchema, adminLetterSchema, adminNoteSchema, adminUpcomingSchema } from './modules/admin/routes';
import { briefingSchema, memorySchema, settingsSchema as copilotSettingsSchema } from './modules/copilot/service';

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
  'GET /api/v1/auth/config': { tag: 'Authentification', summary: 'Réglages publics de l’inscription (code d’invitation exigé pendant la bêta privée, âge minimal)', public: true },
  'GET /api/v1/auth/privacy': { tag: 'Authentification', summary: 'Information « Vos données » : texte provisoire, version et champs à compléter', public: true },
  'POST /api/v1/auth/password-reset': { tag: 'Authentification', summary: 'Mot de passe oublié : code à usage unique remis par l’équipe (réponse identique si le compte n’existe pas)', body: resetSchema, public: true, status: 204 },
  'POST /api/v1/auth/register': { tag: 'Authentification', summary: 'Créer un compte (information « Vos données » lue, âge minimal déclaré ; code d’invitation pendant la bêta privée)', body: registerSchema, public: true, status: 201 },
  'POST /api/v1/auth/login': { tag: 'Authentification', summary: 'Se connecter', body: loginSchema, public: true },
  'POST /api/v1/auth/refresh': { tag: 'Authentification', summary: 'Renouveler les jetons (rotation, détection de réutilisation)', body: refreshSchema, public: true },
  'POST /api/v1/auth/logout': { tag: 'Authentification', summary: 'Se déconnecter (révoque la session)', body: refreshSchema, public: true },
  'GET /api/v1/me/sessions': { tag: 'Compte', summary: 'Sessions actives (une par appareil)' },
  'DELETE /api/v1/me/sessions/{id}': { tag: 'Compte', summary: 'Révoquer une session', status: 204 },
  'POST /api/v1/me/sessions/revoke-others': { tag: 'Compte', summary: 'Déconnecter tous les autres appareils' },
  'POST /api/v1/me/password': { tag: 'Compte', summary: 'Changer de mot de passe (révoque les autres sessions)', body: passwordChangeSchema, status: 204 },
  'GET /api/v1/me/profile': { tag: 'Profil', summary: 'Profil complet (besoins déchiffrés pour le seul titulaire)' },
  'PATCH /api/v1/me/profile': { tag: 'Profil', summary: 'Mise à jour partielle : fuseau, besoins indispensables, mobilité, consentements…', body: profileUpdateSchema },
  'DELETE /api/v1/me/profile/sensitive': { tag: 'Profil', summary: 'Effacer toutes les informations sensibles et retirer l’accord qui les couvrait' },
  'GET /api/v1/me/consents/needs': { tag: 'Profil', summary: 'Texte et version de l’accord pour les besoins d’accessibilité' },
  'GET /api/v1/me/consents/history': { tag: 'Profil', summary: 'Historique de mes accords : type, version, donné ou retiré, date' },
  'DELETE /api/v1/me/consents/needs': { tag: 'Profil', summary: 'Retirer cet accord : besoins, déplacements, routines du profil et Freedom Pass effacés' },
  'GET /api/v1/me/push': { tag: 'Compte', summary: 'Notifications push : disponibles sur ce serveur ? actives pour cette session ?' },
  'PUT /api/v1/me/push': { tag: 'Compte', summary: 'Accepter les notifications push sur cet appareil (passent par Google, sans contenu personnel)', body: pushDeviceSchema, status: 204 },
  'DELETE /api/v1/me/push': { tag: 'Compte', summary: 'Arrêter les notifications push sur cet appareil', status: 204 },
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
  'POST /api/v1/planner/plans/{id}/fallbacks': { tag: 'Freedom Planner', summary: 'Un imprévu : solutions de repli tirées des données connues. Lecture seule.', body: fallbackSchema },
  'POST /api/v1/planner/plans/{id}/fallbacks/apply': { tag: 'Freedom Planner', summary: 'Choisir une solution de repli : crée un brouillon à relire. Le plan d’origine ne change qu’à la validation.', body: fallbackApplySchema, status: 201 },
  'POST /api/v1/planner/outing-intents': { tag: 'Freedom Planner', summary: 'Comprendre une envie : reformulation et trois choix au plus, point faible en premier. Lecture seule.', body: outingIntentSchema },
  'POST /api/v1/planner/outing-checks': { tag: 'Freedom Planner', summary: 'Vérifier une sortie porte à porte, aller et retour : jusqu’à trois propositions. Lecture seule.', body: outingCheckSchema },
  'POST /api/v1/planner/outing-checks/save': { tag: 'Freedom Planner', summary: 'Garder une proposition dans un brouillon à relire. Aucune réservation.', body: outingSaveSchema, status: 201 },
  'POST /api/v1/ideas/search': { tag: 'Idées de sortie', summary: 'Au plus trois sorties qui tiennent maintenant ou ce week-end, et ce que chaque filtre écarte. Lecture seule.', body: ideasSchema },
  'GET /api/v1/accesses/{placeId}': { tag: 'Freedom Move', summary: 'Portes d’un lieu, une par une, avec l’aller et le retour jugés séparément à leur heure', query: accessQuery },
  'POST /api/v1/accesses/{placeId}/changes': { tag: 'Freedom Move', summary: 'Noter une porte, un arrêt ou un chemin (privé, accord sur les besoins exigé)', query: accessQuery, body: accessChangeSchema },
  'DELETE /api/v1/accesses/{placeId}': { tag: 'Freedom Move', summary: 'Effacer mes notes d’accès pour ce lieu', status: 204 },
  'GET /api/v1/phrases': { tag: 'Profil', summary: 'Sauvegarde de mes phrases à montrer. Le téléphone garde aussi sa copie.' },
  'PUT /api/v1/phrases': { tag: 'Profil', summary: 'Sauvegarder mes phrases, dans leur ordre (accord sur les besoins exigé). Un conflit rend la copie actuelle.', body: phrasesSchema },
  'GET /api/v1/equipment': { tag: 'Profil', summary: 'Mes équipements, celui que j’utilise et mes listes de préparation' },
  'POST /api/v1/equipment/changes': { tag: 'Profil', summary: 'Noter un équipement, une liste, les distances d’une sortie ou une prise (privé, accord sur les besoins exigé)', body: equipmentChangeSchema },
  'GET /api/v1/equipment/preview': { tag: 'Profil', summary: 'Ce qu’un autre équipement changerait dans mes critères et mes plans à venir. N’enregistre rien.', query: equipmentPreviewQuery },
  'POST /api/v1/equipment/switch': { tag: 'Profil', summary: 'Utiliser cet équipement, après l’aperçu lu. Un plan validé n’est jamais réécrit.', body: equipmentSwitchSchema },
  'GET /api/v1/equipment/outings/{planId}': { tag: 'Profil', summary: 'Préparer une sortie : liste, distance connue et manquante, recharge documentée' },
  'GET /api/v1/equipment/breakdown': { tag: 'Profil', summary: 'En cas de panne : contacts enregistrés, fiche à relire, retours connus. Rien n’est envoyé.', query: breakdownQuery },
  'GET /api/v1/requests': { tag: 'Voyages', summary: 'Mes demandes de place PMR ou d’assistance, par plan ou par voyage' },
  'POST /api/v1/requests': { tag: 'Voyages', summary: 'Commencer un suivi (accord sur les besoins exigé). Rejouable avec le même clientId. Rien n’est envoyé.', body: requestSchema, status: 201 },
  'GET /api/v1/requests/{id}': { tag: 'Voyages', summary: 'État de chaque point, provenance, dépendances à relire et texte à envoyer soi-même' },
  'POST /api/v1/requests/{id}/read': { tag: 'Voyages', summary: 'Lire une réponse collée : propositions et passages justificatifs. N’enregistre rien ; le texte est une donnée non fiable.', body: requestReadSchema },
  'POST /api/v1/requests/{id}/changes': { tag: 'Voyages', summary: 'Modifier un suivi, déclarer un envoi, valider une réponse', body: requestChangeSchema },
  'DELETE /api/v1/requests/{id}': { tag: 'Voyages', summary: 'Supprimer un suivi et ses messages', status: 204 },
  'GET /api/v1/homes': { tag: 'Logement', summary: 'Mes logements comparés, avec les raisons de chaque exclusion. Un filtre de montant garde les montants incomplets.', query: homesQuery },
  'POST /api/v1/homes': { tag: 'Logement', summary: 'Ajouter un logement au carnet privé (accord sur les besoins exigé). Rejouable avec le même clientId.', body: homeSchema, status: 201 },
  'POST /api/v1/homes/read': { tag: 'Logement', summary: 'Lire une annonce collée : propositions à confirmer. Rien n’est enregistré, aucune adresse web n’est ouverte.', body: homeReadSchema },
  'GET /api/v1/homes/search': { tag: 'Logement', summary: 'Mes critères de recherche : budget, indispensables, destinations' },
  'POST /api/v1/homes/search/changes': { tag: 'Logement', summary: 'Modifier un critère de recherche', body: homeSearchChangeSchema },
  'GET /api/v1/homes/{id}': { tag: 'Logement', summary: 'Un logement : prix, accès, pièces, trajets, travaux et questions à poser' },
  'POST /api/v1/homes/{id}/changes': { tag: 'Logement', summary: 'Modifier un logement. Des travaux envisagés ne lèvent jamais un point bloquant.', body: homeChangeSchema },
  'POST /api/v1/homes/{id}/visits': { tag: 'Logement', summary: 'Ajouter les réponses d’une visite, une seule fois par visitId, même notées sans réseau', body: homeVisitSchema },
  'DELETE /api/v1/homes/{id}': { tag: 'Logement', summary: 'Supprimer un logement', status: 204 },
  'GET /api/v1/lodgings': { tag: 'Voyages', summary: 'Mes fiches de chambres, par lieu ou par voyage' },
  'POST /api/v1/lodgings': { tag: 'Voyages', summary: 'Créer une fiche d’hébergement (accord sur les besoins exigé). Rejouable avec le même clientId.', body: lodgingSchema, status: 201 },
  'GET /api/v1/lodgings/{id}': { tag: 'Voyages', summary: 'Comparaison ligne par ligne des chambres, avec provenance, inconnues et questions à poser' },
  'POST /api/v1/lodgings/{id}/changes': { tag: 'Voyages', summary: 'Modifier une fiche. Changer de chambre rouvre la vérification de la chambre, pas celle de l’immeuble.', body: lodgingChangeSchema },
  'DELETE /api/v1/lodgings/{id}': { tag: 'Voyages', summary: 'Supprimer une fiche', status: 204 },
  'GET /api/v1/trips': { tag: 'Voyages', summary: 'Mes voyages de plusieurs jours' },
  'POST /api/v1/trips': { tag: 'Voyages', summary: 'Créer un voyage, vide ou à partir d’un plan. Rejouable avec le même clientId.', body: tripSchema, status: 201 },
  'GET /api/v1/trips/{id}': { tag: 'Voyages', summary: 'Journées, trajets, nuits et problèmes ; références masquées' },
  'DELETE /api/v1/trips/{id}': { tag: 'Voyages', summary: 'Supprimer le voyage, ses pièces et ses étapes du planning', status: 204 },
  'POST /api/v1/trips/{id}/changes': { tag: 'Voyages', summary: 'Aperçu d’un changement (conflits nouveaux et réglés), puis enregistrement si `apply`. Un billet n’est jamais modifié.', body: changeSchema },
  'GET /api/v1/trips/{id}/dossier': { tag: 'Voyages', summary: 'Dossier complet pour l’appareil, références comprises' },
  'GET /api/v1/trips/{id}/summary': { tag: 'Voyages', summary: 'Texte à partager : sans référence, note ni pièce ; adresses, contacts et aides sur demande' },
  'GET /api/v1/trips/{id}/late-arrival/{itemId}': { tag: 'Voyages', summary: 'Brouillon de demande d’arrivée tardive. Rien n’est envoyé.' },
  'POST /api/v1/trips/{id}/documents': { tag: 'Voyages', summary: 'Ajouter un billet (PDF, JPEG ou PNG, 2 Mo), chiffré', body: documentSchema, status: 201 },
  'GET /api/v1/trips/{id}/documents/{docId}': { tag: 'Voyages', summary: 'Lire une pièce' },
  'DELETE /api/v1/trips/{id}/documents/{docId}': { tag: 'Voyages', summary: 'Retirer une pièce', status: 204 },
  'POST /api/v1/ideas/spontaneous': { tag: 'Idées de sortie', summary: 'J’ai un temps limité : temps restant sur place, options, retours à vérifier, exclusions et changement unique qui débloque. Lecture seule, aucune position.', body: spontaneousSchema },
  'GET /api/v1/ideas/settings': { tag: 'Idées de sortie', summary: 'Budget, durée de trajet acceptée et prix habituels (centimes)' },
  'PUT /api/v1/ideas/settings': { tag: 'Idées de sortie', summary: 'Enregistrer ces réglages. Un prix null est inconnu, jamais zéro.', body: ideaSettingsSchema },
  'PUT /api/v1/ideas/costs': { tag: 'Idées de sortie', summary: 'Noter ses prix pour une idée', body: ideaCostsSchema, status: 204 },
  'GET /api/v1/ideas/dismissed': { tag: 'Idées de sortie', summary: 'Idées écartées et leurs raisons' },
  'PUT /api/v1/ideas/dismissed': { tag: 'Idées de sortie', summary: 'Écarter une idée ou changer la raison', body: dismissSchema, status: 204 },
  'DELETE /api/v1/ideas/dismissed/{key}': { tag: 'Idées de sortie', summary: 'Reprendre une idée écartée', status: 204 },
  'POST /api/v1/places/{id}/reports/preview': { tag: 'Lieux', summary: 'Aperçu expurgé d’un signalement : ce qui sera publié, et ce qui est retiré. Rien n’est enregistré.', body: reportSchema },
  'POST /api/v1/places/reports/{id}/resolve': { tag: 'Lieux', summary: 'Dire que le problème que j’ai signalé est réglé', status: 204 },
  'POST /api/v1/places/reports/{id}/appeal': { tag: 'Lieux', summary: 'Contester une fois un refus ; une autre personne relit', status: 204 },
  'DELETE /api/v1/places/reports/{id}': { tag: 'Lieux', summary: 'Retirer mon signalement', status: 204 },
  'PUT /api/v1/places/reports/{id}/denial': { tag: 'Lieux', summary: 'Je n’ai pas vu ce problème : l’information devient incertaine', body: denialSchema, status: 204 },
  'DELETE /api/v1/places/reports/{id}/denial': { tag: 'Lieux', summary: 'Retirer mon avis contraire', status: 204 },
  'PUT /api/v1/move/obstacles/{id}/denial': { tag: 'Freedom Move', summary: 'Je n’ai pas vu cet obstacle : l’information devient incertaine', body: denialSchema, status: 204 },
  'DELETE /api/v1/move/obstacles/{id}/denial': { tag: 'Freedom Move', summary: 'Retirer mon avis contraire', status: 204 },
  'GET /api/v1/outing-reviews': { tag: 'Bilans privés', summary: 'Mes bilans de sortie, visibles par moi seul·e' },
  'GET /api/v1/outing-reviews/pending': { tag: 'Bilans privés', summary: 'Sortie récente sans bilan, ou null' },
  'GET /api/v1/outing-reviews/settings': { tag: 'Bilans privés', summary: 'Demander un bilan, accord et marge personnelle avec son explication' },
  'PUT /api/v1/outing-reviews/settings': { tag: 'Bilans privés', summary: 'Ne plus demander ; donner ou retirer l’accord pour la marge', body: reviewSettingsSchema },
  'POST /api/v1/outing-reviews/margin': { tag: 'Bilans privés', summary: 'Accepter la marge proposée', body: marginSchema },
  'DELETE /api/v1/outing-reviews/margin': { tag: 'Bilans privés', summary: 'Remettre la marge à zéro' },
  'GET /api/v1/outing-reviews/{planId}': { tag: 'Bilans privés', summary: 'Bilan d’une sortie terminée' },
  'PUT /api/v1/outing-reviews/{planId}': { tag: 'Bilans privés', summary: 'Garder mon bilan ; chaque réponse est facultative', body: outingReviewSchema },
  'POST /api/v1/outing-reviews/{planId}/skip': { tag: 'Bilans privés', summary: 'Pas de bilan pour cette sortie', status: 204 },
  'DELETE /api/v1/outing-reviews/{planId}': { tag: 'Bilans privés', summary: 'Effacer mon bilan', status: 204 },
  'GET /api/v1/outing-templates': { tag: 'Modèles de sortie', summary: 'Mes modèles personnels' },
  'GET /api/v1/outing-templates/from-plan/{id}': { tag: 'Modèles de sortie', summary: 'Refaire cette sortie : préférences reprises, date à choisir, tout le reste à recalculer' },
  'POST /api/v1/outing-templates': { tag: 'Modèles de sortie', summary: 'Garder une sortie comme modèle', body: templateSchema, status: 201 },
  'PATCH /api/v1/outing-templates/{id}': { tag: 'Modèles de sortie', summary: 'Renommer un modèle', body: templateNameSchema },
  'DELETE /api/v1/outing-templates/{id}': { tag: 'Modèles de sortie', summary: 'Effacer un modèle', status: 204 },
  'POST /api/v1/outing-sessions': { tag: 'En sortie', summary: 'Lancer une sortie validée, le jour même (rejouable)', body: startSchema, status: 201 },
  'GET /api/v1/outing-sessions/current': { tag: 'En sortie', summary: 'Sortie en cours, ou null' },
  'GET /api/v1/outing-sessions/{id}': { tag: 'En sortie', summary: 'Déroulé, étape actuelle, marge de retour, versions précédentes' },
  'PUT /api/v1/outing-sessions/{id}/step': { tag: 'En sortie', summary: 'Avancer ou revenir d’une étape (dit par la personne, sans GPS)', body: stepSchema },
  'POST /api/v1/outing-sessions/{id}/replan': { tag: 'En sortie', summary: 'Un imprévu : propositions pour la suite, sans rien changer', body: replanSchema },
  'POST /api/v1/outing-sessions/{id}/apply': { tag: 'En sortie', summary: 'Retenir une proposition ; deux appuis ne créent qu’une révision', body: applySchema },
  'POST /api/v1/outing-sessions/{id}/restore': { tag: 'En sortie', summary: 'Reprendre une version précédente, si elle est encore possible', body: restoreSchema },
  'PUT /api/v1/outing-sessions/{id}/reminders': { tag: 'En sortie', summary: 'Rappels locaux des échéances calculées', body: remindersSchema },
  'POST /api/v1/outing-sessions/{id}/end': { tag: 'En sortie', summary: 'Terminer : versions, propositions et rappels effacés' },
  'GET /api/v1/planner/plans/{id}/edit': { tag: 'Modifier un plan', summary: 'Modification en préparation et son aperçu avant/après, ou null. Lecture seule.' },
  'POST /api/v1/planner/plans/{id}/edit': { tag: 'Modifier un plan', summary: 'Ajouter une étape à l’aperçu (jour, heure, lieu, ami·e·s, départ, transport, champ gardé). Ni le plan ni le planning ne changent.', body: editSchema },
  'POST /api/v1/planner/plans/{id}/edit/actions': { tag: 'Modifier un plan', summary: 'Cocher ou décocher des actions de l’aperçu : tout est recalculé, rien n’est appliqué', body: editActionsSchema },
  'DELETE /api/v1/planner/plans/{id}/edit/message': { tag: 'Modifier un plan', summary: 'Écarter le message préparé pour le groupe. Aucun message n’est envoyé par cette API.', status: 204 },
  'POST /api/v1/planner/plans/{id}/edit/undo': { tag: 'Modifier un plan', summary: 'Annuler la dernière étape, ou proposer le retour à la version précédente', body: editRevisionSchema },
  'POST /api/v1/planner/plans/{id}/edit/rebase': { tag: 'Modifier un plan', summary: 'Recalculer les mêmes étapes sur le plan actuel, après un aperçu obsolète' },
  'POST /api/v1/planner/plans/{id}/edit/apply': { tag: 'Modifier un plan', summary: 'Appliquer l’aperçu relu au brouillon. Rejouable sans doublon ; refusé (409) si le plan ou l’aperçu a changé.', body: editApplySchema },
  'DELETE /api/v1/planner/plans/{id}/edit': { tag: 'Modifier un plan', summary: 'Abandonner la modification en préparation', status: 204 },
  'GET /api/v1/planner/plans/{id}/questions': { tag: 'Freedom Planner', summary: 'Que demander au lieu : trois questions prioritaires, texte à relire, notes privées' },
  'POST /api/v1/planner/plans/{id}/answers': { tag: 'Freedom Planner', summary: 'Noter une question posée ou une réponse obtenue (privé, daté, à durée limitée)', body: answerSchema, status: 201 },
  'PUT /api/v1/planner/plans/{id}/answers/{answerId}': { tag: 'Freedom Planner', summary: 'Modifier une note privée', body: answerUpdateSchema },
  'DELETE /api/v1/planner/plans/{id}/answers/{answerId}': { tag: 'Freedom Planner', summary: 'Supprimer une note privée : le point redevient à confirmer' },
  'PUT /api/v1/planner/plans/{id}/checklist/{itemId}': { tag: 'Freedom Planner', summary: 'Cocher un élément de la checklist' },
  'POST /api/v1/planner/plans/{id}/cancel': { tag: 'Freedom Planner', summary: 'Annuler un plan ; `helpLeft` liste les aides encore prévues pour cette sortie, jamais annulées automatiquement' },
  'GET /api/v1/assistant/conversations': { tag: 'Freedom Copilot', summary: 'Historique des conversations' },
  'GET /api/v1/assistant/conversations/{id}': { tag: 'Freedom Copilot', summary: 'Messages d’une conversation' },
  'DELETE /api/v1/assistant/conversations/{id}': { tag: 'Freedom Copilot', summary: 'Supprimer une conversation', status: 204 },
  'DELETE /api/v1/assistant/conversations': { tag: 'Freedom Copilot', summary: 'Supprimer tout l’historique', status: 204 },
  'POST /api/v1/assistant/messages': { tag: 'Freedom Copilot', summary: 'Envoyer un message (outils métier typés, mode local par défaut)', body: messageSchema },
  'GET /api/v1/move/source': { tag: 'Freedom Move', summary: 'Source des horaires (validité, licence) et alternatives vérifiées' },
  'GET /api/v1/move/stops': { tag: 'Freedom Move', summary: 'Rechercher un arrêt dans les réseaux disponibles (STAN, TCL…)' },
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
  // ── Phase 3 : Freedom Life ──
  'GET /api/v1/life/agenda': { tag: 'Freedom Life', summary: 'Agenda jour / semaine / mois : événements, routines, préparations, conflits et points d’attention', query: agendaRangeSchema as unknown as z.ZodObject },
  'GET /api/v1/life/day': { tag: 'Freedom Life', summary: 'Résumé intelligent d’une journée (calcul local, aucune donnée inventée)' },
  'GET /api/v1/life/reminders': { tag: 'Freedom Life', summary: 'Rappels à programmer localement sur l’appareil (14 jours max)', query: remindersRangeSchema as unknown as z.ZodObject },
  'POST /api/v1/life/resolve': { tag: 'Freedom Life', summary: 'Appliquer une résolution de conflit (jamais sur un soin, une aide humaine ou un élément fixe)', body: resolveSchema },
  'GET /api/v1/life/help': { tag: 'Aide humaine', summary: 'Mes besoins d’aide sur cinq semaines, avec les trous de couverture et les chevauchements' },
  'POST /api/v1/life/help': { tag: 'Aide humaine', summary: 'Noter une aide déjà convenue, ou préparer un besoin à demander ; personne n’est contacté', body: helpNeedSchema, status: 201 },
  'GET /api/v1/life/help/{id}': { tag: 'Aide humaine', summary: 'Un besoin, ses dates, ses demandes et propositions' },
  'PUT /api/v1/life/help/{id}': { tag: 'Aide humaine', summary: 'Modifier un besoin ; un nouvel horaire ou une nouvelle tâche demande une nouvelle réponse', body: helpNeedSchema },
  'DELETE /api/v1/life/help/{id}': { tag: 'Aide humaine', summary: 'Supprimer un besoin et ses demandes', status: 204 },
  'PUT /api/v1/life/help/{id}/days/{date}': { tag: 'Aide humaine', summary: 'Changer une seule date : annuler, déplacer, noter un remplaçant ou une absence', body: helpDaySchema },
  'DELETE /api/v1/life/help/{id}/days/{date}': { tag: 'Aide humaine', summary: 'Revenir à l’horaire habituel pour cette date' },
  'POST /api/v1/together/help/asks/preview': { tag: 'Aide humaine', summary: 'Aperçu : exactement ce que lira la personne, rien n’est envoyé', body: helpAskSchema },
  'POST /api/v1/together/help/asks': { tag: 'Aide humaine', summary: 'Demander à une seule personne de ses contacts', body: helpAskSchema, status: 201 },
  'POST /api/v1/together/help/asks/{id}/decision': { tag: 'Aide humaine', summary: 'Accepter l’horaire proposé, ou garder le sien et redemander', body: helpDecisionSchema, status: 204 },
  'DELETE /api/v1/together/help/asks/{id}': { tag: 'Aide humaine', summary: 'Retirer une demande et l’accès de la personne', status: 204 },
  'GET /api/v1/together/help/received': { tag: 'Aide humaine', summary: 'Demandes reçues et aides que j’apporte' },
  'GET /api/v1/together/help/received/{id}': { tag: 'Aide humaine', summary: 'Une demande reçue, avec ce que j’ai déjà à ces heures (pour moi seul)' },
  'POST /api/v1/together/help/received/{id}/answer': { tag: 'Aide humaine', summary: 'Accepter, décliner, proposer un autre horaire ou se désister', body: helpAnswerSchema },
  'GET /api/v1/life/routines': { tag: 'Freedom Life', summary: 'Routines récurrentes et leurs exceptions' },
  'POST /api/v1/life/routines': { tag: 'Freedom Life', summary: 'Créer une routine récurrente (quotidienne, hebdomadaire, mensuelle)', body: routineSchema, status: 201 },
  'PATCH /api/v1/life/routines/{id}': { tag: 'Freedom Life', summary: 'Modifier une routine (soin prescrit : confirmation ?confirm=prescribed exigée)' },
  'DELETE /api/v1/life/routines/{id}': { tag: 'Freedom Life', summary: 'Supprimer une routine (soin prescrit : confirmation exigée)', status: 204 },
  'PUT /api/v1/life/routines/{id}/exceptions/{date}': { tag: 'Freedom Life', summary: 'Annuler ou déplacer une occurrence', body: exceptionSchema },
  'DELETE /api/v1/life/routines/{id}/exceptions/{date}': { tag: 'Freedom Life', summary: 'Retirer une exception', status: 204 },
  'GET /api/v1/life/helpers': { tag: 'Freedom Life', summary: 'Aides humaines et accompagnateurs (disponibilités déclarées)' },
  'POST /api/v1/life/helpers': { tag: 'Freedom Life', summary: 'Ajouter une aide humaine ou un accompagnateur', body: helperSchema, status: 201 },
  'PATCH /api/v1/life/helpers/{id}': { tag: 'Freedom Life', summary: 'Modifier une personne et ses disponibilités' },
  'DELETE /api/v1/life/helpers/{id}': { tag: 'Freedom Life', summary: 'Supprimer une personne', status: 204 },
  'POST /api/v1/life/helpers/{id}/absences': { tag: 'Freedom Life', summary: 'Déclarer une absence', body: absenceSchema, status: 201 },
  'DELETE /api/v1/life/helpers/{id}/absences/{absenceId}': { tag: 'Freedom Life', summary: 'Retirer une absence', status: 204 },
  'GET /api/v1/life/export.ics': { tag: 'Freedom Life', summary: 'Exporter le planning au format iCalendar', query: exportQuerySchema },
  'GET /api/v1/life/next-steps': { tag: 'Freedom Life', summary: 'Prochaines étapes des sept jours, pour le widget Android' },
  'POST /api/v1/life/export/item': { tag: 'Freedom Life', summary: 'Copier un seul élément vers un autre agenda : texte exact montré avant, identifiant stable', body: itemExportSchema },
  'POST /api/v1/life/import/ics': { tag: 'Freedom Life', summary: 'Importer un fichier iCalendar (aperçu par défaut, événements ponctuels)', body: importSchema },
  'GET /api/v1/life/shares': { tag: 'Freedom Life', summary: 'Mes partages de planning et abonnements' },
  'POST /api/v1/life/shares': { tag: 'Freedom Life', summary: 'Partager sélectivement le planning ou créer un abonnement iCalendar (expiration obligatoire)', body: scheduleShareSchema, status: 201 },
  'DELETE /api/v1/life/shares/{id}': { tag: 'Freedom Life', summary: 'Révoquer immédiatement un partage', status: 204 },
  // ── Phase 3 : Freedom Pass ──
  'GET /api/v1/pass': { tag: 'Freedom Pass', summary: 'Ma carte de besoins (et avertissements de contenu sensible)' },
  'PUT /api/v1/pass': { tag: 'Freedom Pass', summary: 'Enregistrer ma carte (rédigée par moi, rien de copié automatiquement)', body: passContentSchema },
  'DELETE /api/v1/pass': { tag: 'Freedom Pass', summary: 'Supprimer ma carte et révoquer tous ses partages', status: 204 },
  'GET /api/v1/pass/suggestions': { tag: 'Freedom Pass', summary: 'Suggestions issues du profil (jamais appliquées sans accord)' },
  'POST /api/v1/pass/preview': { tag: 'Freedom Pass', summary: 'Aperçu exact de ce qui sera partagé', body: previewSchema },
  'GET /api/v1/pass/shares': { tag: 'Freedom Pass', summary: 'Mes QR codes temporaires (état, expiration, consultations)' },
  'POST /api/v1/pass/shares': { tag: 'Freedom Pass', summary: 'Créer un QR code temporaire pour les rubriques choisies', body: passShareSchema, status: 201 },
  'DELETE /api/v1/pass/shares/{id}': { tag: 'Freedom Pass', summary: 'Révoquer immédiatement un QR code', status: 204 },
  'GET /api/v1/together': { tag: 'Freedom Together', summary: 'Profil social, contacts, invitations et blocages personnels' },
  'PUT /api/v1/together/me': { tag: 'Freedom Together', summary: 'Créer ou modifier le profil communautaire volontaire', body: togetherProfileSchema },
  'DELETE /api/v1/together/me': { tag: 'Freedom Together', summary: 'Retirer le profil communautaire et ses relations', status: 204 },
  'GET /api/v1/together/discover': { tag: 'Freedom Together', summary: 'Annuaire des profils ayant choisi de s’afficher', query: togetherDiscoverSchema },
  'POST /api/v1/together/invitations': { tag: 'Freedom Together', summary: 'Envoyer une invitation sans acceptation automatique', body: togetherTargetSchema, status: 204 },
  'POST /api/v1/together/connections/{id}/accept': { tag: 'Freedom Together', summary: 'Accepter une invitation reçue', status: 204 },
  'DELETE /api/v1/together/connections/{id}': { tag: 'Freedom Together', summary: 'Refuser ou annuler une demande ou retirer un contact', status: 204 },
  'PUT /api/v1/together/blocks': { tag: 'Freedom Together', summary: 'Bloquer un compte et supprimer la relation', body: togetherTargetSchema, status: 204 },
  'DELETE /api/v1/together/blocks/{id}': { tag: 'Freedom Together', summary: 'Débloquer un compte sans restaurer la relation', status: 204 },
  'POST /api/v1/together/reports': { tag: 'Freedom Together', summary: 'Signaler un comportement à la modération', body: togetherReportSchema, status: 204 },
  'GET /api/v1/together/connections/{id}/thread': { tag: 'Freedom Together', summary: 'Conversation privée paginée et propositions de sortie', query: togetherThreadQuery },
  'POST /api/v1/together/connections/{id}/messages': { tag: 'Freedom Together', summary: 'Envoyer un message privé idempotent', body: togetherMessageSchema },
  'DELETE /api/v1/together/connections/{id}/messages/{messageId}': { tag: 'Freedom Together', summary: 'Supprimer un message dont je suis auteur', status: 204 },
  'POST /api/v1/together/connections/{id}/messages/{messageId}/report': { tag: 'Freedom Together', summary: 'Transmettre explicitement un message reçu à la modération', body: togetherMessageReportSchema, status: 204 },
  'POST /api/v1/together/connections/{id}/outings': { tag: 'Freedom Together', summary: 'Proposer une sortie sans modifier les plannings', body: togetherOutingSchema },
  'POST /api/v1/together/connections/{id}/outings/{outingId}/decision': { tag: 'Freedom Together', summary: 'Accepter, refuser ou annuler une sortie', body: togetherOutingDecisionSchema },
  'DELETE /api/v1/together/connections/{id}/outings/{outingId}': { tag: 'Freedom Together', summary: 'Supprimer ma proposition terminée ou annulée', status: 204 },
  'GET /api/v1/together/groups': { tag: 'Freedom Together', summary: 'Mes groupes privés et invitations' },
  'POST /api/v1/together/groups': { tag: 'Freedom Together', summary: 'Créer un groupe privé', body: togetherGroupSchema },
  'GET /api/v1/together/groups/{id}': { tag: 'Freedom Together', summary: 'Groupe privé ou aperçu d’invitation' },
  'POST /api/v1/together/groups/{id}/invitations': { tag: 'Freedom Together', summary: 'Inviter un contact accepté', body: togetherTargetSchema, status: 204 },
  'POST /api/v1/together/groups/{id}/accept': { tag: 'Freedom Together', summary: 'Accepter l’invitation au groupe', status: 204 },
  'DELETE /api/v1/together/groups/{id}/membership': { tag: 'Freedom Together', summary: 'Refuser ou quitter le groupe', status: 204 },
  'DELETE /api/v1/together/groups/{id}/members/{memberId}': { tag: 'Freedom Together', summary: 'Retirer un membre ou une invitation (propriétaire)', status: 204 },
  'DELETE /api/v1/together/groups/{id}': { tag: 'Freedom Together', summary: 'Supprimer le groupe (propriétaire)', status: 204 },
  'POST /api/v1/together/groups/{id}/outings': { tag: 'Freedom Together', summary: 'Proposer une sortie collective (organisateur, ou membre si le groupe l’autorise), avec un lieu de l’annuaire facultatif', body: togetherGroupOutingSchema },
  'PUT /api/v1/together/groups/{id}/outings/{outingId}/rsvp': { tag: 'Freedom Together', summary: 'Répondre personnellement à la sortie', body: togetherRsvpSchema, status: 204 },
  'POST /api/v1/together/groups/{id}/outings/{outingId}/cancel': { tag: 'Freedom Together', summary: 'Annuler une sortie collective (organisateur ou auteur)', status: 204 },
  'DELETE /api/v1/together/groups/{id}/outings/{outingId}': { tag: 'Freedom Together', summary: 'Supprimer une sortie passée ou annulée (organisateur ou auteur)', status: 204 },
  'POST /api/v1/together/connections/{id}/read': { tag: 'Freedom Together', summary: 'Marquer une conversation comme lue (repère personnel, jamais montré)', body: togetherReadSchema, status: 204 },
  'GET /api/v1/together/activity': { tag: 'Freedom Together', summary: 'Ce qui m’attend selon mes préférences, sans extrait de message' },
  'GET /api/v1/together/notifications': { tag: 'Freedom Together', summary: 'Mes préférences de notification' },
  'PUT /api/v1/together/notifications': { tag: 'Freedom Together', summary: 'Modifier mes préférences de notification et heures calmes', body: notificationPrefsSchema },
  'PUT /api/v1/together/groups/{id}/settings': { tag: 'Freedom Together', summary: 'Autoriser les membres à proposer des sorties (propriétaire)', body: groupSettingsSchema, status: 204 },
  'PUT /api/v1/together/groups/{id}/preferences': { tag: 'Freedom Together', summary: 'Mes réglages dans ce groupe : sourdine, montrer mon pseudo parmi les personnes qui viennent', body: groupPreferencesSchema, status: 204 },
  'GET /api/v1/together/groups/{id}/messages': { tag: 'Freedom Together', summary: 'Discussion du groupe depuis mon arrivée, paginée', query: togetherThreadQuery },
  'POST /api/v1/together/groups/{id}/messages': { tag: 'Freedom Together', summary: 'Écrire au groupe (idempotent)', body: togetherMessageSchema },
  'POST /api/v1/together/groups/{id}/read': { tag: 'Freedom Together', summary: 'Marquer la discussion comme lue (repère personnel)', body: togetherReadSchema, status: 204 },
  'DELETE /api/v1/together/groups/{id}/messages/{messageId}': { tag: 'Freedom Together', summary: 'Supprimer mon message (ou tout message, propriétaire)', status: 204 },
  'POST /api/v1/together/groups/{id}/messages/{messageId}/report': { tag: 'Freedom Together', summary: 'Transmettre explicitement un message du groupe à la modération', body: togetherMessageReportSchema, status: 204 },
  'GET /api/v1/together/groups/{id}/polls': { tag: 'Freedom Together', summary: 'Sondages du groupe : totaux et mes votes' },
  'POST /api/v1/together/groups/{id}/polls': { tag: 'Freedom Together', summary: 'Créer un sondage d’activité, de lieu ou de date', body: pollSchema },
  'PUT /api/v1/together/groups/{id}/polls/{pollId}/vote': { tag: 'Freedom Together', summary: 'Voter, changer ou retirer mon vote', body: voteSchema, status: 204 },
  'POST /api/v1/together/groups/{id}/polls/{pollId}/close': { tag: 'Freedom Together', summary: 'Terminer un sondage (auteur ou propriétaire)', status: 204 },
  'DELETE /api/v1/together/groups/{id}/polls/{pollId}': { tag: 'Freedom Together', summary: 'Supprimer un sondage (auteur ou propriétaire)', status: 204 },
  'GET /api/v1/together/groups/{id}/outings/{outingId}': { tag: 'Freedom Together', summary: 'Organisation d’une sortie : accessibilité du lieu, tâches et trajets' },
  'PUT /api/v1/together/groups/{id}/outings/{outingId}/place': { tag: 'Freedom Together', summary: 'Relier la sortie à un lieu de l’annuaire (organisateur ou auteur)', body: outingPlaceSchema, status: 204 },
  'POST /api/v1/together/groups/{id}/outings/{outingId}/tasks': { tag: 'Freedom Together', summary: 'Ajouter une tâche d’organisation', body: taskSchema },
  'PUT /api/v1/together/groups/{id}/outings/{outingId}/tasks/{taskId}': { tag: 'Freedom Together', summary: 'Prendre, rendre ou terminer une tâche, pour soi seulement', body: taskActionSchema, status: 204 },
  'DELETE /api/v1/together/groups/{id}/outings/{outingId}/tasks/{taskId}': { tag: 'Freedom Together', summary: 'Supprimer une tâche (auteur ou propriétaire)', status: 204 },
  'PUT /api/v1/together/groups/{id}/outings/{outingId}/ride': { tag: 'Freedom Together', summary: 'Proposer ou rechercher un trajet, volontairement', body: rideSchema, status: 204 },
  'DELETE /api/v1/together/groups/{id}/outings/{outingId}/ride': { tag: 'Freedom Together', summary: 'Retirer mon trajet', status: 204 },
  'POST /api/v1/together/groups/{id}/outings/{outingId}/rides/{rideId}/request': { tag: 'Freedom Together', summary: 'Demander à rejoindre un trajet ou proposer son aide', status: 204 },
  'DELETE /api/v1/together/groups/{id}/outings/{outingId}/rides/{rideId}/request': { tag: 'Freedom Together', summary: 'Retirer ma demande de trajet', status: 204 },
  'PUT /api/v1/together/groups/{id}/outings/{outingId}/rides/{rideId}/requests/{requestId}': { tag: 'Freedom Together', summary: 'Accepter ou refuser une demande sur mon trajet', body: rideAnswerSchema, status: 204 },
  'PUT /api/v1/together/groups/{id}/sharing': { tag: 'Freedom Together', summary: 'Choisir ce que je partage avec ce groupe (accord explicite)', body: sharingSchema, status: 204 },
  'DELETE /api/v1/together/groups/{id}/sharing': { tag: 'Freedom Together', summary: 'Retirer tout ce que je partage avec ce groupe', status: 204 },
  'GET /api/v1/together/rules': { tag: 'Freedom Together', summary: 'Règles de la communauté et leur version' },
  'GET /api/v1/together/sanctions': { tag: 'Freedom Together', summary: 'Mes mesures de modération : motif, durée et recours' },
  'POST /api/v1/together/sanctions/{id}/acknowledge': { tag: 'Freedom Together', summary: 'Indiquer que j’ai lu une mesure', status: 204 },
  'POST /api/v1/together/sanctions/{id}/appeal': { tag: 'Freedom Together', summary: 'Demander le réexamen d’une mesure (une fois, sous 183 jours)', body: appealSchema, status: 204 },
  'GET /api/v1/moderation/overview': { tag: 'Modération', summary: 'Vue d’ensemble : files, priorités, ancienneté, réexamens que je peux traiter, taille de l’équipe', moderator: true },
  'GET /api/v1/moderation/history': { tag: 'Modération', summary: 'Décisions Together des 365 derniers jours, ou mesures en cours (pages de 20)', query: historyQuery, moderator: true },
  'GET /api/v1/moderation/together/{id}': { tag: 'Modération', summary: 'Dossier d’un signalement et mesures déjà prises envers la personne', moderator: true },
  'POST /api/v1/moderation/together/{id}/claim': { tag: 'Modération', summary: 'Prendre en charge un signalement pendant 30 minutes', moderator: true },
  'DELETE /api/v1/moderation/together/{id}/claim': { tag: 'Modération', summary: 'Libérer un signalement que j’ai pris en charge', moderator: true, status: 204 },
  'POST /api/v1/moderation/sanctions/{id}/lift': { tag: 'Modération', summary: 'Lever une mesure avant la fin, avec un motif lu par la personne', body: liftSchema, moderator: true, status: 204 },
  'GET /api/v1/moderation/together': { tag: 'Modération', summary: 'File des signalements communautaires (mineurs en premier) avec les mesures précédentes', moderator: true },
  'GET /api/v1/moderation/appeals': { tag: 'Modération', summary: 'Demandes de réexamen à traiter', moderator: true },
  'POST /api/v1/moderation/appeals/{id}/decision': { tag: 'Modération', summary: 'Maintenir ou annuler une mesure, par une autre personne que son auteur si possible', body: appealDecisionSchema, moderator: true, status: 204 },
  'POST /api/v1/moderation/together/{id}/decision': { tag: 'Modération', summary: 'Avertir, suspendre l’écriture ou l’accès, exclure, ou refuser le signalement', body: togetherDecisionSchema, moderator: true, status: 204 },
  // ── Phase 3 : partages publics (sans connexion, jeton révocable) ──
  'GET /api/v1/public/pass/{token}': { tag: 'Partages publics', summary: 'Freedom Pass partagé (JSON) ; 410 si expiré ou révoqué', public: true },
  'GET /api/v1/public/schedule/{token}': { tag: 'Partages publics', summary: 'Planning partagé filtré (JSON) ; 410 si expiré ou révoqué', public: true },
  'GET /api/v1/public/ics/{token}': { tag: 'Partages publics', summary: 'Abonnement iCalendar filtré', public: true },
  'GET /p/{token}': { tag: 'Partages publics', summary: 'Page du Freedom Pass partagé (cible du QR code)', public: true },
  'GET /s/{token}': { tag: 'Partages publics', summary: 'Page du planning partagé', public: true },
  'GET /api/v1/moderation/contributions': { tag: 'Modération', summary: 'Contributions à traiter', moderator: true },
  'POST /api/v1/moderation/contributions/{id}/decision': { tag: 'Modération', summary: 'Approuver / rejeter une contribution', body: decisionSchema, moderator: true },
  'GET /api/v1/moderation/reports': { tag: 'Modération', summary: 'Signalements à traiter', moderator: true },
  'POST /api/v1/moderation/reports/{id}/decision': { tag: 'Modération', summary: 'Traiter un signalement', moderator: true },
  'GET /api/v1/moderation/obstacles': { tag: 'Modération', summary: 'Obstacles à traiter', moderator: true },
  'POST /api/v1/moderation/obstacles/{id}/decision': { tag: 'Modération', summary: 'Publier / rejeter un obstacle', body: decisionSchema, moderator: true },
  // Vague 8 : retours de bêta
  'GET /api/v1/beta/feedback': { tag: 'Bêta', summary: 'Mes retours (bug, idée, obstacle d’accessibilité) et leur état' },
  'POST /api/v1/beta/feedback': { tag: 'Bêta', summary: 'Envoyer un retour (rien n’est ajouté automatiquement)', body: feedbackSchema, status: 201 },
  'DELETE /api/v1/beta/feedback/{id}': { tag: 'Bêta', summary: 'Supprimer un de mes retours', status: 204 },
  'GET /api/v1/beta/inbox': { tag: 'Bêta', summary: 'Retours reçus, sans l’identité des auteurs', query: inboxQuery, moderator: true },
  'PATCH /api/v1/beta/inbox/{id}': { tag: 'Bêta', summary: 'Changer l’état d’un retour', body: feedbackStatusSchema, moderator: true },
  // Vague 8 : invitations, visibilité, suggestions, récapitulatif, suivi des signalements, relecture et prise en charge
  'GET /api/v1/together/groups/{id}/meets': { tag: 'Freedom Together', summary: 'Créneaux à plusieurs : totaux, mes réponses et pseudos partagés volontairement' },
  'GET /api/v1/together/groups/{id}/meets/{meetId}': { tag: 'Freedom Together', summary: 'Un choix de créneau' },
  'POST /api/v1/together/groups/{id}/meets/preview': { tag: 'Freedom Together', summary: 'Aperçu avant partage : ce que liront les autres, rien n’est enregistré', body: meetPreviewSchema },
  'POST /api/v1/together/groups/{id}/meets': { tag: 'Freedom Together', summary: 'Proposer au moins deux créneaux ou lieux, à partir d’un plan qui reste privé', body: meetSchema, status: 201 },
  'POST /api/v1/together/groups/{id}/meets/{meetId}/options': { tag: 'Freedom Together', summary: 'Proposer un autre créneau', body: meetOptionSchema },
  'PUT /api/v1/together/groups/{id}/meets/{meetId}/answer': { tag: 'Freedom Together', summary: 'Dire mes disponibilités ou « sans moi », sans motif', body: meetAnswerSchema, status: 204 },
  'PUT /api/v1/together/groups/{id}/meets/{meetId}/meeting-point': { tag: 'Freedom Together', summary: 'Indiquer un point de rendez-vous qui me convient', body: meetPointSchema, status: 204 },
  'POST /api/v1/together/groups/{id}/meets/{meetId}/choose': { tag: 'Freedom Together', summary: 'Retenir un créneau possible pour tous et créer la sortie ; chacun confirme ensuite', body: meetChooseSchema, status: 201 },
  'POST /api/v1/together/groups/{id}/meets/{meetId}/cancel': { tag: 'Freedom Together', summary: 'Arrêter la recherche de créneau', status: 204 },
  'DELETE /api/v1/together/groups/{id}/meets/{meetId}': { tag: 'Freedom Together', summary: 'Supprimer un choix de créneau', status: 204 },
  'POST /api/v1/together/groups/{id}/meets/{meetId}/feasibility': { tag: 'Freedom Together', summary: 'Faisabilité calculée pour moi seul, jamais enregistrée ni partagée', body: meetFeasibilitySchema },
  'POST /api/v1/together/groups/{id}/meets/{meetId}/alternatives': { tag: 'Freedom Together', summary: 'Autres créneaux possibles pour moi, calculés pour moi seul', body: meetAlternativesSchema },
  'GET /api/v1/together/groups/{id}/outings/{outingId}/costs': { tag: 'Freedom Together', summary: 'Frais de la sortie : dépenses, soldes par devise et règlements proposés, pour les personnes des comptes seulement' },
  'POST /api/v1/together/groups/{id}/outings/{outingId}/costs/changes': { tag: 'Freedom Together', summary: 'Ouvrir les comptes, noter ou corriger une dépense, déclarer un remboursement, approuver. Rejouable avec le même id. Aucune transaction.', body: costChangeSchema },
  'POST /api/v1/together/groups/{id}/outings/{outingId}/costs/preview': { tag: 'Freedom Together', summary: 'Parts calculées et personnes qui verront le montant. N’enregistre rien.', body: costPreviewSchema },
  'PUT /api/v1/together/groups/{id}/outings/{outingId}/costs/private': { tag: 'Freedom Together', summary: 'Mon plafond et mes frais personnels, visibles par moi seul', body: costPrivateSchema },
  'GET /api/v1/together/groups/{id}/consults': { tag: 'Freedom Together', summary: 'Consultations de disponibilités : créneaux communs et ma réponse' },
  'GET /api/v1/together/groups/{id}/consults/{consultId}': { tag: 'Freedom Together', summary: 'Une consultation : trois propositions au plus, jamais les plages des autres' },
  'POST /api/v1/together/groups/{id}/consults': { tag: 'Freedom Together', summary: 'Demander quand chacun est libre, avec des invités facultatifs', body: consultSchema, status: 201 },
  'PUT /api/v1/together/groups/{id}/consults/{consultId}/answer': { tag: 'Freedom Together', summary: 'Donner mes plages, ma limite de trajet et les dates où ma réponse vaut, sans motif', body: consultAnswerSchema, status: 204 },
  'DELETE /api/v1/together/groups/{id}/consults/{consultId}/answer': { tag: 'Freedom Together', summary: 'Retirer ma réponse', status: 204 },
  'PUT /api/v1/together/groups/{id}/consults/{consultId}/guests': { tag: 'Freedom Together', summary: 'Choisir les personnes facultatives', body: consultGuestsSchema, status: 204 },
  'POST /api/v1/together/groups/{id}/consults/{consultId}/confirm': { tag: 'Freedom Together', summary: 'Revérifier les réponses, puis créer la sortie ; chacun confirme ensuite', body: consultConfirmSchema, status: 201 },
  'POST /api/v1/together/groups/{id}/consults/{consultId}/cancel': { tag: 'Freedom Together', summary: 'Arrêter la consultation et effacer les réponses', status: 204 },
  'DELETE /api/v1/together/groups/{id}/consults/{consultId}': { tag: 'Freedom Together', summary: 'Supprimer une consultation', status: 204 },
  'PUT /api/v1/together/groups/{id}/members/{memberId}/role': { tag: 'Freedom Together', summary: 'Changer un rôle : participant ou lecteur (organisateur)', body: memberRoleSchema, status: 204 },
  'PUT /api/v1/together/groups/{id}/outings/{outingId}': { tag: 'Freedom Together', summary: 'Changer une sortie ; les personnes qui venaient doivent reconfirmer', body: outingChangeSchema },
  'GET /api/v1/together/groups/{id}/links': { tag: 'Freedom Together', summary: 'Liens d’invitation ouverts, sans leur code (organisateur)' },
  'POST /api/v1/together/groups/{id}/links': { tag: 'Freedom Together', summary: 'Créer un lien limité dans le temps ; le code n’est montré qu’une fois', body: linkSchema, status: 201 },
  'DELETE /api/v1/together/groups/{id}/links/{linkId}': { tag: 'Freedom Together', summary: 'Fermer un lien d’invitation', status: 204 },
  'POST /api/v1/together/links/preview': { tag: 'Freedom Together', summary: 'Aperçu d’un groupe avant de le rejoindre', body: linkPreviewSchema },
  'POST /api/v1/together/links/join': { tag: 'Freedom Together', summary: 'Rejoindre un groupe, avec accord explicite', body: linkJoinSchema },
  'GET /api/v1/together/invitations': { tag: 'Freedom Together', summary: 'Invitations en attente, reçues et envoyées, contacts et groupes' },
  'GET /api/v1/together/visibility': { tag: 'Freedom Together', summary: 'Qui voit quoi : aperçu de mon profil, annuaire, contacts et partages par groupe' },
  'GET /api/v1/together/reports': { tag: 'Freedom Together', summary: 'Suivi de mes signalements de membres : reçu, en cours, traité (sans détail sur la mesure)' },
  'GET /api/v1/together/groups/{id}/summary': { tag: 'Freedom Together', summary: 'Récapitulatif du groupe : ce qui attend ma réponse, sorties, sondages terminés, trajets et tâches' },
  'GET /api/v1/together/groups/{id}/suggestions': { tag: 'Freedom Together', summary: 'Idées de sorties d’après les centres d’intérêt visibles ; rien n’est envoyé' },
  'GET /api/v1/places/reports/mine': { tag: 'Lieux', summary: 'Suivi de mes signalements de lieux : reçu, en cours, traité' },
  'GET /api/v1/moderation/texts': { tag: 'Modération', summary: 'Commentaires et descriptions de lieux à relire', moderator: true },
  'POST /api/v1/moderation/texts/{id}/decision': { tag: 'Modération', summary: 'Publier ou refuser un texte (motif obligatoire en cas de refus)', body: textDecisionSchema, moderator: true, status: 204 },
  'POST /api/v1/moderation/appeals/{id}/claim': { tag: 'Modération', summary: 'Prendre en charge une demande de réexamen pendant 30 minutes', moderator: true },
  'DELETE /api/v1/moderation/appeals/{id}/claim': { tag: 'Modération', summary: 'Libérer une demande de réexamen', moderator: true, status: 204 },
  'POST /api/v1/moderation/contributions/{id}/claim': { tag: 'Modération', summary: 'Prendre en charge une contribution pendant 30 minutes', moderator: true },
  'DELETE /api/v1/moderation/contributions/{id}/claim': { tag: 'Modération', summary: 'Libérer une contribution', moderator: true, status: 204 },
  'POST /api/v1/moderation/reports/{id}/claim': { tag: 'Modération', summary: 'Prendre en charge un signalement de lieu pendant 30 minutes', moderator: true },
  'DELETE /api/v1/moderation/reports/{id}/claim': { tag: 'Modération', summary: 'Libérer un signalement de lieu', moderator: true, status: 204 },
  'POST /api/v1/moderation/obstacles/{id}/claim': { tag: 'Modération', summary: 'Prendre en charge un obstacle pendant 30 minutes', moderator: true },
  'DELETE /api/v1/moderation/obstacles/{id}/claim': { tag: 'Modération', summary: 'Libérer un obstacle', moderator: true, status: 204 },
  'POST /api/v1/moderation/texts/{id}/claim': { tag: 'Modération', summary: 'Prendre en charge un texte à relire pendant 30 minutes', moderator: true },
  'DELETE /api/v1/moderation/texts/{id}/claim': { tag: 'Modération', summary: 'Libérer un texte à relire', moderator: true, status: 204 },
  // Vague 3 : Freedom Admin
  'GET /api/v1/admin/guide': { tag: 'Freedom Admin', summary: 'Informations officielles sourcées et datées (MDPH, AAH, PCH, RQTH, CMI), pièces, modèles de courriers' },
  'GET /api/v1/admin/cases': { tag: 'Freedom Admin', summary: 'Mes démarches et leur prochaine échéance' },
  'POST /api/v1/admin/cases': { tag: 'Freedom Admin', summary: 'Suivre une nouvelle démarche (échéances calculées à partir des dates)', body: adminCaseSchema, status: 201 },
  'GET /api/v1/admin/cases/{id}': { tag: 'Freedom Admin', summary: 'Détail : pièces, échéances, historique, sources' },
  'PATCH /api/v1/admin/cases/{id}': { tag: 'Freedom Admin', summary: 'Mettre à jour le statut ou les dates (historique tenu)', body: adminCaseUpdateSchema },
  'DELETE /api/v1/admin/cases/{id}': { tag: 'Freedom Admin', summary: 'Supprimer une démarche et son historique', status: 204 },
  'PUT /api/v1/admin/cases/{id}/checklist': { tag: 'Freedom Admin', summary: 'Cocher une pièce justificative (aucun document stocké)', body: adminChecklistSchema },
  'POST /api/v1/admin/cases/{id}/deadlines': { tag: 'Freedom Admin', summary: 'Ajouter une échéance personnelle', body: adminDeadlineSchema, status: 201 },
  'PATCH /api/v1/admin/deadlines/{id}': { tag: 'Freedom Admin', summary: 'Marquer une échéance comme faite ou à faire', body: adminDeadlineUpdateSchema },
  'DELETE /api/v1/admin/deadlines/{id}': { tag: 'Freedom Admin', summary: 'Supprimer une échéance personnelle', status: 204 },
  'POST /api/v1/admin/cases/{id}/notes': { tag: 'Freedom Admin', summary: 'Ajouter une note à l’historique', body: adminNoteSchema, status: 201 },
  'POST /api/v1/admin/cases/{id}/letters': { tag: 'Freedom Admin', summary: 'Préparer un brouillon de courrier (jamais envoyé)', body: adminLetterSchema },
  'GET /api/v1/admin/pieces': { tag: 'Freedom Admin', summary: 'Pièces réutilisables : versions, validité, dossiers et dépôts (jamais le contenu des fichiers)' },
  'GET /api/v1/admin/pieces/{id}': { tag: 'Freedom Admin', summary: 'Une pièce et ses versions' },
  'POST /api/v1/admin/pieces': { tag: 'Freedom Admin', summary: 'Ajouter une pièce, et la choisir pour une ligne d’un dossier', body: pieceSchema, status: 201 },
  'PATCH /api/v1/admin/pieces/{id}': { tag: 'Freedom Admin', summary: 'Renommer ou reclasser une pièce', body: pieceUpdateSchema },
  'DELETE /api/v1/admin/pieces/{id}': { tag: 'Freedom Admin', summary: 'Effacer une pièce ; les dépôts gardent la liste écrite', status: 204 },
  'POST /api/v1/admin/pieces/{id}/versions': { tag: 'Freedom Admin', summary: 'Remplacer une pièce par une nouvelle version', body: pieceVersionSchema, status: 201 },
  'PATCH /api/v1/admin/pieces/{id}/versions/{versionId}': { tag: 'Freedom Admin', summary: 'Corriger les dates d’une version', body: pieceDatesSchema },
  'DELETE /api/v1/admin/pieces/{id}/versions/{versionId}/copy': { tag: 'Freedom Admin', summary: 'Noter que la copie du téléphone est retirée' },
  'PUT /api/v1/admin/cases/{id}/pieces': { tag: 'Freedom Admin', summary: 'Choisir ou détacher la pièce d’une ligne du dossier', body: slotSchema },
  'POST /api/v1/admin/cases/{id}/items': { tag: 'Freedom Admin', summary: 'Ajouter une pièce ou une étape à sa propre liste', body: caseItemSchema, status: 201 },
  'PATCH /api/v1/admin/cases/{id}/items/{itemId}': { tag: 'Freedom Admin', summary: 'Cocher une ligne de sa liste', body: caseItemUpdateSchema },
  'DELETE /api/v1/admin/cases/{id}/items/{itemId}': { tag: 'Freedom Admin', summary: 'Retirer une ligne de sa liste' },
  'POST /api/v1/admin/cases/{id}/deposits': { tag: 'Freedom Admin', summary: 'Noter un dépôt : fige les versions remises (rien n’est envoyé)', body: depositSchema, status: 201 },
  'DELETE /api/v1/admin/cases/{id}/deposits/{depositId}': { tag: 'Freedom Admin', summary: 'Retirer un dépôt noté par erreur' },
  'GET /api/v1/admin/upcoming': { tag: 'Freedom Admin', summary: 'Échéances à venir, toutes démarches confondues', query: adminUpcomingSchema },
  // Vague 3 : Freedom Copilot 3.0
  'GET /api/v1/copilot/settings': { tag: 'Copilot', summary: 'Permissions par module et mémoire' },
  'PATCH /api/v1/copilot/settings': { tag: 'Copilot', summary: 'Autoriser ou retirer un module ; couper la mémoire l’efface', body: copilotSettingsSchema },
  'GET /api/v1/copilot/memory': { tag: 'Copilot', summary: 'Ce que le Copilot retient (uniquement à ma demande)' },
  'POST /api/v1/copilot/memory': { tag: 'Copilot', summary: 'Ajouter un souvenir', body: memorySchema, status: 201 },
  'PATCH /api/v1/copilot/memory/{id}': { tag: 'Copilot', summary: 'Modifier un souvenir', body: memorySchema.partial() },
  'DELETE /api/v1/copilot/memory/{id}': { tag: 'Copilot', summary: 'Effacer un souvenir', status: 204 },
  'DELETE /api/v1/copilot/memory': { tag: 'Copilot', summary: 'Effacer toute la mémoire', status: 204 },
  'GET /api/v1/copilot/briefing': { tag: 'Copilot', summary: 'Résumé de la journée, conflits anticipés et suggestions (modules autorisés seulement)', query: briefingSchema },
};

let cached: Json | null = null;
export function openApiSpec(): Json {
  if (cached) return cached;
  const paths: Record<string, Record<string, Json>> = {};
  for (const [key, op] of Object.entries(OPERATIONS)) {
    const [method, p] = key.split(' ');
    const params = [...p.matchAll(/\{(\w+)\}/g)].map((m) => ({ name: m[1], in: 'path', required: true, schema: ['itemId', 'date', 'token'].includes(m[1]) ? { type: 'string' } : uuid }));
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
      version: '4.0.0-together',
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
