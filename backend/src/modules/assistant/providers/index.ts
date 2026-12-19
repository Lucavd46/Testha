import { config } from '../../../config';
import { AnthropicProvider } from './anthropic';
import { OpenAICompatibleProvider } from './openaiCompatible';
import type { LlmProvider } from './types';

let override: LlmProvider | null | undefined;
/** Tests uniquement : remplace le fournisseur (undefined = configuration normale). */
export function setProviderForTests(p: LlmProvider | null | undefined) {
  if (process.env.NODE_ENV !== 'test') throw new Error('setProviderForTests est réservé aux tests');
  override = p;
}

/** Retourne le fournisseur configuré, ou null en mode local (par défaut). */
export function getProvider(): LlmProvider | null {
  if (override !== undefined) return override;
  if (config.AI_PROVIDER === 'anthropic' && config.AI_API_KEY && config.AI_MODEL) {
    return new AnthropicProvider(config.AI_API_KEY, config.AI_MODEL, config.AI_BASE_URL || undefined);
  }
  if (config.AI_PROVIDER === 'openai-compatible' && config.AI_MODEL && config.AI_BASE_URL) {
    return new OpenAICompatibleProvider(config.AI_API_KEY, config.AI_MODEL, config.AI_BASE_URL);
  }
  return null;
}
