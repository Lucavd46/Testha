export interface LlmMessage {
  role: 'user' | 'assistant';
  content: string;
}

/**
 * Contrat indépendant du fournisseur. Toute implémentation doit :
 *  - ne recevoir que le minimum de données (jamais les champs sensibles chiffrés) ;
 *  - lever une erreur explicite en cas d'échec (l'orchestrateur bascule alors sur le mode local).
 */
export interface LlmProvider {
  readonly name: string;
  generate(input: { system: string; messages: LlmMessage[]; maxTokens?: number }): Promise<string>;
}

export interface LlmTool {
  name: string;
  description: string;
  input_schema: Record<string, unknown>;
}

/** Fournisseur capable d'appeler des outils métier typés (boucle limitée, côté serveur). */
export interface ToolCapableProvider extends LlmProvider {
  generateWithTools(input: {
    system: string;
    messages: LlmMessage[];
    tools: LlmTool[];
    /** Exécute un outil et renvoie le résultat minimisé destiné au modèle. */
    onTool: (name: string, input: unknown) => Promise<unknown>;
    maxSteps?: number;
  }): Promise<string>;
}

export const isToolCapable = (p: LlmProvider): p is ToolCapableProvider => typeof (p as ToolCapableProvider).generateWithTools === 'function';
