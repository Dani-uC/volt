// Minimal, dependency-free AI client used by both Edge Functions. Speaks to
// Gemini, or to Claude (see claude.ts) when the model id starts with "claude-".
//
// * The API key only ever comes from the function's secrets
//   (GEMINI_API_KEY) and is sent in the x-goog-api-key header.
// * Handles the free tier's realities: HTTP 429 (RESOURCE_EXHAUSTED), 5xx,
//   timeouts. Retries with exponential backoff + jitter, honours the
//   server's Retry-After / retryDelay hint, never sleeps past the caller's
//   overall deadline, and can fall back to a second model on 429.
// * Switching free -> Paid Tier 1 needs NO code change: attach billing to
//   the same Google project / use a paid key, then (optionally) raise the
//   MODERATION_* / ASSISTANT_* quota env vars. See README_AI_FEATURES.md.

import { CLAUDE_URL, claudeKey, claudeRequest, fromClaude, isClaude } from "./claude.ts";
import { readClaudeStream, readGeminiStream } from "./model_stream.ts";
import type { ModelProgress } from "./model_stream.ts";

export type GeminiPart =
  | { text: string }
  | { inlineData: { mimeType: string; data: string } };

export interface GeminiContent {
  role: "user" | "model";
  parts: GeminiPart[];
}

export class GeminiError extends Error {
  status: number;
  /** True when trying again later could succeed (429 / 5xx / timeout). */
  retryable: boolean;
  /** "quota" | "timeout" | "blocked" | "bad_response" | "truncated" | "http" | "config" */
  kind: string;
  retryAfterMs?: number;
  /** Billed responses seen before this error was thrown (see GenerateResult.ledger). */
  ledger: UsageEntry[] = [];

  constructor(
    message: string,
    status: number,
    kind: string,
    retryable: boolean,
    retryAfterMs?: number,
  ) {
    super(message);
    this.name = "GeminiError";
    this.status = status;
    this.kind = kind;
    this.retryable = retryable;
    this.retryAfterMs = retryAfterMs;
  }
}

export interface GenerateOptions {
  apiKey: string;
  /** For claude-* models; defaults to the ANTHROPIC_API_KEY secret. */
  anthropicApiKey?: string;
  model: string;
  /** Tried instead of [model] after a 429 (e.g. a lighter model with its own quota). */
  fallbackModel?: string;
  /**
   * Ordered models to move to when the current one is rate limited, slow,
   * overloaded (5xx) or does not exist (404). Each is tried at most once.
   */
  fallbackModels?: string[];
  system: string;
  contents: GeminiContent[];
  /** Gemini responseSchema (OpenAPI subset). Omit for free-form JSON. */
  schema?: Record<string, unknown>;
  temperature?: number;
  maxOutputTokens?: number;
  /** Per-attempt timeout. */
  timeoutMs?: number;
  /** Total time budget across all attempts and sleeps. */
  deadlineMs?: number;
  maxAttempts?: number;
  /** Gemini 2.5 models only (tokens; 0 = off where allowed). Not sent to Gemini 3+. */
  /** Per-model thinking settings; wins over thinkingBudget / thinkingLevel. */
  thinkingFor?: (model: string) => { thinkingBudget?: number; thinkingLevel?: string };
  thinkingBudget?: number;
  /** Gemini 3+ models only ("minimal" | "low" | "medium" | "high"). Not sent to 2.5. */
  thinkingLevel?: string;
  /**
   * Stream the answer and report progress. The time limit then applies to
   * silence, not to the whole attempt, so a long answer is not cut off.
   */
  onProgress?: (p: ModelProgress) => void;
  /** Test seam. */
  fetchImpl?: typeof fetch;
  sleepImpl?: (ms: number) => Promise<void>;
  /** Where failed attempts are logged (default console.warn). */
  logImpl?: (message: string) => void;
}

export interface GenerateResult {
  /** Parsed JSON value returned by the model. */
  data: unknown;
  rawText: string;
  model: string;
  attempts: number;
  latencyMs: number;
  usage?: { promptTokens?: number; outputTokens?: number };
  /**
   * Every billed response of this call (also unusable ones that were retried),
   * so cost accounting never misses a paid attempt.
   */
  ledger: UsageEntry[];
}

