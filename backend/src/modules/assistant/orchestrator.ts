import type { PlaceCategory } from '@prisma/client';
import { getFullProfile } from '../profile/service';
import { searchPlaces } from '../places/service';
import { loadSlots } from '../calendar/routes';
import { detectConflicts } from '../calendar/conflicts';
import { createPlan } from '../planner/routes';
import { parseIntent } from '../planner/intent';
import { safetyCheck, SYSTEM_PROMPT } from './safety';
import { getProvider } from './providers';
import type { LlmMessage } from './providers/types';
import { logger } from '../../lib/logger';
import { prepareExternalCall } from './privacy';
import { prisma } from '../../lib/prisma';

export type AssistantPayload =
  | { type: 'plan'; planId: string; feasibility: string; title: string }
  | { type: 'places'; places: Array<{ id: string; name: string; accessLevel: string; city: string; isDemo: boolean }> }
  | { type: 'schedule'; from: string; to: string; conflictCount: number }
  | { type: 'safety'; category: string }
  | { type: 'info'; sources: Array<{ label: string; url: string }> };

export interface AssistantReply {
  content: string;
  payload: AssistantPayload | null;
  engine: 'local' | string;
}

const norm = (s: string) => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[’']/g, ' ');

const LEVEL = {
  verified_accessible: 'accessibilité vérifiée',
  declared_accessible: 'accessibilité déclarée',
  partial: 'accessibilité partielle',
  not_accessible: 'non accessible selon les données',
  unknown: 'accessibilité inconnue',
} as const;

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

const fmtDay = (d: Date) => d.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' });
const fmtTime = (d: Date) => d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });

