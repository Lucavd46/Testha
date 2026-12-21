import { loadSlots } from '../calendar/routes';
import { detectConflicts } from '../calendar/conflicts';
import { safetyCheck, SYSTEM_PROMPT } from './safety';
import { getProvider } from './providers';
import { isToolCapable, type LlmMessage } from './providers/types';
import { localTurn, type DialogContext } from './dialog';
import { classifySensitivity } from './sensitivity';
import { runTool, toolContext, toolSchemasForModel, type CopilotPayload } from './tools';
import { logger } from '../../lib/logger';
import { prepareExternalCall } from './privacy';
import { addLocalDays, fmtDayFr, fmtHm, startOfLocalDay } from '../../lib/tz';

export type AssistantPayload = CopilotPayload;

export interface AssistantReply {
  content: string;
  payload: AssistantPayload | null;
  engine: 'local' | string;
  /** Contexte de dialogue mis à jour (chiffré par l'appelant). */
  context: DialogContext;
  /** Outil métier utilisé (traçabilité, sans contenu). */
  tool?: string;
  /** Le message a été traité localement pour raison de confidentialité. */
  privacy?: { localOnly: boolean; categories: string[] };
}

const norm = (s: string) => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[’']/g, ' ');

export type Route = 'plan' | 'find' | 'schedule' | 'admin' | 'smalltalk' | 'general';

export function route(message: string): Route {
  const t = norm(message);
  if (/\b(mdph|aah|pch|rqth|cmi|carte mobilite|dossier|allocation|prestation de compensation)\b/.test(t)) return 'admin';
  if (/\b(organise|organiser|prepare|preparer|planifie|planifier|je veux aller|j ai envie|envie d|on sort|sortir|week-?end a)\b/.test(t) && !/\b(mes rendez-vous|ma semaine|mon planning)\b/.test(t)) {
    if (/\b(soiree|concert|restaurant|resto|bar|cinema|cine|musee|festival|club|boite|diner|dejeuner|week-?end|sortie|verre|match)\b/.test(t)) return 'plan';
  }
  if (/\b(trouve|cherche|recommande|conseille|ou (aller|manger|boire)|connais|propose)\b/.test(t)) return 'find';
  if (/\b(rendez-vous|rdv|planning|agenda|semaine|emploi du temps|conflit)\b/.test(t)) return 'schedule';
  if (/^\s*(salut|bonjour|hello|coucou|hey|merci|bonsoir)\b/.test(t)) return 'smalltalk';
  return 'general';
}


export async function respond(userId: string, message: string, history: LlmMessage[], dctx: DialogContext = {}, now = new Date()): Promise<AssistantReply> {
  const safety = safetyCheck(message);
  if (safety.kind === 'blocked') return { content: safety.reply, payload: { type: 'safety', category: safety.category }, engine: 'local', context: dctx };

  // Confidentialité au-delà des mots-clés : catégories RGPD art. 9, indices contextuels, contamination.
  const sens = classifySensitivity(message);
  const context: DialogContext = sens.sensitive ? { ...dctx, sensitive: true } : dctx;
  const privacy = { localOnly: !!context.sensitive, categories: sens.categories };

  const ctx = await toolContext(userId, now);
  const profile = ctx.profile;

  // Demandes métier : dialogue local multi-tours avec outils typés (fonctionne sans aucun service externe).
  const local = await localTurn(ctx, message, context);
  if (local) return { content: local.text, payload: local.payload, engine: 'local', context: local.context, tool: local.tool, privacy };

  const r = route(message);
  if (r === 'schedule') {
    const tz = profile.timeZone;
    const from = startOfLocalDay(new Date(), tz);
    const to = addLocalDays(from, 7, tz);
    const { events, routines, slots } = await loadSlots(userId, from, to);
    const conflicts = detectConflicts(slots, tz, new Date());
    const byDay = new Map<string, string[]>();
    for (const e of events) {
      const k = fmtDayFr(e.startAt, tz);
      byDay.set(k, [...(byDay.get(k) ?? []), `${fmtHm(e.startAt, tz)} ${e.title}${e.isFixed ? ' (fixe)' : ''}`]);
    }
    const lines = [
      events.length ? `Vos 7 prochains jours : ${events.length} engagement(s), plus ${routines.length} créneau(x) de routine.` : 'Rien de prévu dans votre planning pour les 7 prochains jours.',
      ...[...byDay.entries()].map(([d, items]) => `${d[0].toUpperCase()}${d.slice(1)} : ${items.join(' · ')}`),
      ...(conflicts.length ? [`${conflicts.length} conflit(s) détecté(s) :`, ...conflicts.map((c) => `• ${c.suggestion}`)] : events.length ? ['Aucun conflit détecté.'] : []),
      'Je ne déplace jamais les soins ni l’aide humaine : les suggestions ne concernent que les éléments déplaçables.',
    ];
    return { content: lines.join('\n'), payload: { type: 'schedule', from: from.toISOString(), to: to.toISOString(), conflictCount: conflicts.length }, engine: 'local', context, privacy };
  }

  if (r === 'admin') {
    return {
      content: [
        'Information générale, non personnalisée (module Administration prévu en phase 3) :',
        '• Une demande MDPH se fait en général avec le formulaire de demande, un certificat médical récent rempli par un médecin, une pièce d’identité et un justificatif de domicile.',
        '• Le dépôt peut se faire auprès de la MDPH de votre département, et en ligne dans de nombreux départements.',
        '• Les pièces exactes, délais et durées de validité évoluent : vérifiez-les toujours sur les sources officielles ci-dessous.',
        'Je peux vous aider à lister vos questions ou à noter une échéance dans votre planning.',
      ].join('\n'),
      payload: {
        type: 'info',
        sources: [
          { label: 'Mon parcours handicap (site public)', url: 'https://www.monparcourshandicap.gouv.fr' },
          { label: 'Service-Public.fr', url: 'https://www.service-public.fr' },
        ],
      },
      engine: 'local',
      context,
      privacy,
    };
  }

  if (r === 'smalltalk') {
    return {
      content: `Salut ${profile.displayName} ! Dites-moi une envie (« Organise un concert samedi soir avec mes amis »), cherchez une sortie (« Quels concerts ce week-end ? »), demandez un lieu (« Trouve un restaurant accessible ») ou votre semaine (« Mes rendez-vous cette semaine »).`,
      payload: { type: 'question', question: 'Par quoi commencer ?', quickReplies: ['Quels concerts ce week-end ?', 'Organise un restaurant samedi soir', 'Mes rendez-vous cette semaine'] },
      engine: 'local',
      context,
      privacy,
    };
  }

  // Question ouverte : modèle externe seulement si configuré, consenti, conversation non sensible et dans le budget.
  const provider = getProvider();
  let localNote = '';
  if (provider) {
    const decision = context.sensitive ? ({ allowed: false, reason: 'health_data' } as const) : await prepareExternalCall(userId, profile.aiExternalConsent, message, history);
    if (!decision.allowed) {
      localNote =
        decision.reason === 'health_data'
          ? sens.categories.includes('health')
            ? 'Votre message contient des informations de santé : je ne l’envoie à aucun service externe. '
            : 'Cette conversation contient des informations personnelles sensibles : elle n’est envoyée à aucun service externe, y compris pour les messages suivants. '
          : decision.reason === 'budget_exceeded'
            ? 'Le quota quotidien de l’assistant avancé est atteint. '
            : '';
    } else {
      try {
        // Contexte minimal et non identifiant : ni nom, ni besoins, ni routines.
        const sys = `${SYSTEM_PROMPT}\nContexte non sensible${profile.city ? ` : ville ${profile.city}` : ''}${profile.interests.length ? `, centres d'intérêt : ${profile.interests.join(', ')}` : ''}.\nUtilise les outils pour toute recherche de lieu, d'événement ou pour préparer un brouillon de plan. N'invente jamais de lieu, d'événement, de tarif ni de billet disponible.`;
        const msgs = [...decision.history, { role: 'user' as const, content: decision.message }];
        let lastPayload: CopilotPayload | null = null;
        let usedTool: string | undefined;
        let nextContext = context;
        const content = isToolCapable(provider)
          ? await provider.generateWithTools({
              system: sys,
              messages: msgs,
              tools: toolSchemasForModel(),
              onTool: async (name, input) => {
                const res = await runTool(name, input, ctx);
                lastPayload = res.payload;
                usedTool = name;
                if (res.refs) nextContext = { ...nextContext, last: { ...res.refs, kind: res.refs.planId ? 'plan' : res.refs.events ? 'events' : res.refs.scenarios ? 'scenarios' : 'places' } };
                // Seule la version minimisée part vers le modèle.
                return res.forModel;
              },
            })
          : await provider.generate({ system: sys, messages: msgs });
        // Double contrôle : la réponse du modèle passe aussi par les garde-fous.
        const out = safetyCheck(content);
        if (out.kind === 'blocked' && out.category === 'medical') return { content: out.reply, payload: { type: 'safety', category: 'medical' }, engine: provider.name, context: nextContext, privacy };
        return { content, payload: lastPayload, engine: provider.name, context: nextContext, tool: usedTool, privacy };
      } catch (err) {
        logger.warn({ provider: provider.name, err: (err as Error).message }, 'LLM indisponible, bascule locale');
      }
    }
  } else if (context.sensitive) {
    localNote = 'Cette conversation contient des informations personnelles sensibles : elle reste traitée localement. ';
  }
  return {
    content:
      localNote +
      "Je fonctionne en mode local : j'organise une sortie de A à Z (Freedom Planner), je trouve des concerts et spectacles réels, des lieux selon vos besoins, je calcule un trajet en bus ou tram et je fais le point sur votre planning. Essayez « Quels concerts ce week-end ? » ou « Organise ma soirée de vendredi ».",
    payload: { type: 'question', question: 'Que voulez-vous faire ?', quickReplies: ['Quels concerts ce week-end ?', 'Organise ma soirée de vendredi', 'Trouve un restaurant accessible'] },
    engine: 'local',
    context,
    privacy,
  };
}
