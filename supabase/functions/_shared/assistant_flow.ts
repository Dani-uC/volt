// The assistant's answer -> validate -> repair -> escalate loop, separated from
// the HTTP handler so it can be tested with a fake model.
//
// Guarantees (each is covered by tests in tests/ai_flow_test.ts):
//  * A circuit is only ever returned as a success when it passed structural
//    validation AND the electrical-design check. Anything else comes back as
//    `invalid` with action "none" and the remaining problems listed.
//  * Repairs are capped (MAX_REPAIRS) and a final high-effort / pro attempt is
//    made at most once, only for a circuit that is still being rejected.
//  * A cheap (lite) answer that looks weak is re-asked at most once.
//  * Total work is bounded by the time budget (remainingMs).

import type { GeminiContent } from "./gemini.ts";
import type { ModelConfig } from "./ai_models.ts";
import { escalatedRoute, shouldEscalateChat } from "./ai_router.ts";
import type { Route } from "./ai_router.ts";
import type { AssistantReply } from "./assistant_prompt.ts";

export const MAX_REPAIRS = 2;
export const REPAIR_MIN_MS = 25_000;

export interface GenResult {
  data: unknown;
  rawText: string;
  model: string;
}

export interface CircuitCheck {
  circuit: unknown;
  errors: string[];
  warnings: string[];
  /** Electrical-design problems (the circuit loads but would not work). */
  designProblems: string[];
}

export interface FlowDeps {
  cfg: ModelConfig;
  /** Calls the model for [route]. Throws GeminiError on failure. */
  generate: (contents: GeminiContent[], route: Route) => Promise<GenResult>;
  normalise: (data: unknown) => AssistantReply | null;
  /** Parses and validates circuit_json (never throws). */
  check: (circuitJson: string) => CircuitCheck;
  remainingMs: () => number;
  /** True for errors after which a partial result should still be shown. */
  isSoftError: (e: unknown) => boolean;
  /** Called whenever the route changes (the caller swaps the system prompt). */
  onRoute?: (route: Route, why: string) => void;
}

export type FlowOutcome =
  | {
    status: "ok";
    reply: AssistantReply;
    circuit: unknown;
    warnings: string[];
    repairs: number;
    model: string;
    route: Route;
    escalated: boolean;
    escalationReason: string | null;
  }
  | {
    status: "invalid";
    reply: AssistantReply;
    /** Structural errors AND unresolved electrical-design problems, together. */
    validationErrors: string[];
    structuralErrors: string[];
    designProblems: string[];
    /** The model's own warnings plus validator warnings, kept for the user. */
    warnings: string[];
    repairs: number;
    model: string;
    route: Route;
    escalated: boolean;
    escalationReason: string | null;
  }
  | {
    status: "unreadable";
    repairs: number;
    model: string;
    route: Route;
    escalated: boolean;
    escalationReason: string | null;
  };

export async function runAssistantFlow(
  deps: FlowDeps,
  startRoute: Route,
  initial: GeminiContent[],
): Promise<FlowOutcome> {
  const contents = [...initial];
  let route = startRoute;
  let escalated = false;
  let escalationReason: string | null = null;
  const bump = (to: Route, why: string) => {
    route = to;
    escalated = true;
    escalationReason = escalationReason ? `${escalationReason}; ${why}` : why;
    deps.onRoute?.(route, why);
  };

  let result = await deps.generate(contents, route);
  let reply = deps.normalise(result.data);

  // A cheap answer that looks weak is re-asked, once, one tier up.
  const weak = shouldEscalateChat(route, reply);
  if (weak && deps.remainingMs() > REPAIR_MIN_MS) {
    bump(escalatedRoute(route, "standard", weak), weak);
    result = await deps.generate(contents, route);
    reply = deps.normalise(result.data);
  }

  let repairs = 0;
  let finalTried = false;
  let validationErrors: string[] = [];
  let validationWarnings: string[] = [];
  let designProblems: string[] = [];
  let circuit: unknown = null;

  for (;;) {
    if (!reply) {
      validationErrors = ["The reply did not follow the response schema."];
    } else if (reply.action === "none") {
      validationErrors = [];
      designProblems = [];
      break;
    } else {
      const c = deps.check(reply.circuit_json);
      circuit = c.circuit;
      validationErrors = c.errors;
      validationWarnings = c.warnings;
      designProblems = c.errors.length === 0 ? c.designProblems : [];
      // design problems are only reported once the circuit is structurally valid
      if (validationErrors.length === 0 && designProblems.length === 0) break;
    }
    if (deps.remainingMs() < REPAIR_MIN_MS) break; // not enough time to fix it
    if (repairs >= MAX_REPAIRS) {
      // Repairs did not work. ONE last attempt with maximum effort (or the
      // separate pro model when configured), only for a circuit that is still
      // rejected by the validator. Never more than once.
      const target = deps.cfg.proEnabled && route.tier !== "pro"
        ? "pro" as const
        : route.thinking !== "high"
        ? "standard" as const
        : null;
      // Either kind of failure (structural error OR electrical-design problem)
      // earns the one final attempt.
      if (finalTried || target === null) break;
      finalTried = true;
      bump(escalatedRoute(route, target, "repairs failed"), "repairs failed");
    }
    repairs++;
    contents.push({ role: "model", parts: [{ text: result.rawText.slice(0, 40_000) }] });
    contents.push({
      role: "user",
      parts: [{
        text: (validationErrors.length > 0
          ? "Your circuit_json was rejected by the VoltSim validator:\n" +
            validationErrors.map((e) => `- ${e}`).join("\n")
          : "Your circuit loads, but an electrical check found problems that would stop it working:\n" +
            designProblems.map((e) => `- ${e}`).join("\n")) +
          "\nReturn the corrected, COMPLETE circuit in the same response format. Fix only these problems.",
      }],
    });
    try {
      result = await deps.generate(contents, route);
      reply = deps.normalise(result.data);
    } catch (e) {
      // A slow / failed repair call: keep what we have and answer gracefully.
      if (deps.isSoftError(e)) break;
      throw e;
    }
  }

  const base = { repairs, model: result.model, route, escalated, escalationReason };
  if (!reply) return { status: "unreadable", ...base };

  const unresolved = [...validationErrors, ...designProblems];
  const warnings = [
    ...reply.warnings,
    ...validationWarnings.filter((w) => !reply!.warnings.includes(w)),
  ];
  // The one rule that matters: a circuit with structural errors OR unresolved
  // electrical-design problems is NEVER a success, whichever model made it.
  if (reply.action !== "none" && unresolved.length > 0) {
    return {
      status: "invalid",
      reply,
      validationErrors: unresolved,
      structuralErrors: validationErrors,
      designProblems,
      warnings,
      ...base,
    };
  }
  return { status: "ok", reply, circuit: reply.action === "none" ? null : circuit, warnings, ...base };
}