export async function respond(userId: string, message: string, history: LlmMessage[]): Promise<AssistantReply> {
  const safety = safetyCheck(message);
  if (safety.kind === 'blocked') return { content: safety.reply, payload: { type: 'safety', category: safety.category }, engine: 'local' };

  const profile = await getFullProfile(userId);
  const r = route(message);

  if (r === 'plan') {
    const plan = await createPlan(userId, message);
    const c = plan.content;
    const head =
      c.feasibility === 'blocked'
        ? "Je n'ai pas pu construire de plan complet."
        : c.feasibility === 'ready'
          ? 'Votre plan est prêt.'
          : "J'ai préparé un plan, avec quelques points à confirmer.";
    const lines = [
      `${head} ${c.place ? `Lieu proposé : ${c.place.name} (${LEVEL[c.place.accessLevel]}${c.place.isDemo ? ', démo' : ''}).` : ''}`.trim(),
      ...c.feasibilityReasons.map((x) => `• ${x}`),
      c.window ? `Départ conseillé vers ${fmtTime(new Date(c.window.departure))}, retour estimé à ${fmtTime(new Date(c.window.homeArrival))}.` : '',
      'Ouvrez le plan pour voir les 8 étapes et le valider. Rien n’est réservé sans vous.',
    ].filter(Boolean);
    return { content: lines.join('\n'), payload: { type: 'plan', planId: plan.id, feasibility: c.feasibility, title: plan.title }, engine: 'local' };
  }

  if (r === 'find') {
    const intent = parseIntent(message, new Date());
    const known = await prisma.place.findMany({ distinct: ['city'], select: { city: true } });
    const cities = known.map((k) => k.city);
    const city = cities.find((c) => norm(message).includes(norm(c))) ?? profile.city ?? undefined;
    const { items: places } = await searchPlaces(
      { categories: intent.categories.length ? (intent.categories as PlaceCategory[]) : undefined, city, excludeUnmet: true, limit: 5 },
      profile.sensitive,
    );
    if (!places.length) {
      return {
        content: `Je n'ai trouvé aucun lieu correspondant${city ? ` à ${city}` : ''} qui ne contredise pas vos besoins déclarés. Essayez la carte Explorer pour élargir la recherche.`,
        payload: { type: 'places', places: [] },
        engine: 'local',
      };
    }
    const lines = places.map((p) => {
      const unknown = p.needs.filter((n) => n.result === 'unknown').length;
      return `• ${p.name} — ${LEVEL[p.accessLevel]}${unknown ? `, ${unknown} point(s) à confirmer` : ''}${p.isDemo ? ' (démo)' : ''}`;
    });
    return {
      content: [`Voici ce que je propose${city ? ` à ${city}` : ''}, classé selon vos besoins :`, ...lines, 'Envie d’en faire une sortie ? Dites par exemple « Organise une soirée là-bas samedi ».'].join('\n'),
      payload: { type: 'places', places: places.map((p) => ({ id: p.id, name: p.name, accessLevel: p.accessLevel, city: p.city, isDemo: p.isDemo })) },
      engine: 'local',
    };
  }

  if (r === 'schedule') {
    const from = new Date();
    from.setHours(0, 0, 0, 0);
    const to = new Date(from.getTime() + 7 * 86400_000);
    const { events, routines, slots } = await loadSlots(userId, from, to);
    const conflicts = detectConflicts(slots);
    const byDay = new Map<string, string[]>();
    for (const e of events) {
      const k = fmtDay(e.startAt);
      byDay.set(k, [...(byDay.get(k) ?? []), `${fmtTime(e.startAt)} ${e.title}${e.isFixed ? ' (fixe)' : ''}`]);
    }
    const lines = [
      events.length ? `Vos 7 prochains jours : ${events.length} engagement(s), plus ${routines.length} créneau(x) de routine.` : 'Rien de prévu dans votre planning pour les 7 prochains jours.',
      ...[...byDay.entries()].map(([d, items]) => `${d[0].toUpperCase()}${d.slice(1)} : ${items.join(' · ')}`),
      ...(conflicts.length ? [`${conflicts.length} conflit(s) détecté(s) :`, ...conflicts.map((c) => `• ${c.suggestion}`)] : events.length ? ['Aucun conflit détecté.'] : []),
      'Je ne déplace jamais les soins ni l’aide humaine : les suggestions ne concernent que les éléments déplaçables.',
    ];
    return { content: lines.join('\n'), payload: { type: 'schedule', from: from.toISOString(), to: to.toISOString(), conflictCount: conflicts.length }, engine: 'local' };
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
    };
  }

  if (r === 'smalltalk') {
    return {
      content: `Salut ${profile.displayName} ! Dites-moi une envie (« Je veux aller à un concert samedi soir avec mes amis »), demandez un lieu (« Trouve un restaurant accessible ») ou votre semaine (« Mes rendez-vous cette semaine »).`,
      payload: null,
      engine: 'local',
    };
  }

  // Question ouverte : modèle externe seulement si configuré, consenti, sans donnée de santé et dans le budget.
  const provider = getProvider();
  let localNote = '';
  if (provider) {
    const decision = await prepareExternalCall(userId, profile.aiExternalConsent, message, history);
    if (!decision.allowed) {
      localNote =
        decision.reason === 'health_data'
          ? 'Votre message contient des informations de santé : je ne l’envoie à aucun service externe. '
          : decision.reason === 'budget_exceeded'
            ? 'Le quota quotidien de l’assistant avancé est atteint. '
            : '';
    } else {
      try {
        // Contexte minimal et non identifiant : ni nom, ni besoins, ni routines.
        const context = `Contexte non sensible${profile.city ? ` : ville ${profile.city}` : ''}${profile.interests.length ? `, centres d'intérêt : ${profile.interests.join(', ')}` : ''}.`;
        const content = await provider.generate({ system: `${SYSTEM_PROMPT}\n${context}`, messages: [...decision.history, { role: 'user', content: decision.message }] });
        // Double contrôle : la réponse du modèle passe aussi par les garde-fous.
        const out = safetyCheck(content);
        if (out.kind === 'blocked' && out.category === 'medical') return { content: out.reply, payload: { type: 'safety', category: 'medical' }, engine: provider.name };
        return { content, payload: null, engine: provider.name };
      } catch (err) {
        logger.warn({ provider: provider.name, err: (err as Error).message }, 'LLM indisponible, bascule locale');
      }
    }
  }
  return {
    content:
      localNote +
      "Je fonctionne en mode local : je sais organiser une sortie de A à Z (Freedom Planner), trouver des lieux selon vos besoins d'accessibilité et faire le point sur votre planning. Essayez « Organise ma soirée de vendredi » ou « Trouve-moi un concert accessible ».",
    payload: null,
    engine: 'local',
  };
}
