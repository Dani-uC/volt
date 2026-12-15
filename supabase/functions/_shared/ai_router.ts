// Complexity routing for the Gemini calls. Pure module (no network).
//
// Design rules (quality first, cost second):
//  * The router is a deterministic rule set, not another model call, so it
//    costs nothing and behaves the same every time.
//  * The cheap tier is only used for GENERIC questions (definitions, short
//    facts). Anything that touches the user's circuit, a calculation, a build
//    request or an image goes to at least the standard tier (the model Volt
//    already used for everything).
//  * Every rule that is unsure rounds UP, and a cheap answer that looks weak
//    is re-asked on a stronger model (see shouldEscalateChat).

import type { Tier } from "./ai_models.ts";

export type Complexity = "low" | "medium" | "high";
export type PromptMode = "lite" | "chat" | "full";

export interface AssistantRouteInput {
  prompt: string;
  intent: string; // "auto" | "image_to_circuit" | "sim_repair"
  imageCount: number;
  circuit: unknown;
  simState: unknown;
  historyTurns: number;
}

export interface Route {
  complexity: Complexity;
  tier: Tier;
  /** The user wants the circuit built or changed (needs the catalogue + JSON format). */
  wantsBuild: boolean;
  promptMode: PromptMode;
  maxOutputTokens: number;
  thinking: "off" | "low" | "medium" | "high";
  /** How many stored messages to replay as conversation context. */
  historyLimit: number;
  reasons: string[];
}

const BUILD_RE =
  /\b(build|design|create|make|draw|add|insert|put|connect|replace|remove|delete|change|modify|swap|fix|update|set|increase|decrease|convert|generate|construct|wire|place|redo|rebuild|simplify)\b/i;