export interface UsageEntry {
  model: string;
  promptTokens: number;
  outputTokens: number;
  thinkingTokens: number;
  cachedTokens: number;
}

function usageEntry(model: string, meta: any): UsageEntry | null {
  if (!meta || typeof meta !== "object") return null;
  const n = (v: unknown) => (typeof v === "number" && Number.isFinite(v) ? v : 0);
  return {
    model,
    promptTokens: n(meta.promptTokenCount),
    outputTokens: n(meta.candidatesTokenCount),
    thinkingTokens: n(meta.thoughtsTokenCount),
    cachedTokens: n(meta.cachedContentTokenCount),
  };
}

const BASE = "https://generativelanguage.googleapis.com/v1beta/models";

const defaultSleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));

/** "12s", "0.5s", "12.893074872s" -> milliseconds. */
export function parseRetryDelay(value: unknown): number | undefined {
  if (typeof value !== "string") return undefined;
  const m = /^(\d+(?:\.\d+)?)s$/.exec(value.trim());
  return m ? Math.round(parseFloat(m[1]) * 1000) : undefined;
}

/** Pull the retry hint out of a Gemini error payload / Retry-After header. */
export function retryHintMs(
  headers: Headers | undefined,
  payload: any,
): number | undefined {
  const h = headers?.get("retry-after");
  if (h) {
    const secs = Number(h);
    if (Number.isFinite(secs)) return Math.round(secs * 1000);
  }
  const details = payload?.error?.details;
  if (Array.isArray(details)) {
    for (const d of details) {
      const ms = parseRetryDelay(d?.retryDelay);
      if (ms !== undefined) return ms;
    }
  }
  return undefined;
}

/** True when a 429 looks like a per-DAY quota (retrying within seconds is pointless). */
export function looksLikeDailyQuota(payload: any): boolean {
  const text = JSON.stringify(payload?.error ?? {}).toLowerCase();
  return text.includes("spend_limit") || text.includes("perday") || text.includes("per day") ||
    text.includes("requests_per_day") || text.includes("daily");
}

function stripFences(text: string): string {
  const t = text.trim();
  const m = /^```(?:json)?\s*([\s\S]*?)\s*```$/i.exec(t);
  return m ? m[1] : t;
}

export function extractText(body: any): string {
  const cand = body?.candidates?.[0];
  const parts = cand?.content?.parts;
  if (!Array.isArray(parts)) return "";
  return parts
    .filter((p: any) => !p?.thought)
    .map((p: any) => (typeof p?.text === "string" ? p.text : ""))
    .join("");
}

/** Calls Gemini; every billed response is recorded on the result or the error. */
export async function generateJson(opts: GenerateOptions): Promise<GenerateResult> {
  const ledger: UsageEntry[] = [];
  try {
    return await run(opts, ledger);
  } catch (e) {
    if (e instanceof GeminiError) e.ledger = ledger;
    throw e;
  }
}

