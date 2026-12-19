import type { LlmProvider } from './types';

/** Adaptateur API Messages d'Anthropic. Non activé par défaut ; nécessite AI_API_KEY et AI_MODEL. */
export class AnthropicProvider implements LlmProvider {
  readonly name = 'anthropic';
  constructor(private apiKey: string, private model: string, private baseUrl = 'https://api.anthropic.com') {}

  async generate({ system, messages, maxTokens = 800 }: Parameters<LlmProvider['generate']>[0]) {
    const res = await fetch(`${this.baseUrl}/v1/messages`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': this.apiKey, 'anthropic-version': '2023-06-01' },
      body: JSON.stringify({ model: this.model, system, max_tokens: maxTokens, messages }),
      signal: AbortSignal.timeout(30_000),
    });
    if (!res.ok) throw new Error(`Anthropic HTTP ${res.status}`);
    const data = (await res.json()) as { content?: Array<{ type: string; text?: string }> };
    const text = data.content?.filter((b) => b.type === 'text').map((b) => b.text).join('') ?? '';
    if (!text) throw new Error('Réponse vide');
    return text;
  }
}
