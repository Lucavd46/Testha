import type { LlmProvider, LlmTool, ToolCapableProvider } from './types';

type Block = { type: 'text'; text: string } | { type: 'tool_use'; id: string; name: string; input: unknown };

/** Adaptateur API Messages d'Anthropic (avec outils). Non activé par défaut ; nécessite AI_API_KEY et AI_MODEL. */
export class AnthropicProvider implements ToolCapableProvider {
  readonly name = 'anthropic';
  constructor(private apiKey: string, private model: string, private baseUrl = 'https://api.anthropic.com') {}

  private async call(body: Record<string, unknown>) {
    const res = await fetch(`${this.baseUrl}/v1/messages`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': this.apiKey, 'anthropic-version': '2023-06-01' },
      body: JSON.stringify({ model: this.model, ...body }),
      signal: AbortSignal.timeout(30_000),
    });
    if (!res.ok) throw new Error(`Anthropic HTTP ${res.status}`);
    return (await res.json()) as { content?: Block[]; stop_reason?: string };
  }

  async generate({ system, messages, maxTokens = 800 }: Parameters<LlmProvider['generate']>[0]) {
    const data = await this.call({ system, max_tokens: maxTokens, messages });
    const text = data.content?.filter((b): b is Extract<Block, { type: 'text' }> => b.type === 'text').map((b) => b.text).join('') ?? '';
    if (!text) throw new Error('Réponse vide');
    return text;
  }

  async generateWithTools({ system, messages, tools, onTool, maxSteps = 4 }: Parameters<ToolCapableProvider['generateWithTools']>[0]) {
    const convo: Array<{ role: 'user' | 'assistant'; content: unknown }> = messages.map((m) => ({ role: m.role, content: m.content }));
    for (let step = 0; step < maxSteps; step++) {
      const data = await this.call({ system, max_tokens: 900, messages: convo, tools: tools as LlmTool[] });
      const blocks = data.content ?? [];
      const uses = blocks.filter((b): b is Extract<Block, { type: 'tool_use' }> => b.type === 'tool_use');
      if (!uses.length || data.stop_reason !== 'tool_use') {
        const text = blocks.filter((b): b is Extract<Block, { type: 'text' }> => b.type === 'text').map((b) => b.text).join('');
        if (!text) throw new Error('Réponse vide');
        return text;
      }
      convo.push({ role: 'assistant', content: blocks });
      const results = [];
      for (const u of uses) {
        let content: string;
        let isError = false;
        try {
          content = JSON.stringify(await onTool(u.name, u.input));
        } catch (e) {
          content = JSON.stringify({ error: (e as Error).message });
          isError = true;
        }
        results.push({ type: 'tool_result', tool_use_id: u.id, content, is_error: isError });
      }
      convo.push({ role: 'user', content: results });
    }
    throw new Error('Trop d’étapes d’outils');
  }
}
