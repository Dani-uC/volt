// Two-stage moderation decision flow, separated from the HTTP handler so every
// safety rule can be tested with a fake model.
//
// Rules (tests/ai_moderation_test.ts):
//  * Only a HIGH-confidence "published" Lite verdict skips the second opinion.
//  * Every other Lite verdict (rejected, pending, low/medium confidence, no or
//    unusable verdict) needs a Standard verdict, and the Standard verdict is final.
//  * If the Standard second opinion cannot be obtained, the result is "no
//    verdict" => the handler files the post as pending_review. The Lite verdict
//    is never used on its own in that case.
//  * A post is published only when a verdict exists AND decide() says "published".

import type { ModelConfig, Tier } from "./ai_models.ts";
import { isFlashLite } from "./ai_models.ts";
import { moderationNeedsSecondOpinion } from "./ai_router.ts";
import { decide } from "./moderation_policy.ts";
import type { Decision, Verdict } from "./moderation_policy.ts";

export interface PassResult {
  verdict: Verdict | null;
  /** Model that actually answered (may differ from the requested one after fallback). */
  model: string;
  errorDetail: string | null;
  errorKind: string | null;
}

export interface ModerationFlowResult {
  verdict: Verdict | null;
  usedTier: Tier;
  model: string;
  escalated: boolean;
  escalationReason: string | null;
  errorDetail: string | null;
  errorKind: string | null;
}

export async function runModeration(
  cfg: ModelConfig,
  pass: (tier: Tier, modelId: string) => Promise<PassResult>,
): Promise<ModerationFlowResult> {
  // Routing off (kill switch): single pass on Standard, whose verdict is final.
  const firstTier: Tier = cfg.routing ? "lite" : "standard";
  const first = await pass(firstTier, cfg.models[firstTier]);
  const out: ModerationFlowResult = {
    verdict: first.verdict,
    usedTier: firstTier,
    model: first.model,
    escalated: false,
    escalationReason: null,
    errorDetail: first.errorDetail,
    errorKind: first.errorKind,
  };
  if (firstTier !== "lite") return out;

  // If the first pass was already answered by a stronger model (Lite fell
  // forward to Standard), that verdict is a Standard verdict.
  if (!isFlashLite(first.model) && first.model !== cfg.models.lite) {
    out.usedTier = "standard";
    return out;
  }

  const why = moderationNeedsSecondOpinion(first.verdict, first.verdict ? decide(first.verdict) : "none");
  if (!why) return out; // confident "published" by Lite

  const second = await pass("standard", cfg.models.standard);
  out.escalated = true;
  out.escalationReason = why;
  out.usedTier = "standard";
  out.model = second.model;
  out.errorKind = second.errorKind;
  out.errorDetail = second.verdict
    ? null
    : `second opinion unavailable (${second.errorDetail ?? "failed"})`;
  // The Lite verdict is deliberately dropped: Standard decides, or nobody does.
  out.verdict = second.verdict;
  return out;
}

/** What the handler does with the result. Publication needs a verdict. */
export function finalDecision(r: { verdict: Verdict | null }): Decision | "error_review" {
  return r.verdict ? decide(r.verdict) : "error_review";
}

/** Status stored on the post row. Only "published" is ever public. */
export function insertStatusFor(decision: Decision | "error_review"): "published" | "pending_review" {
  return decision === "published" ? "published" : "pending_review";
}
