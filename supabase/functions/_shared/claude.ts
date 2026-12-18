// Translates between the Gemini-shaped request used by gemini.ts and the
// Claude Messages API, so retries, fallbacks, cost tracking and safety rules
// stay in one place. A model id starting with "claude-" is sent here.
// The key comes from the ANTHROPIC_API_KEY function secret.

export const CLAUDE_URL = "https://api.anthropic.com/v1/messages";
const VERSION = "2026-10-21";
// Thinking counts toward max_tokens, so a tiny cap (moderation uses 512) could
// be used up before any answer is written.
const MIN_TOKENS_WITH_THINKING = 2048;

export const isClaude = (model: string) => model.startsWith("claude-");

export function claudeKey(): string {
  // deno-lint-ignore no-explicit-any
  return (globalThis as any).Deno?.env?.get("ANTHROPIC_API_KEY") ?? "";
}

/** Gemini schema ("OBJECT", propertyOrdering) -> JSON Schema. */
// deno-lint-ignore no-explicit-any
export function toJsonSchema(s: any): any {
  const out: Record<string, unknown> = {};
  if (s.type) out.type = String(s.type).toLowerCase();
  if (s.description) out.description = s.description;
  if (s.enum) out.enum = s.enum;
  if (s.items) out.items = toJsonSchema(s.items);
  if (s.properties) {
    out.properties = Object.fromEntries(
      Object.entries(s.properties).map(([k, v]) => [k, toJsonSchema(v)]),
    );
    out.required = s.required ?? [];
    out.additionalProperties = false;
  }
  return out;
}

export function claudeRequest(o: {
  apiKey: string;
  model: string;
  system: string;
  // deno-lint-ignore no-explicit-any
  contents: any[];
  schema?: Record<string, unknown>;
  maxOutputTokens?: number;
  thinkingLevel?: string;
}): { headers: Record<string, string>; body: Record<string, unknown> } {
  // deno-lint-ignore no-explicit-any
  const messages: { role: string; content: any[] }[] = [];
  for (const c of o.contents) {
    const role = c.role === "model" ? "assistant" : "user";
    if (!messages.length && role !== "user") continue; // must start with the user
    // deno-lint-ignore no-explicit-any
    const content = c.parts.map((p: any) =>
      p.inlineData
        ? { type: "image", source: { type: "base64", media_type: p.inlineData.mimeType, data: p.inlineData.data } }
        : { type: "text", text: p.text }
    ).filter((b: { type: string; text?: string }) => b.type !== "text" || !!b.text?.trim());
    if (!content.length) continue;
    const last = messages[messages.length - 1];
    if (last?.role === role) last.content.push(...content);
    else messages.push({ role, content });
  }

  const off = o.thinkingLevel === "minimal" || o.thinkingLevel === "off";
  const asked = o.maxOutputTokens ?? 8192;
  const outputConfig: Record<string, unknown> = {};
  if (o.schema) outputConfig.format = { type: "json_schema", schema: toJsonSchema(o.schema) };
  if (!off && o.thinkingLevel) outputConfig.effort = o.thinkingLevel;

  const body: Record<string, unknown> = {
    model: o.model,
    max_tokens: off ? asked : Math.max(asked, MIN_TOKENS_WITH_THINKING),
    system: o.system,
    messages,
    output_config: outputConfig,
  };
  if (off) body.thinking = { type: "disabled" };
  // No temperature: Claude 5.5 models should not be sent sampling settings.
  return {
    headers: {
      "Content-Type": "application/json",
      "x-api-key": o.apiKey,
      "anthropic-version": VERSION,
    },
    body,
  };
}

// The API may change the capitals of an enum value; put them back.
// deno-lint-ignore no-explicit-any
function fixEnums(value: any, schema: any): any {
  if (!schema) return value;
  if (schema.enum && typeof value === "string") {
    return schema.enum.find((e: string) => e.toLowerCase() === value.toLowerCase()) ?? value;
  }
  if (schema.properties && value && typeof value === "object") {
    for (const k of Object.keys(value)) value[k] = fixEnums(value[k], schema.properties[k]);
  }
  return value;
}

/** Claude response -> the Gemini payload shape that gemini.ts reads. */
// deno-lint-ignore no-explicit-any
export function fromClaude(res: any, schema?: Record<string, unknown>): any {
  let text = (Array.isArray(res?.content) ? res.content : [])
    // deno-lint-ignore no-explicit-any
    .filter((b: any) => b?.type === "text").map((b: any) => b.text).join("");
  if (schema && text) {
    try {
      text = JSON.stringify(fixEnums(JSON.parse(text), schema));
    } catch (_) { /* gemini.ts reports invalid JSON */ }
  }
  const u = res?.usage ?? {};
  const n = (v: unknown) => (typeof v === "number" ? v : 0);
  return {
    candidates: [{
      content: { parts: [{ text }] },
      finishReason: res?.stop_reason === "max_tokens" ? "MAX_TOKENS" : "STOP",
    }],
    promptFeedback: res?.stop_reason === "refusal" ? { blockReason: "REFUSAL" } : undefined,
    usageMetadata: {
      promptTokenCount: n(u.input_tokens) + n(u.cache_read_input_tokens) + n(u.cache_creation_input_tokens),
      candidatesTokenCount: n(u.output_tokens), // already includes thinking
      thoughtsTokenCount: 0,
      cachedContentTokenCount: n(u.cache_read_input_tokens),
    },
  };
}