const TROUBLE_RE =
  /(why|not working|doesn'?t work|isn'?t working|won'?t|wrong|problem|issue|debug|troubleshoot|fail|error|stuck|no output|nothing happens|burn|overheat|too (high|low|much)|unexpected|weird|strange|flicker|unstable)/i;
const CALC_RE =
  /(calculate|compute|work out|how (much|many)|find the|determine|what (is|are|will be) the (value|current|voltage|power|gain|frequency|cut-?off|time constant|impedance|resistance|capacitance|inductance|ripple|duty)|\d\s?(k|m|µ|u|n|p|g)?\s?(ω|ohms?|v|ma|a|hz|khz|mhz|f|uf|nf|pf|h|mh|w)\b|\d\s?[kKµunpM]\b|\d\s?[=×*/^]\s?\d)/i;
const DEFINITION_RE =
  /^\s*(what('s| is| are| does)|define|meaning of|difference between|who |when |full form|abbreviation|stands? for|is a |are |can you (briefly )?(explain|tell) (me )?what)/i;
const COMPLEX_RE =
  /(oscillat|wien|astable|multivibrator|filter design|butterworth|chebyshev|sallen|active filter|multi-?stage|cascad|feedback loop|stability|converg|transient|bode|phase margin|\bpll\b|regulator|smps|\bbuck\b|\bboost\b|class[- ]?(a|b|ab|c|d)\b|differential amp|instrumentation|bias(ing)? point|small[- ]signal|thevenin|norton|mesh|nodal|superposition|state machine|\bfsm\b|counter|flip-?flop|shift register|\balu\b|adder|multiplexer)/i;
const UNSURE_RE =
  /(i'?m not (sure|certain)|i (can'?t|cannot|am unable to|don'?t) (determine|tell|know|say|be sure)|not enough information|hard to say|might be wrong|unclear without)/i;

function componentCount(circuit: unknown): number {
  const c = (circuit as { components?: unknown } | null)?.components;
  return Array.isArray(c) ? c.length : 0;
}

function simLooksBroken(simState: unknown): boolean {
  if (!simState) return false;
  let s = "";
  try {
    s = JSON.stringify(simState).toLowerCase();
  } catch (_) {
    return false;
  }
  return /error|converge|singular|blown|destroyed|overload|fail/.test(s);
}

export function classifyAssistant(i: AssistantRouteInput): Route {
  const reasons: string[] = [];
  const prompt = i.prompt ?? "";
  const n = componentCount(i.circuit);
  const hasCircuit = n > 0;
  const hasSim = !!i.simState;
  const wantsBuild = i.intent === "image_to_circuit" || i.intent === "sim_repair" ||
    BUILD_RE.test(prompt);
  const trouble = TROUBLE_RE.test(prompt);
  const calc = CALC_RE.test(prompt);
  const complexKw = COMPLEX_RE.test(prompt);
  const definition = DEFINITION_RE.test(prompt) && prompt.length <= 220;

  let level = 0;
  const raise = (to: number, why: string) => {
    if (to > level) level = to;
    reasons.push(why);
  };

  if (wantsBuild) raise(1, "build/modify request");
  if (i.imageCount > 0) raise(1, "image attached");
  if (i.imageCount > 1) raise(2, "several images");
  if (calc) raise(1, "calculation");
  if (trouble && hasCircuit) raise(1, "troubleshooting the user's circuit");
  // An explicit troubleshooting / repair request is never a "simple question",
  // even when the circuit was not attached: it goes to Standard.
  if (/(troubleshoot|debug|not working|doesn'?t work|isn'?t working|won'?t work|diagnos)/i.test(prompt)) {
    raise(1, "explicit troubleshooting request");
  }
  if (trouble && hasCircuit && (n >= 10 || simLooksBroken(i.simState))) {
    raise(2, "complex circuit or simulator errors");
  }
  // A hard BUILD starts on the standard model (the one Volt always used); the
  // validator + repair loop catches a bad circuit and only then is the pro tier
  // paid for. Hard ANALYSIS has no validator to catch a wrong answer, so it
  // starts on the strong model.
  if (complexKw) raise(trouble ? 2 : 1, "complex topic");
  if (wantsBuild && n >= 15) raise(2, "large circuit edit");
  if (i.intent === "sim_repair") raise(2, "failed simulator test repair");
  if (prompt.length > 600) raise(1, "long question");
  if (prompt.length > 1500) raise(2, "very long question");
  if (hasCircuit && hasSim && !definition) raise(1, "question about the live circuit");
  if (i.historyTurns > 6 && !definition) raise(1, "long conversation");

  const complexity: Complexity = level >= 2 ? "high" : level === 1 ? "medium" : "low";
  if (complexity === "low") reasons.push("generic short question");

  // Hard problems use the SAME standard model with more thinking: there is no
  // separate (expensive) Pro model unless GEMINI_MODEL_PRO is configured, and
  // then it is only used as an escalation (see escalatedRoute).
  const tier: Tier = complexity === "low" ? "lite" : "standard";

  if (wantsBuild) {
    return {
      complexity,
      tier,
      wantsBuild,
      promptMode: "full",
      maxOutputTokens: complexity === "high" ? 32_768 : 16_384,
      thinking: complexity === "high" ? "high" : "medium",
      historyLimit: complexity === "high" ? 8 : 6,
      reasons,
    };
  }
  if (complexity === "high") {
    return {
      complexity,
      tier,
      wantsBuild,
      promptMode: "chat",
      maxOutputTokens: 16_384,
      thinking: "high",
      historyLimit: 8,
      reasons,
    };
  }
  if (complexity === "medium") {
    return {
      complexity,
      tier,
      wantsBuild,
      promptMode: "chat",
      maxOutputTokens: 8_192,
      thinking: "medium",
      historyLimit: 6,
      reasons,
    };
  }
  return {
    complexity,
    tier,
    wantsBuild,
    promptMode: "lite",
    // On Gemini 3 the limit covers thinking tokens too, so it is generous; the
    // bill follows the tokens actually produced, not this ceiling.
    maxOutputTokens: 4_096,
    thinking: "off",
    historyLimit: 4,
    reasons,
  };
}

export function nextTier(t: Tier): Tier | null {
  return t === "lite" ? "standard" : t === "standard" ? "pro" : null;
}

/** Route for the same request one tier up (full prompt, so it can build). */
export function escalatedRoute(r: Route, to: Tier, why: string): Route {
  return {
    ...r,
    tier: to,
    complexity: "high",
    // A stronger model gets the full toolbox: it may need to build.
    promptMode: r.wantsBuild ? "full" : r.promptMode === "lite" ? "chat" : r.promptMode,
    maxOutputTokens: Math.max(r.maxOutputTokens, r.wantsBuild ? 32_768 : 16_384),
    thinking: "high",
    historyLimit: Math.max(r.historyLimit, 6),
    reasons: [...r.reasons, `escalated: ${why}`],
  };
}

export interface ChatReplyShape {
  reply: string;
  action: string;
}

/**
 * Decides whether a CHEAP answer should be thrown away and asked again on the
 * next tier. Only applies to the lite tier (the standard tier is the baseline
 * Volt always shipped with). Returns the reason, or null to accept.
 */
export function shouldEscalateChat(
  route: Route,
  reply: ChatReplyShape | null,
): string | null {
  if (route.tier !== "lite") return null;
  if (!reply) return "unreadable answer";
  if (reply.action !== "none") return "cheap model tried to edit the circuit";
  const text = reply.reply.trim();
  if (text.length < 20) return "answer too short";
  if (UNSURE_RE.test(text)) return "model signalled uncertainty";
  return null;
}

// ------------------------------------------------------------- moderation

export interface ModerationVerdictLike {
  confidence: string;
}

/**
 * Moderation first pass runs on the lite tier. The answer is only trusted when
 * the model is sure AND the post is simply allowed; every other outcome
 * (unsure, off-topic, no verdict) is re-checked once on the standard tier, so
 * a cheap mistake can never wrongly reject someone's post.
 */
export function moderationNeedsSecondOpinion(
  verdict: ModerationVerdictLike | null,
  decision: string,
): string | null {
  if (!verdict) return "no usable verdict";
  if (decision === "published" && verdict.confidence === "high") return null;
  return decision === "published" ? "low confidence" : `decision ${decision}`;
}

/**
 * Final verdict of the two-step moderation. A verdict that REQUIRED a second
 * opinion is never used on its own: if the second opinion failed, the result is
 * null, which the handler turns into `error_review` (pending_review, visible
 * only to the author). So a questionable post cannot be published because the
 * stronger model happened to be unavailable.
 */
export function resolveModerationVerdict<V>(
  first: V | null,
  secondNeeded: boolean,
  second: V | null,
): V | null {
  if (!secondNeeded) return first;
  return second;
}
