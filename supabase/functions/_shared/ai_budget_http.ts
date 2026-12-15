import { errorJson } from "./cors.ts";
import type { DenyScope } from "./ai_usage.ts";

/**
 * Controlled 503 for a refused Gemini call. `unavailable` / `config` / `hold`
 * mean the spending-control database could not vouch for the call, so nothing
 * billable runs (fail closed). Messages never reveal limits or internals.
 */
export function budgetResponse(scope: DenyScope): Response {
  const retry = scope === "month" ? 3600 : scope === "unavailable" ? 60 : 1800;
  const msg = scope === "user"
    ? "You've used a lot of AI today. It resets tomorrow."
    : scope === "unavailable" || scope === "config" || scope === "hold"
    ? "The AI assistant is temporarily unavailable. Please try again in a minute."
    : "The AI assistant is resting for now. Please try again later.";
  return errorJson(503, "ai_budget", msg, { retry_after: retry }, { "Retry-After": String(retry) });
}
