import { prisma } from '../../lib/prisma';
import { plural } from '../../lib/plural';
import { addLocalDays, localDateStr as localDate, startOfLocalDay } from '../../lib/tz';
import { knownCities } from '../places/service';
import { parseIntent } from '../planner/intent';
import { eventVisibility } from '../events/routes';
import {
  createPlanDraftTool,
  daySummaryTool,
  explainScoreTool,
  organizeAroundWishTool,
  modifyPlanDraftTool,
  planJourneyTool,
  proposeScenariosTool,
  searchEventsTool,
  searchPlacesTool,
  type CopilotPayload,
  type ToolContext,
  type ToolResult,
} from './tools';
import { getSettings } from '../copilot/service';
import { saysWheelchair, usesWheelchair } from '../places/accessibility';
import { upcomingDeadlines } from '../admin/routes';
import { frDate } from '../admin/deadlines';

/**
 * Freedom Copilot — gestionnaire de dialogue LOCAL (sans service externe).
 *
 * Il comprend les demandes complexes et les messages successifs grâce à un contexte de conversation
 * (chiffré en base) : demande en cours et informations manquantes, derniers résultats affichés
 * (« le deuxième », « celui-là »), brouillon de plan actif (« plutôt dimanche », « un autre lieu »).
 * Il pose une question quand une information indispensable manque, avec des réponses rapides.
 */
export interface DialogContext {
  pending?: { goal: 'plan' | 'scenarios'; text: string; awaiting: 'activity' | 'date' };
  last?: ToolResult['refs'] & { kind?: 'places' | 'events' | 'scenarios' | 'plan' | 'organization'; request?: string };
  /** Conversation contenant une donnée sensible : plus aucun envoi externe, même des messages suivants. */
  sensitive?: boolean;
  /** « Je suis en fauteuil » dit dans cette conversation : pris en compte ensuite, jamais écrit dans le profil. */
  wheelchair?: boolean;
}

export interface TurnResult {
  text: string;
  payload: CopilotPayload | null;
  context: DialogContext;
  tool?: string;
}

