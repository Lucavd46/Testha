import type { LlmProvider } from './types';

/** Adaptateur générique « chat completions » (OpenAI, Mistral, serveurs locaux type vLLM/Ollama…). */
export class OpenAICompatibleProvider implements LlmProvider {
  readonly name = 'openai-compatible';
  constructor(private apiKey: string | undefined, private model: string, private baseUrl: string) {}

  async generate({ system, messages, maxTokens = 800 }: Parameters<LlmProvider['generate']>[0]) {
    const res = await fetch(`${this.baseUrl.replace(/\/$/, '')}/chat/completions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', ...(this.apiKey ? { authorization: `Bearer ${this.apiKey}` } : {}) },
      body: JSON.stringify({ model: this.model, max_tokens: maxTokens, messages: [{ role: 'system', content: system }, ...messages] }),
      signal: AbortSignal.timeout(30_000),
    });
    if (!res.ok) throw new Error(`LLM HTTP ${res.status}`);
    const data = (await res.json()) as { choices?: Array<{ message?: { content?: string } }> };
    const text = data.choices?.[0]?.message?.content ?? '';
    if (!text) throw new Error('Réponse vide');
    return text;
  }
}
