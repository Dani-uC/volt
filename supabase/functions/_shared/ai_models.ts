// Central model configuration for every Gemini call in Volt.
//
// * Three tiers (lite / standard / pro). Model ids come from environment
//   variables, so a model can be swapped in the Supabase dashboard without
//   touching code.
// * A price table (USD per 1M tokens) used for cost estimates. Prices change:
//   override them with AI_PRICING_JSON, e.g.
//   {"gemini-2.5-flash":{"in":0.3,"out":2.5,"cached":0.03}}
// * Pure module (no network) so it is unit-tested with plain Node/Deno.

export type Tier = "lite" | "standard" | "pro";

export type EnvGet = (name: string) => string | undefined;

// deno-lint-ignore no-explicit-any
const denoEnv: EnvGet = (n) => (globalThis as any).Deno?.env?.get(n);

/**
 * Launch defaults. Every one is overridden by a Supabase secret, so a model
 * can change without a code change.
 *   gemini-3.5-flash-lite  stable; $0.30 in / $2.50 out; thinking minimal..high
 *   gemini-3.8-flash       stable; $0.75/$3.75 until 2026-12-31, then $1.50/$7.50;
 *                          thinking low|medium|high ("minimal" is an ERROR)
 * Sources are listed in AI_COST_ROUTING.md.
 */
export const DEFAULT_MODELS = {
  lite: "gemini-3.5-flash-lite",
  standard: "gemini-3.8-flash",
} as const;

export interface Price {
  /** USD per 1M input tokens. */
  in: number;
  /** USD per 1M output tokens (thinking tokens are billed as output). */
  out: number;
  /** USD per 1M cached input tokens. */
  cached: number;
}

/** A price that applies from [from] (UTC date, inclusive). */
export interface PriceStep extends Price {
  from: string;
}

/**
 * Price schedule per model, oldest step first. Gemini 3.8 Flash has an
 * introductory price that ends on 2026-12-31; costs from 2027-01-01 use the
 * higher step automatically.
 */
export const DEFAULT_SCHEDULE: Record<string, PriceStep[]> = {
  "claude-haiku-5-5": [{ from: "2000-01-01", in: 0.10, out: 0.50, cached: 0.01 }], // prompts up to 100k
  "gemini-3.5-flash-lite": [{ from: "2000-01-01", in: 0.30, out: 2.50, cached: 0.03 }],
  "gemini-3.8-flash": [
    { from: "2000-01-01", in: 0.75, out: 3.75, cached: 0.075 },
    { from: "2027-01-01", in: 1.50, out: 7.50, cached: 0.15 },
  ],
  "gemini-3.6-flash": [
    { from: "2000-01-01", in: 0.75, out: 3.75, cached: 0.075 },
    { from: "2027-01-01", in: 1.50, out: 7.50, cached: 0.15 },
  ],
  "gemini-3.5-flash": [{ from: "2000-01-01", in: 1.50, out: 9.00, cached: 0.15 }],
  "gemini-3.1-flash-lite": [{ from: "2000-01-01", in: 0.25, out: 1.50, cached: 0.025 }],
  "gemini-2.5-flash": [{ from: "2000-01-01", in: 0.30, out: 2.50, cached: 0.03 }],
  "gemini-2.5-flash-lite": [{ from: "2000-01-01", in: 0.10, out: 0.40, cached: 0.01 }],
  "gemini-2.5-pro": [{ from: "2000-01-01", in: 1.25, out: 10.0, cached: 0.125 }],
};

export type PriceTable = Record<string, PriceStep[]>;

/** Used for a model that is not in the table: deliberately on the high side. */
export const UNKNOWN_PRICE: Price = { in: 1.50, out: 9.00, cached: 0.15 };

/** AI_PRICING_JSON replaces a model's schedule: {"model":{"in":1,"out":2,"cached":0.1}}. */
export function loadPrices(env: EnvGet = denoEnv): PriceTable {
  const table: PriceTable = JSON.parse(JSON.stringify(DEFAULT_SCHEDULE));
  const raw = env("AI_PRICING_JSON");
  if (!raw) return table;
  try {
    const over = JSON.parse(raw);
    for (const [model, p] of Object.entries(over ?? {})) {
      const q = p as Partial<Price>;
      if (typeof q?.in === "number" && typeof q?.out === "number") {
        table[model] = [{
          from: "2000-01-01",
          in: q.in,
          out: q.out,
          cached: typeof q.cached === "number" ? q.cached : q.in * 0.1,
        }];
      }
    }
  } catch (_) { /* ignore a malformed override */ }
  return table;
}

export function priceAt(model: string, table: PriceTable, at: Date): Price {
  const steps = table[model];
  if (!steps || steps.length === 0) return UNKNOWN_PRICE;
  const day = at.toISOString().slice(0, 10);
  let cur = steps[0];
  for (const st of steps) if (st.from <= day) cur = st;
  return cur;
}

export interface TokenUse {
  model: string;
  promptTokens: number;
  outputTokens: number;
  thinkingTokens: number;
  cachedTokens: number;
}

/** Estimated USD cost of one billed Gemini response. */
export function estimateCost(
  u: TokenUse,
  prices: PriceTable = loadPrices(),
  at: Date = new Date(),
): number {
  const p = priceAt(u.model, prices, at);
  // promptTokenCount already includes the cached part.
  const cached = Math.min(u.cachedTokens, u.promptTokens);
  const fresh = u.promptTokens - cached;
  const usd = (fresh * p.in + cached * p.cached + (u.outputTokens + u.thinkingTokens) * p.out) /
    1_000_000;
  return Math.round(usd * 1e8) / 1e8;
}