export const norm = (s: string) => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[’']/g, ' ');

const ORDINALS: Array<[RegExp, number]> = [
  [/\b(premier|premiere|1er|1ere|n ?°? ?1|numero 1|le 1|la 1|scenario 1|option 1|creneau 1)\b/, 0],
  [/\b(deuxieme|second|seconde|2e|2eme|n ?°? ?2|numero 2|le 2|la 2|scenario 2|option 2|creneau 2)\b/, 1],
  [/\b(troisieme|3e|3eme|n ?°? ?3|numero 3|le 3|la 3|scenario 3|option 3|creneau 3)\b/, 2],
  [/\b(quatrieme|4e|4eme|le 4|la 4)\b/, 3],
  [/\b(cinquieme|5e|5eme|le 5|la 5)\b/, 4],
];
export function ordinal(t: string): number | null {
  for (const [re, i] of ORDINALS) if (re.test(t)) return i;
  if (/\b(celui-?ci|celui-?la|celle-?ci|celle-?la|ce lieu|cet endroit|ce concert|cet evenement|ce spectacle|la-bas|ca)\b/.test(t)) return 0;
  return null;
}

const BOOKING = /\b(reserve|reserver|reservez|reservation|achete|acheter|achetez|paye|payer|commande|commander|prends? (les|des|mes) (billets|places))\b/;
const PLAN_VERB = /(?:^\s*sortie\b)|\b(organise|organiser|organisez|prepare|preparer|planifie|planifier|je veux aller|j ai envie|envie d|on sort|sortir|on va|allons)\b/;
const EXPLAIN = /\b(pourquoi|explique|expliquer|score|freedom score|compatib|fiable|confiance)\b/;
const JOURNEY = /\b(trajet|itineraire|comment (y )?aller|comment je vais|m y rendre|y aller|bus|tram|transport en commun|transports en commun|quel arret)\b/;
const SCENARIOS = /\b(plusieurs|options|scenarios|scenario|alternatives|compare|comparer|choix|propositions)\b/;
const MODIFY = /\b(plutot|change|changer|modifie|modifier|decale|decaler|avance|avancer|recule|un autre lieu|autre endroit|ailleurs|pas ce lieu)\b/;
const EVENTS = /\b(concert|concerts|spectacle|spectacles|theatre|expo|exposition|festival|soiree|soirees|agenda|que faire|qu est-ce qu il y a|quoi faire|sorties|evenement|evenements|danse|humour|marche de noel)\b/;
const YES = /^\s*(oui|ok|d accord|vas-y|go|parfait|super|c est bon|ca marche|volontiers|allez)\b/;
/** Freedom Life : trouver un moment / organiser autour d'une envie. */
const ORGANIZE = /\b(quand (puis-je|puis je|est-ce que je peux|est ce que je peux|pourrais-je|pourrais je|je peux|pourrai-je)|trouve(r)?( moi| -moi|-moi)? (un|des) creneaux?|creneaux? libres?|un moment (libre )?pour|organise(r)? (ma|mes) (journee|semaine|journees)|caser|ou placer|a quel moment)\b/;
/** Résumé de journée. */
const DAY_SUMMARY = /\b(resume|resumer|recap|recapitule|qu est-ce que j ai|qu est ce que j ai|quoi de prevu|qu y a-t-il dans mon planning|mon programme|ma journee|ma journee de)\b/;
const FIND = /\b(trouve|trouver|cherche|chercher|recommande|conseille|ou (aller|manger|boire|sortir)|connais|propose|proposer|un lieu|des lieux|lieux? accessibles?|(?:restaurant|bar|cinema|musee|salle)s? accessibles?)\b/;

const GENRE_WORDS: Array<[RegExp, string]> = [
  [/\bconcerts?\b/, 'Concert'],
  [/\b(theatre|piece)\b/, 'Théâtre'],
  [/\b(expo|expos|exposition|expositions)\b/, 'Exposition'],
  [/\bspectacles?\b/, 'Spectacle'],
  [/\bfestivals?\b/, 'Festival'],
  [/\b(jeune public|enfants?)\b/, 'Jeune public'],
  [/\b(marche|marches)\b/, 'Marché'],
  [/\b(atelier|ateliers)\b/, 'Atelier'],
  [/\b(conference|conferences)\b/, 'Conférence'],
];
const STOP = new Set(
  'je tu il nous vous on le la les un une des de du d l au aux a et ou en dans sur pour par avec sans ce cet cette ces mon ma mes ton ta tes son sa ses quel quelle quels quelles qui que quoi est sont y il ya veux voudrais aimerais aller voir trouve trouver cherche chercher propose montre moi me m t s n ne pas plus ce soir demain samedi dimanche lundi mardi mercredi jeudi vendredi week end weekend semaine prochain prochaine aujourd hui apres midi matin nuit cette concert concerts spectacle spectacles theatre expo exposition festival soiree soirees agenda evenement evenements faire sortir sortie sorties quoi qu il y a nancy accessible accessibles pmr fauteuil a-t-il prochainement bientot venir prochains prochaines alentours autour environs'.split(
    ' ',
  ),
);

async function eventSearchInput(message: string, ctx: ToolContext) {
  const t = norm(message);
  const genre = GENRE_WORDS.find(([re]) => re.test(t))?.[1];
  const cities = (await prisma.cultureEvent.findMany({ where: eventVisibility(ctx.now), distinct: ['city'], select: { city: true } })).map((c) => c.city).filter((c): c is string => !!c);
  const city = cities.find((c) => t.includes(norm(c)));
  const intent = parseIntent(message, ctx.now, [], ctx.profile.timeZone);
  let from: string | undefined;
  let to: string | undefined;
  if (intent.dateExplicit) {
    from = intent.date.toISOString();
    const span = /\bweek-?end\b/.test(t) ? 2 : 1;
    to = addLocalDays(intent.date, span, ctx.profile.timeZone).toISOString();
  } else if (/\bcette semaine\b/.test(t)) {
    from = startOfLocalDay(ctx.now, ctx.profile.timeZone).toISOString();
    to = addLocalDays(startOfLocalDay(ctx.now, ctx.profile.timeZone), 7, ctx.profile.timeZone).toISOString();
  }
  const cityWords = new Set(city ? norm(city).split(/[^a-z0-9]+/) : []);
  const words = t
    .split(/[^a-z0-9]+/)
    .filter((w) => w.length > 2 && !STOP.has(w) && !cityWords.has(w));
  // Recherche plein texte sur le titre/description : on garde les mots d'origine (accents).
  const original = message
    .split(/[^\p{L}\p{N}]+/u)
    .filter((w) => words.includes(norm(w)));
  return { query: original.length ? original.join(' ') : undefined, genre, city, from, to, limit: 5 };
}

function withRefs(ctx: DialogContext, r: ToolResult, kind: NonNullable<DialogContext['last']>['kind'], request?: string): DialogContext {
  return { ...ctx, pending: undefined, last: { ...(r.refs ?? {}), kind, request: request ?? ctx.last?.request } };
}

function question(text: string, quickReplies: string[], context: DialogContext): TurnResult {
  return { text, payload: { type: 'question', question: text, quickReplies }, context };
}

/** Un tour de dialogue local. Retourne null si le message n'est pas une demande métier (questions ouvertes). */
export async function localTurn(ctx: ToolContext, message: string, dctx: DialogContext): Promise<TurnResult | null> {
  const t = norm(message);
  if (saysWheelchair(t)) dctx = { ...dctx, wheelchair: true };
  if (dctx.wheelchair && !usesWheelchair(ctx.profile.mobilityModes)) {
    ctx = { ...ctx, profile: { ...ctx.profile, mobilityModes: [...ctx.profile.mobilityModes, 'manual_wheelchair'] } };
  }
  const last = dctx.last;

  // 0. Réservation, achat, paiement : jamais.
  if (BOOKING.test(t)) {
    const ev = last?.kind === 'events' ? last.events?.[ordinal(t) ?? 0] : undefined;
    let link = '';
    if (ev) {
      const e = await prisma.cultureEvent.findUnique({ where: { id: ev.id }, select: { bookingUrl: true, website: true, phone: true } });
      link = e?.bookingUrl
        ? ` Le lien officiel publié par la source : ${e.bookingUrl}`
        : e?.website || e?.phone
          ? ` La source ne publie pas de lien de réservation ; contact publié : ${[e.website, e.phone].filter(Boolean).join(' · ')}.`
          : ' La source ne publie ni lien de réservation ni contact.';
    }
    return {
      text: `Je ne réserve, n'achète et ne paie jamais à votre place : c'est vous qui décidez et agissez.${link} Je peux préparer un brouillon de plan avec les étapes à faire, dont la réservation.`,
      payload: null,
      context: dctx,
      tool: 'none',
    };
  }

  // 0 bis. Copilot 3.0 : mémoire choisie et démarches (selon les permissions accordées).
  const remember = /^\s*(retiens|souviens[- ]toi|rappelle[- ]toi|memorise|note)( bien)? (que|qu)\s*(.+)$/.exec(t);
  if (remember) {
    const settings = await getSettings(ctx.userId);
    if (!settings.memoryOn) return { text: 'La mémoire du Copilot est désactivée. Vous pouvez l’activer dans Copilot → Réglages.', payload: { type: 'action', label: 'Réglages du Copilot', route: '/assistant/settings' }, context: dctx, tool: 'memory' };
    const raw = message.replace(/^\s*\S+(\s+\S+)?\s+(que|qu['’])\s*/i, '').trim().slice(0, 280);
    const kind = /\b(evite|eviter|jamais|pas de|deteste|n aime pas)\b/.test(t) ? 'AVOID' : 'PREFERENCE';
    if ((await prisma.copilotMemory.count({ where: { userId: ctx.userId } })) >= 100) return { text: 'Ma mémoire est pleine (100 éléments). Supprimez-en dans Copilot → Réglages.', payload: null, context: dctx, tool: 'memory' };
    await prisma.copilotMemory.create({ data: { userId: ctx.userId, content: raw, kind } });
    return { text: `C’est noté : « ${raw} ». Vous pouvez le modifier ou l’effacer à tout moment dans Copilot → Réglages → Mémoire.`, payload: { type: 'action', label: 'Gérer ma mémoire', route: '/assistant/settings' }, context: dctx, tool: 'memory' };
  }
  if (/\b(oublie tout|efface ta memoire|efface ma memoire)\b/.test(t)) {
    await prisma.copilotMemory.deleteMany({ where: { userId: ctx.userId } });
    return { text: 'J’ai effacé tout ce que vous m’aviez demandé de retenir.', payload: null, context: dctx, tool: 'memory' };
  }
  if (/\b(demarches?|dossiers? mdph|mdph|aah|rqth|pch|cmi|carte mobilite|echeances? administratives?|papiers)\b/.test(t) && !PLAN_VERB.test(t)) {
    const settings = await getSettings(ctx.userId);
    if (!settings.permissions.admin) {
      return { text: 'Je n’ai pas accès à vos démarches. Si vous le souhaitez, autorisez « Freedom Admin » dans Copilot → Réglages ; sinon ouvrez directement Mes démarches.', payload: { type: 'action', label: 'Ouvrir mes démarches', route: '/admin' }, context: dctx, tool: 'admin' };
    }
    const dl = await upcomingDeadlines(ctx.userId, 60, ctx.now, ctx.profile.timeZone);
    const n = await prisma.adminCase.count({ where: { userId: ctx.userId, status: { not: 'CLOSED' } } });
    const text = !n
      ? 'Vous ne suivez aucune démarche pour l’instant. Je peux vous aider à en créer une (MDPH, AAH, PCH, RQTH, CMI) avec la liste des pièces et les délais officiels.'
      : `Vous suivez ${n} démarche(s) en cours. ${dl.length ? `Échéances dans les 60 jours : ${dl.slice(0, 3).map((d) => `${d.case.title} — ${d.label.split(' (')[0]} le ${frDate(d.dueOn)}${d.overdue ? ' (dépassée)' : ''}`).join(' ; ')}.` : 'Aucune échéance dans les 60 jours.'} Les informations officielles sont sourcées et datées dans chaque démarche.`;
    return { text, payload: { type: 'action', label: 'Ouvrir mes démarches', route: '/admin' }, context: dctx, tool: 'admin' };
  }

  // 1. Réponse à une question en attente (activité ou date manquante).
  if (dctx.pending) {
    const combined = `${dctx.pending.text} ${message}`;
    const ok = dctx.pending.awaiting === 'activity' ? parseIntent(combined, ctx.now, [], ctx.profile.timeZone).categories.length > 0 : parseIntent(message, ctx.now, [], ctx.profile.timeZone).dateExplicit;
    if (ok) return startPlan(ctx, combined, { ...dctx, pending: undefined }, dctx.pending.goal);
    // Pas compris : on ne boucle pas, on abandonne la question en attente et on traite le message seul.
    dctx = { ...dctx, pending: undefined };
  }

  const idx = ordinal(t);

  // 2. Référence à un résultat précédent.
  if (last && idx != null) {
    if (EXPLAIN.test(t)) {
      const p = last.places?.[idx] ?? (last.scenarios?.[idx] && { id: last.scenarios[idx].placeId, name: last.scenarios[idx].name });
      if (p) {
        const r = await explainScoreTool.run(ctx, { placeId: p.id });
        return { text: r.text, payload: r.payload, context: { ...dctx, last: { ...last, places: last.places } }, tool: explainScoreTool.name };
      }
    }
    if (JOURNEY.test(t)) {
      const ev = last.kind === 'events' ? last.events?.[idx] : undefined;
      const pl = last.kind !== 'events' ? (last.places?.[idx] ?? (last.scenarios?.[idx] && { id: last.scenarios[idx].placeId })) : undefined;
      if (ev || pl) {
        const r = await planJourneyTool.run(ctx, ev ? { cultureEventId: ev.id } : { placeId: pl!.id });
        return { text: r.text, payload: r.payload, context: dctx, tool: planJourneyTool.name };
      }
    }
    if (last.kind === 'organization' && last.proposals?.[idx]) {
      const r = await createPlanDraftTool.run(ctx, { request: last.proposals[idx].planRequest });
      return { text: r.text, payload: r.payload, context: withRefs(dctx, r, 'plan'), tool: createPlanDraftTool.name };
    }
    if (last.kind === 'events' && last.events?.[idx]) {
      if (PLAN_VERB.test(t) || YES.test(t) || /\b(plan|celui|celle|ca)\b/.test(t)) {
        const r = await createPlanDraftTool.run(ctx, { cultureEventId: last.events[idx].id });
        return { text: r.text, payload: r.payload, context: withRefs(dctx, r, 'plan'), tool: createPlanDraftTool.name };
      }
      const e = last.events[idx];
      return question(`« ${e.title} » : que voulez-vous faire ?`, [`Organiser le ${idx + 1}`, `Trajet pour le ${idx + 1}`], dctx);
    }
    if (last.kind === 'scenarios' && last.scenarios?.[idx]) {
      const s = last.scenarios[idx];
      const r = await createPlanDraftTool.run(ctx, { request: last.request ?? `sortie ${s.name}`, placeId: s.placeId });
      return { text: r.text, payload: r.payload, context: withRefs(dctx, r, 'plan'), tool: createPlanDraftTool.name };
    }
    if (last.kind === 'plan' && last.planId && last.places?.[idx] && (MODIFY.test(t) || YES.test(t) || /\b(prends|choisis|plutot)\b/.test(t))) {
      const r = await modifyPlanDraftTool.run(ctx, { planId: last.planId, placeId: last.places[idx].id });
      return { text: r.text, payload: r.payload, context: withRefs(dctx, r, 'plan'), tool: modifyPlanDraftTool.name };
    }
    if (last.places?.[idx]) {
      if (PLAN_VERB.test(t) || YES.test(t)) {
        const r = await createPlanDraftTool.run(ctx, { request: last.request ?? `sortie à ${last.places[idx].name}`, placeId: last.places[idx].id });
        return { text: r.text, payload: r.payload, context: withRefs(dctx, r, 'plan'), tool: createPlanDraftTool.name };
      }
      const p = last.places[idx];
      return question(`${p.name} : que voulez-vous faire ?`, [`Organiser une sortie au ${idx + 1}`, `Pourquoi ce score pour le ${idx + 1} ?`, `Trajet pour le ${idx + 1}`], dctx);
    }
  }

  // 3. Modifier le brouillon actif (« plutôt dimanche », « un autre lieu », « plutôt à 21h »).
  if (last?.planId && (MODIFY.test(t) || /^\s*et (pour )?(demain|apres-demain|ce soir|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\b/.test(t))) {
    const anotherPlace = /\b(un autre lieu|autre endroit|ailleurs|pas ce lieu|autre restaurant|autre bar|autre salle)\b/.test(t);
    if (anotherPlace) {
      const alt = last.places?.[0];
      if (!alt) return { text: "Je n'ai pas d'autre lieu compatible avec vos besoins connus pour ce plan.", payload: null, context: dctx };
      const r = await modifyPlanDraftTool.run(ctx, { planId: last.planId, placeId: alt.id });
      return { text: r.text, payload: r.payload, context: withRefs(dctx, r, 'plan'), tool: modifyPlanDraftTool.name };
    }
    const r = await modifyPlanDraftTool.run(ctx, { planId: last.planId, newRequest: message.replace(/plut[oô]t|et pour|et/gi, ' ').trim() });
    return { text: r.text, payload: r.payload, context: withRefs(dctx, r, 'plan'), tool: modifyPlanDraftTool.name };
  }

  // 4. Explication / trajet sur le dernier élément sans ordinal (« pourquoi ? », « comment y aller ? »).
  if (last && EXPLAIN.test(t) && /\b(pourquoi|explique|score)\b/.test(t)) {
    const p = last.places?.[0];
    if (p) {
      const r = await explainScoreTool.run(ctx, { placeId: p.id });
      return { text: r.text, payload: r.payload, context: dctx, tool: explainScoreTool.name };
    }
  }
  if (JOURNEY.test(t) && !PLAN_VERB.test(t)) {
    const plan = last?.planId ? await prisma.plan.findFirst({ where: { id: last.planId, userId: ctx.userId } }) : null;
    const placeId = (plan?.content as { place?: { placeId: string; virtualVenue?: boolean } } | null)?.place;
    const evId = (plan?.content as { cultureEvent?: { id: string } } | null)?.cultureEvent?.id ?? (last?.kind === 'events' ? last.events?.[0]?.id : undefined);
    const window = (plan?.content as { window?: { start: string } } | null)?.window;
    const arriveBy = window ? new Date(new Date(window.start).getTime() - 30 * 60000).toISOString() : undefined;
    if (evId || (placeId && !placeId.virtualVenue) || last?.places?.[0]) {
      const r = await planJourneyTool.run(ctx, {
        ...(evId ? { cultureEventId: evId } : { placeId: placeId && !placeId.virtualVenue ? placeId.placeId : last!.places![0].id }),
        ...(arriveBy ? { arriveBy } : {}),
      });
      return { text: r.text, payload: r.payload, context: dctx, tool: planJourneyTool.name };
    }
    return { text: 'Pour quel lieu ? Cherchez d’abord un lieu ou un événement, puis demandez « comment y aller ».', payload: null, context: dctx };
  }

  // 4 bis. Freedom Life : organisation autour d'une envie, résumé de journée.
  if ((ORGANIZE.test(t) || (DAY_SUMMARY.test(t) && !PLAN_VERB.test(t))) && !(await getSettings(ctx.userId)).permissions.life) {
    return { text: 'Vous n’avez pas autorisé le Copilot à lire votre planning (Freedom Life). Vous pouvez l’autoriser dans Copilot → Réglages.', payload: { type: 'action', label: 'Réglages du Copilot', route: '/assistant/settings' }, context: dctx, tool: 'permission' };
  }
  if (ORGANIZE.test(t)) {
    const intent = parseIntent(message, ctx.now, [], ctx.profile.timeZone);
    if (!intent.categories.length && /\b(journee|semaine)\b/.test(t) && !/\b(pour|envie)\b/.test(t)) {
      const r = await daySummaryTool.run(ctx, intent.dateExplicit ? { date: localDate(intent.date, ctx.profile.timeZone) } : {});
      return { text: `${r.text}\nDites par exemple « quand puis-je aller au cinéma cette semaine ? » pour que je vous propose des créneaux.`, payload: r.payload, context: dctx, tool: daySummaryTool.name };
    }
    const r = await organizeAroundWishTool.run(ctx, { request: message });
    return { text: r.text, payload: r.payload, context: withRefs(dctx, r, 'organization', message), tool: organizeAroundWishTool.name };
  }
  if (DAY_SUMMARY.test(t) && !PLAN_VERB.test(t) && !/\bsemaine\b/.test(t)) {
    const intent = parseIntent(message, ctx.now, [], ctx.profile.timeZone);
    const r = await daySummaryTool.run(ctx, intent.dateExplicit ? { date: localDate(intent.date, ctx.profile.timeZone) } : {});
    return { text: r.text, payload: r.payload, context: dctx, tool: daySummaryTool.name };
  }

  // 5. Plusieurs scénarios.
  if (SCENARIOS.test(t) && (PLAN_VERB.test(t) || parseIntent(message, ctx.now, [], ctx.profile.timeZone).categories.length)) {
    return startPlan(ctx, message, dctx, 'scenarios');
  }

  // 6. Organiser une sortie.
  if (PLAN_VERB.test(t) && !/\b(mes rendez-vous|ma semaine|mon planning)\b/.test(t)) {
    return startPlan(ctx, message, dctx, 'plan');
  }

  // 7. Événements (Freedom Night). « Trouve un concert accessible » vise plutôt une salle : l'accessibilité
  // est connue pour les lieux, pas pour les événements (non publiée par la source).
  if (EVENTS.test(t) && !(FIND.test(t) && /\b(accessibles?|lieux?|salles?|endroits?)\b/.test(t))) {
    const input = await eventSearchInput(message, ctx);
    let r = await searchEventsTool.run(ctx, input);
    // Sans résultat avec des mots-clés, on élargit en le disant (jamais d'événement inventé).
    if (!r.refs?.events?.length && input.query && (input.genre || input.city || input.from)) {
      const wider = await searchEventsTool.run(ctx, { ...input, query: undefined });
      if (wider.refs?.events?.length) r = { ...wider, text: `Rien pour « ${input.query} ». En élargissant :\n${wider.text}` };
    }
    return { text: r.text, payload: r.payload, context: withRefs(dctx, r, 'events', message), tool: searchEventsTool.name };
  }

  // 8. Trouver des lieux.
  if (FIND.test(t)) {
    const intent = parseIntent(message, ctx.now, [], ctx.profile.timeZone);
    const cities = await knownCities();
    const city = cities.find((c) => t.includes(norm(c))) ?? ctx.profile.city ?? undefined;
    const r = await searchPlacesTool.run(ctx, { categories: intent.categories.length ? (intent.categories as never) : undefined, city, limit: 5 });
    return {
      text: r.refs?.places?.length ? `${r.text}\nDites « organise une sortie au 2 », « pourquoi ce score pour le 1 ? » ou « trajet pour le 1 ».` : r.text,
      payload: r.payload,
      context: withRefs(dctx, r, 'places', message),
      tool: searchPlacesTool.name,
    };
  }
  return null;
}

async function startPlan(ctx: ToolContext, text: string, dctx: DialogContext, goal: 'plan' | 'scenarios'): Promise<TurnResult> {
  const intent = parseIntent(text, ctx.now, [], ctx.profile.timeZone);
  if (!intent.categories.length) {
    return question('Quel type de sortie vous ferait envie ?', ['Un concert', 'Un restaurant', 'Un bar', 'Un cinéma', 'Un musée'], { ...dctx, pending: { goal, text, awaiting: 'activity' } });
  }
  if (!intent.dateExplicit) {
    return question('Pour quel jour ?', ['Ce soir', 'Demain', 'Samedi', 'Dimanche'], { ...dctx, pending: { goal, text, awaiting: 'date' } });
  }
  // Concert / festival : des événements réels ce jour-là ? Mentionnés en plus du plan.
  let eventsNote = '';
  if (goal === 'plan' && intent.categories.some((c) => c === 'CONCERT_VENUE' || c === 'FESTIVAL')) {
    const n = await prisma.cultureEvent.count({
      where: { AND: [eventVisibility(ctx.now), { startDate: { gte: intent.date, lt: addLocalDays(intent.date, 1, ctx.profile.timeZone) } }] },
    });
    if (n) eventsNote = `\nIl y a aussi ${plural(n, 'événement réel', 'événements réels')} ce jour-là dans l'agenda ouvert (DATAtourisme) : demandez « quels concerts ${intent.dateLabel} ? » pour les voir.`;
  }
  if (goal === 'scenarios') {
    const r = await proposeScenariosTool.run(ctx, { request: text });
    return { text: r.text, payload: r.payload, context: withRefs(dctx, r, 'scenarios', text), tool: proposeScenariosTool.name };
  }
  const r = await createPlanDraftTool.run(ctx, { request: text });
  return { text: r.text + eventsNote, payload: r.payload, context: withRefs(dctx, r, 'plan', text), tool: createPlanDraftTool.name };
}
