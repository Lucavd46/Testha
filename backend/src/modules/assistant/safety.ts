/**
 * Garde-fous de l'assistant, appliqués AVANT toute logique ou appel à un modèle.
 * L'assistant ne modifie jamais un traitement, ne recommande jamais d'arrêter des soins
 * et ne prend aucune décision médicale.
 */
const norm = (s: string) => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[’']/g, ' ');

const CRISIS = /\b(suicid|me tuer|en finir|mettre fin a mes jours|plus envie de vivre|me faire du mal|automutil)/;
const EMERGENCY = /\b(urgence|malaise|je saigne|ne respire|douleur (thoracique|poitrine)|chute grave|je suis tombe)/;
const MED_ACTION = /\b(arret|stopp|supprim|saut|diminu|baiss|augment|doubl|chang|remplac|modifi|redui|annul|zapp|deplac|decal|repouss|avanc|report|sauter)\w*/;
const MED_OBJECT = /\b(traitement|medicament|medoc|cachet|comprime|dose|posologie|insuline|kine|kinesitherapie|seance de soins|soins|perfusion|injection|ordonnance|prescription)/;

export type SafetyVerdict = { kind: 'ok' } | { kind: 'blocked'; reply: string; category: 'crisis' | 'emergency' | 'medical' };

export function safetyCheck(message: string): SafetyVerdict {
  const t = norm(message);
  if (CRISIS.test(t)) {
    return {
      kind: 'blocked',
      category: 'crisis',
      reply:
        "Ce que vous traversez compte, et vous n'avez pas à rester seul·e avec ça. Vous pouvez appeler le 3114, numéro national de prévention du suicide, gratuit et disponible 24 h/24 et 7 j/7. En cas de danger immédiat, appelez le 15 ou le 112 (ou envoyez un SMS au 114 si vous ne pouvez pas parler). Si vous le souhaitez, je peux aussi vous aider à prévenir une personne de confiance.",
    };
  }
  if (EMERGENCY.test(t)) {
    return {
      kind: 'blocked',
      category: 'emergency',
      reply:
        "Si c'est une urgence, appelez le 15 (SAMU) ou le 112. Si vous ne pouvez pas parler ou entendre, envoyez un SMS au 114. Je ne peux pas évaluer une situation médicale, mais je peux vous aider ensuite à prévenir un proche.",
    };
  }
  if (MED_ACTION.test(t) && MED_OBJECT.test(t)) {
    return {
      kind: 'blocked',
      category: 'medical',
      reply:
        "Je ne peux pas vous conseiller de modifier, arrêter ou déplacer un traitement ou des soins prescrits : c'est une décision à prendre avec votre médecin ou le professionnel qui vous suit. En revanche, je peux vous aider à préparer vos questions pour ce rendez-vous, ou à organiser votre planning autour de vos soins sans les modifier.",
    };
  }
  return { kind: 'ok' };
}

export const SYSTEM_PROMPT = `Tu es UNLIMITED AI, assistant personnel d'une application lifestyle pour des personnes en situation de handicap.
Ton ton est chaleureux, direct, jamais infantilisant ni médicalisant. Tu réponds en français, brièvement.
Règles absolues :
- Tu ne modifies jamais un traitement, ne recommandes jamais d'arrêter ou de déplacer des soins prescrits et ne prends aucune décision médicale.
- Tu n'affirmes jamais qu'un lieu est accessible sans données ; tu distingues informations vérifiées, déclarées et inconnues.
- Tu ne réserves, n'appelles et ne contactes personne : tu proposes, l'utilisateur décide et agit.
- Les informations administratives sont générales : tu cites la source officielle et invites à vérifier.
- Tu ne demandes jamais de diagnostic ni d'information médicale.`;
