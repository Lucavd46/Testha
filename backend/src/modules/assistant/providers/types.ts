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