export interface ModelConfig {
  /** false = routing off: everything runs on the standard model (old behaviour). */
  routing: boolean;
  models: Record<Tier, string>;
  /** true only when GEMINI_MODEL_PRO names a model different from standard. */
  proEnabled: boolean;
}

export function loadModelConfig(env: EnvGet = denoEnv): ModelConfig {
  const pick = (name: string, fallback: string) => {
    const v = env(name)?.trim();
    return v ? v : fallback;
  };
  const standard = pick("GEMINI_MODEL_STANDARD", pick("GEMINI_ASSISTANT_MODEL", DEFAULT_MODELS.standard));
  // No separate Pro model at launch: the pro tier IS the standard model (run
  // with higher thinking). Set GEMINI_MODEL_PRO later to give it its own model.
  const pro = pick("GEMINI_MODEL_PRO", standard);
  return {
    routing: (env("AI_ROUTING_ENABLED") ?? "true").toLowerCase() !== "false",
    models: { lite: pick("GEMINI_MODEL_LITE", DEFAULT_MODELS.lite), standard, pro },
    proEnabled: pro !== standard,
  };
}

/**
 * Models to move to when the chosen one is unavailable, best first.
 * [forCircuits] (build/modify/repair requests) never includes the lite model:
 * an outage must not quietly hand circuit generation to a weaker model.
 */
export function fallbackChain(
  tier: Tier,
  cfg: ModelConfig,
  extra?: string,
): string[] {
  const m = cfg.models;
  // Lite may move UP to Standard (or the optional stronger model). Standard /
  // Pro may only use the separately configured stronger model, or an explicitly
  // configured extra model that is not a Lite-class model. They NEVER drop to
  // Lite: when nothing is left the caller gets a controlled failure instead of
  // a silently weaker answer (circuits, troubleshooting, repairs, and the
  // moderation second opinion all depend on this).
  const order: string[] = tier === "lite" ? [m.standard, m.pro] : tier === "standard" ? [m.pro] : [m.standard];
  if (extra) order.unshift(extra);
  const weak = (x: string) => x === m.lite || isFlashLite(x);
  return order.filter((x, i, a) =>
    !!x && a.indexOf(x) === i && x !== m[tier] && (tier === "lite" || !weak(x))
  );
}

export type Effort = "off" | "low" | "medium" | "high";

const is25 = (model: string) => /^gemini-2\.5/.test(model);
/** Gemini 3.7+ / 4 reject thinkingLevel "minimal" (documented as an error). */
const rejectsMinimal = (model: string) => /^gemini-(3\.[7-9]|[4-9])/.test(model);

/**
 * Thinking settings valid for [model]: a token budget for 2.5, a level for 3+.
 * "off" is "minimal" where supported and the cheapest valid level elsewhere.
 */
export function thinkingBoth(
  model: string,
  want: Effort,
): { thinkingBudget: number; thinkingLevel: string } {
  const budget = { off: 0, low: 512, medium: 1024, high: 4096 }[want];
  const level = want === "off" ? (rejectsMinimal(model) ? "low" : "minimal") : want;
  return {
    thinkingBudget: /pro/.test(model) && budget === 0 ? 128 : budget,
    thinkingLevel: level,
  };
}

/** Callback for generateJson: settings for whichever model is being tried. */
export const thinkingFn = (want: Effort) => (model: string) => {
  const t = thinkingBoth(model, want);
  return is25(model) ? { thinkingBudget: t.thinkingBudget } : { thinkingLevel: t.thinkingLevel };
};

export const isGemini25 = is25;
export const isFlashLite = (model: string) => /flash-lite/.test(model);

// ------------------------------------------------------------ cost upper bounds

/** Rough prompt size: text at ~3.5 chars/token (conservative) + a flat allowance per image. */
export function estimatePromptTokens(
  system: string,
  // deno-lint-ignore no-explicit-any
  contents: any[],
  perImage = 2500,
): number {
  let chars = system.length;
  let images = 0;
  for (const c of contents) {
    for (const part of c?.parts ?? []) {
      if (typeof part?.text === "string") chars += part.text.length;
      else if (part?.inlineData) images++;
    }
  }
  return Math.ceil(chars / 3.5) + images * perImage;
}

/**
 * Upper bound (USD) of ONE generate call: the prompt plus the full output cap
 * (thinking is part of the output cap on Gemini 3.x), at the dearest model the
 * call could be served by (the chosen model and its fallbacks), times the number
 * of billed responses one call can produce (the first answer plus one retry for
 * unusable JSON). Cached-token discounts are ignored on purpose.
 */
export function worstCaseCallUsd(o: {
  models: string[];
  promptTokens: number;
  maxOutputTokens: number;
  responses?: number;
  prices?: PriceTable;
  at?: Date;
}): number {
  const table = o.prices ?? loadPrices();
  const at = o.at ?? new Date();
  let worst = 0;
  for (const model of o.models) {
    const p = priceAt(model, table, at);
    const one = (o.promptTokens * p.in + o.maxOutputTokens * p.out) / 1e6;
    if (one > worst) worst = one;
  }
  return Math.ceil(worst * (o.responses ?? 2) * 1e6) / 1e6;
}
