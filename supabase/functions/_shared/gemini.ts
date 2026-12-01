// Minimal, dependency-free Gemini REST client used by both Edge Functions.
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
  /** "quota" | "timeout" | "blocked" | "bad_response" | "http" | "config" */
  kind: string;
  retryAfterMs?: number;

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
  model: string;
  /** Tried instead of [model] after a 429 (e.g. a lighter model with its own quota). */
  fallbackModel?: string;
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
  thinkingBudget?: number;
  /** Gemini 3+ models only ("minimal" | "low" | "medium" | "high"). Not sent to 2.5. */
  thinkingLevel?: string;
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
  return text.includes("perday") || text.includes("per day") ||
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
    .map((p: any) => (typeof p?.text === "string" ? p.text : ""))
    .join("");
}

export async function generateJson(opts: GenerateOptions): Promise<GenerateResult> {
  if (!opts.apiKey) {
    throw new GeminiError("GEMINI_API_KEY is not configured", 500, "config", false);
  }
  const fetchFn = opts.fetchImpl ?? fetch;
  const sleep = opts.sleepImpl ?? defaultSleep;
  const log = opts.logImpl ?? ((m: string) => console.warn(m));
  const started = Date.now();
  const deadline = started + (opts.deadlineMs ?? 45_000);
  const maxAttempts = opts.maxAttempts ?? 4;
  const perAttempt = opts.timeoutMs ?? 25_000;

  let model = opts.model;
  let last: GeminiError | null = null;

  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    const remaining = deadline - Date.now();
    if (remaining <= 500) break;
    const attemptModel = model;
    const attemptStarted = Date.now();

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
    const is25 = /^gemini-2\.5/.test(model);
    if (is25 && opts.thinkingBudget !== undefined) {
      generationConfig.thinkingConfig = { thinkingBudget: opts.thinkingBudget };
    } else if (!is25 && opts.thinkingLevel !== undefined) {
      generationConfig.thinkingConfig = { thinkingLevel: opts.thinkingLevel };
    }

    const controller = new AbortController();
    const timer = setTimeout(
      () => controller.abort(),
      Math.min(perAttempt, remaining),
    );

    let retryAfter: number | undefined;
    try {
      const res = await fetchFn(`${BASE}/${model}:generateContent`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "x-goog-api-key": opts.apiKey,
        },
        body: JSON.stringify({
          systemInstruction: { parts: [{ text: opts.system }] },
          contents: opts.contents,
          generationConfig,
        }),
        signal: controller.signal,
      });
      clearTimeout(timer);

      let payload: any = null;
      try {
        payload = await res.json();
      } catch (_) { /* non-JSON error body */ }

      if (res.ok) {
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
          // MAX_TOKENS / SAFETY / empty: not worth hammering, but one retry is cheap.
          last = new GeminiError(
            `Gemini returned no text (finishReason=${fr})`,
            200,
            fr === "SAFETY" ? "blocked" : "bad_response",
            fr !== "SAFETY",
          );
          if (!last.retryable) throw last;
          await sleep(Math.min(600 * attempt, Math.max(0, deadline - Date.now() - 500)));
          continue;
        }
        let data: unknown;
        try {
          data = JSON.parse(stripFences(text));
        } catch (_) {
          last = new GeminiError("Gemini returned invalid JSON", 200, "bad_response", true);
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
        if (daily && !opts.fallbackModel) throw last;
        // A different model has its own quota bucket.
        if (opts.fallbackModel && model !== opts.fallbackModel) {
          model = opts.fallbackModel;
          continue; // try the fallback immediately
        }
      } else if (res.status >= 500) {
        last = new GeminiError(`Gemini server error: ${msg}`, res.status, "http", true, retryAfter);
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
        // A slow model: the lighter fallback model usually answers faster,
        // so use it for the next attempt instead of waiting on the same one.
        if (opts.fallbackModel && model !== opts.fallbackModel) {
          model = opts.fallbackModel;
        }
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