async function run(opts: GenerateOptions, ledger: UsageEntry[]): Promise<GenerateResult> {
  const fetchFn = opts.fetchImpl ?? fetch;
  const sleep = opts.sleepImpl ?? defaultSleep;
  const log = opts.logImpl ?? ((m: string) => console.warn(m));
  const started = Date.now();
  const deadline = started + (opts.deadlineMs ?? 45_000);
  const maxAttempts = opts.maxAttempts ?? 4;
  const perAttempt = opts.timeoutMs ?? 25_000;

  const chain = [
    opts.model,
    ...(opts.fallbackModels ?? []),
    ...(opts.fallbackModel ? [opts.fallbackModel] : []),
  ].filter((m, i, a) => !!m && a.indexOf(m) === i);
  let modelIdx = 0;
  let model = chain[0];
  /** Moves to the next untried model; false when there is none. */
  const advance = (): boolean => {
    if (modelIdx + 1 >= chain.length) return false;
    modelIdx++;
    model = chain[modelIdx];
    return true;
  };
  // Unusable-but-billed answers (empty / invalid JSON) are retried at most
  // once: every such answer is paid for.
  let badRetries = 0;
  let last: GeminiError | null = null;

  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    const remaining = deadline - Date.now();
    if (remaining <= 500) break;
    const attemptModel = model;
    const attemptStarted = Date.now();
    const claude = isClaude(attemptModel);
    const key = claude ? (opts.anthropicApiKey ?? claudeKey()) : opts.apiKey;
    if (!key) {
      const name = claude ? "ANTHROPIC_API_KEY" : "GEMINI_API_KEY";
      throw new GeminiError(`${name} is not configured`, 500, "config", false);
    }

    const generationConfig: Record<string, unknown> = {
      temperature: opts.temperature ?? 0.2,
      responseMimeType: "application/json",
    };
    if (opts.schema) generationConfig.responseSchema = opts.schema;
    if (opts.maxOutputTokens) generationConfig.maxOutputTokens = opts.maxOutputTokens;
    // The two settings are per model family: Gemini 2.5 takes a token budget,
    // Gemini 3+ takes a level (sending a budget to Gemini 3 is deprecated, and
    // sending both is an error). This also keeps a fallback model of a
    // different family working.
    // [thinkingFor] (when given) decides per attempt model, so a fallback to a
    // model that rejects the value (e.g. "minimal" on Gemini 3.8 Flash) still
    // gets a valid setting.
    const think = opts.thinkingFor
      ? opts.thinkingFor(model)
      : { thinkingBudget: opts.thinkingBudget, thinkingLevel: opts.thinkingLevel };
    const is25 = /^gemini-2\.5/.test(model);
    if (is25 && think.thinkingBudget !== undefined) {
      generationConfig.thinkingConfig = { thinkingBudget: think.thinkingBudget };
    } else if (!is25 && think.thinkingLevel !== undefined) {
      generationConfig.thinkingConfig = { thinkingLevel: think.thinkingLevel };
    }

    const controller = new AbortController();
    const stream = opts.onProgress;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const arm = (ms: number) => {
      clearTimeout(timer);
      timer = setTimeout(
        () => controller.abort(),
        Math.max(0, Math.min(ms, deadline - Date.now())),
      );
    };
    // A model may think silently for a while before the first streamed piece.
    arm(stream ? Math.max(perAttempt, 90_000) : perAttempt);
    if (stream && attempt > 1) stream({ type: "retry" });

    let retryAfter: number | undefined;
    try {
      const request = claude
        ? claudeRequest({
          apiKey: key,
          model: attemptModel,
          system: opts.system,
          contents: opts.contents,
          schema: opts.schema,
          maxOutputTokens: opts.maxOutputTokens,
          thinkingLevel: think.thinkingLevel,
        })
        : {
          headers: { "Content-Type": "application/json", "x-goog-api-key": key },
          body: {
            systemInstruction: { parts: [{ text: opts.system }] },
            contents: opts.contents,
            generationConfig,
          },
        };
      if (stream) {
        const b = request.body as any;
        if (claude) {
          b.stream = true;
          if (b.thinking?.type !== "disabled") {
            b.thinking = { type: "adaptive", display: "summarized" };
          }
        } else {
          generationConfig.thinkingConfig = {
            ...(generationConfig.thinkingConfig as object | undefined),
            includeThoughts: true,
          };
        }
      }
      const method = stream ? "streamGenerateContent?alt=sse" : "generateContent";
      const res = await fetchFn(claude ? CLAUDE_URL : `${BASE}/${model}:${method}`, {
        method: "POST",
        headers: request.headers,
        body: JSON.stringify(request.body),
        signal: controller.signal,
      });
      let payload: any = null;
      if (stream && res.ok && res.body) {
        arm(Math.max(perAttempt, 90_000));
        const read = claude ? readClaudeStream : readGeminiStream;
        // After the first bytes, give up only if it goes quiet.
        payload = await read(res.body, stream, () => arm(perAttempt));
      } else {
        try {
          payload = await res.json();
        } catch (_) { /* non-JSON error body */ }
      }
      clearTimeout(timer);

      if (res.ok) {
        if (claude) payload = fromClaude(payload, opts.schema);
        const billed = usageEntry(attemptModel, payload?.usageMetadata);
        if (billed) ledger.push(billed);
        const block = payload?.promptFeedback?.blockReason;
        if (block) {
          throw new GeminiError(
            `Gemini blocked the request (${block})`,
            200,
            "blocked",
            false,
          );
        }
        const text = extractText(payload);
        if (!text) {
          const fr = payload?.candidates?.[0]?.finishReason ?? "unknown";
          if (fr === "MAX_TOKENS") {
            // The answer was cut off by the output limit: asking again with the
            // same limit would just pay for another cut-off answer.
            throw new GeminiError(
              "Gemini hit the output token limit",
              200,
              "truncated",
              false,
            );
          }
          // MAX_TOKENS / SAFETY / empty: not worth hammering, but one retry is cheap.
          last = new GeminiError(
            `Gemini returned no text (finishReason=${fr})`,
            200,
            fr === "SAFETY" ? "blocked" : "bad_response",
            fr !== "SAFETY" && badRetries < 1,
          );
          badRetries++;
          if (!last.retryable) throw last;
          await sleep(Math.min(600 * attempt, Math.max(0, deadline - Date.now() - 500)));
          continue;
        }
        let data: unknown;
        try {
          data = JSON.parse(stripFences(text));
        } catch (_) {
          if (payload?.candidates?.[0]?.finishReason === "MAX_TOKENS") {
            throw new GeminiError("Gemini hit the output token limit", 200, "truncated", false);
          }
          badRetries++;
          last = new GeminiError(
            "Gemini returned invalid JSON",
            200,
            "bad_response",
            badRetries <= 1,
          );
          if (!last.retryable) throw last;
          await sleep(Math.min(600 * attempt, Math.max(0, deadline - Date.now() - 500)));
          continue;
        }
        return {
          data,
          rawText: text,
          model,
          attempts: attempt,
          latencyMs: Date.now() - started,
          usage: {
            promptTokens: payload?.usageMetadata?.promptTokenCount,
            outputTokens: payload?.usageMetadata?.candidatesTokenCount,
          },
          ledger,
        };
      }

      // ---- HTTP error ----
      retryAfter = retryHintMs(res.headers, payload);
      const msg = payload?.error?.message ?? `HTTP ${res.status}`;
      if (res.status === 429) {
        const daily = looksLikeDailyQuota(payload);
        last = new GeminiError(
          `Gemini rate limit: ${msg}`,
          429,
          "quota",
          !daily,
          retryAfter,
        );
        // A different model has its own quota bucket: try it immediately.
        if (advance()) continue;
        if (daily) throw last;
      } else if (res.status === 404 && advance()) {
        // The configured model id no longer exists / is not enabled for this
        // key: move to the next model instead of failing the user.
        log(`gemini model not found: ${attemptModel}; switching to ${model}`);
        continue;
      } else if (res.status >= 500) {
        last = new GeminiError(`Gemini server error: ${msg}`, res.status, "http", true, retryAfter);
        // An overloaded model that fails twice: try the next one.
        if (attempt >= 2) advance();
      } else {
        // 400 / 401 / 403 / 404: our request or key is wrong; retrying is useless.
        throw new GeminiError(`Gemini rejected the request: ${msg}`, res.status, "http", false);
      }
    } catch (e) {
      clearTimeout(timer);
      if (e instanceof GeminiError) {
        if (!e.retryable) throw e;
        last = e;
      } else if ((e as Error)?.name === "AbortError") {
        last = new GeminiError("Gemini request timed out", 408, "timeout", true);
        // A slow model: use the next one for the next attempt instead of
        // waiting on the same one again.
        advance();
      } else {
        last = new GeminiError(`Network error: ${(e as Error)?.message}`, 0, "http", true);
      }
    }

    // Every path that gets here was a failed attempt: leave a trace in the
    // function logs (Supabase > Edge Functions > Logs) so slow or failing
    // calls can be diagnosed.
    if (last) {
      log(
        `gemini attempt ${attempt}/${maxAttempts} failed: model=${attemptModel} ` +
          `kind=${last.kind} status=${last.status} after=${Date.now() - attemptStarted}ms`,
      );
    }

    // ---- back off before the next attempt ----
    if (attempt < maxAttempts) {
      const backoff = Math.min(800 * 2 ** (attempt - 1), 8_000);
      const jitter = Math.floor(Math.random() * 250);
      const wanted = Math.max(backoff + jitter, retryAfter ?? 0);
      const room = deadline - Date.now() - 1_000;
      if (wanted > room) break; // would blow the budget: give up now
      await sleep(wanted);
    }
  }

  throw last ??
    new GeminiError("Gemini did not answer in time", 408, "timeout", true);
}
