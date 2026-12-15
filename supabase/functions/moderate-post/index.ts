// POST /functions/v1/moderate-post
//
// The ONLY way a community post is created (clients have no INSERT policy on
// volt_posts any more). Flow:
//   auth -> validate -> eligibility -> quota -> load images -> Gemini ->
//   route by tier/confidence -> insert post (published | pending_review) ->
//   audit log -> respond.
//
// Request : { space_id, lesson_id?, post_type, title, body, media_urls[], is_anonymous }
// Response: 200 { status: "published"|"pending_review", post_id, tier, message }
//           422 { code: "rejected", reason, message }
//           4xx/5xx { error, code, retry_after? }

import { corsHeaders, errorJson, json } from "../_shared/cors.ts";
import { adminClient, authenticate } from "../_shared/auth.ts";
import { consumeQuota, envInt } from "../_shared/quota.ts";
import { GeminiError, generateJson } from "../_shared/gemini.ts";
import {
  estimatePromptTokens,
  fallbackChain,
  loadModelConfig,
  thinkingBoth,
  worstCaseCallUsd,
} from "../_shared/ai_models.ts";
import type { Tier } from "../_shared/ai_models.ts";
import { finalDecision, insertStatusFor, runModeration } from "../_shared/moderation_flow.ts";
import type { PassResult } from "../_shared/moderation_flow.ts";
import {
  BudgetDenied,
  BudgetGuard,
  checkBudget,
  isDuplicateRequest,
  recordUsage,
  releaseHold,
  sha1Hex,
  UsageTracker,
} from "../_shared/ai_usage.ts";
import {
  buildModerationUserText,
  decide,
  MODERATION_SYSTEM_PROMPT,
  normaliseVerdict,
  userMessage,
  verdictSchema,
} from "../_shared/moderation_policy.ts";

const BUCKET = "volt-attachments";
const POST_TYPES = ["question", "discussion", "note", "milestone"];
const MAX_IMAGE_BYTES = 2 * 1024 * 1024;

function sniffMime(b: Uint8Array): string | null {
  if (b.length > 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return "image/jpeg";
  if (b.length > 8 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47) return "image/png";
  if (
    b.length > 12 && b[0] === 0x52 && b[1] === 0x49 && b[2] === 0x46 && b[3] === 0x46 &&
    b[8] === 0x57 && b[9] === 0x45 && b[10] === 0x42 && b[11] === 0x50
  ) return "image/webp";
  return null;
}

function toBase64(bytes: Uint8Array): string {
  let s = "";
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    s += String.fromCharCode(...bytes.subarray(i, i + chunk));
  }
  return btoa(s);
}

/** Public URL -> object path inside the bucket, only if it is the user's own. */
function ownedObjectPath(url: string, uid: string): string | null {
  const marker = `/storage/v1/object/public/${BUCKET}/`;
  const i = url.indexOf(marker);
  if (i < 0) return null;
  let path: string;
  try {
    path = decodeURIComponent(url.slice(i + marker.length).split("?")[0]);
  } catch (_) {
    return null;
  }
  if (path.includes("..") || !path.startsWith(`${uid}/`)) return null;
  return path;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return errorJson(405, "method_not_allowed", "Use POST.");

  const admin = adminClient();
  const user = await authenticate(admin, req);
  if (!user) return errorJson(401, "unauthorized", "Please sign in again.");

  // ---------- parse + validate (mirrors the table's CHECK constraints) ----------
  // deno-lint-ignore no-explicit-any
  let body: any;
  try {
    body = await req.json();
  } catch (_) {
    return errorJson(400, "bad_request", "Invalid JSON body.");
  }
  const title = typeof body?.title === "string" ? body.title.trim() : "";
  const text = typeof body?.body === "string" ? body.body : "";
  const postType = body?.post_type;
  const spaceId = body?.space_id;
  const lessonId = body?.lesson_id ?? null;
  const mediaUrls: string[] = Array.isArray(body?.media_urls) ? body.media_urls : [];
  const isAnonymous = body?.is_anonymous === true;

  if (typeof spaceId !== "string" || spaceId.length < 8) {
    return errorJson(400, "bad_request", "Missing course space.");
  }
  if (!POST_TYPES.includes(postType)) return errorJson(400, "bad_request", "Unknown post type.");
  if (title.length < 3 || title.length > 140) {
    return errorJson(400, "bad_request", "Title must be 3-140 characters.");
  }
  if (text.length > 5000) return errorJson(400, "bad_request", "Post body is too long.");
  if (lessonId !== null && !Number.isInteger(lessonId)) {
    return errorJson(400, "bad_request", "Invalid lesson.");
  }
  if (mediaUrls.length > 4 || mediaUrls.some((u) => typeof u !== "string")) {
    return errorJson(400, "bad_request", "At most 4 images.");
  }
  const paths: string[] = [];
  for (const u of mediaUrls) {
    const p = ownedObjectPath(u, user.id);
    if (!p) return errorJson(400, "bad_request", "Images must be uploaded from this app.");
    paths.push(p);
  }

  // ---------- eligibility (same rule the old INSERT policy enforced) ----------
  const { data: can, error: canErr } = await admin.rpc("volt_can_post", {
    p_user: user.id,
    p_space: spaceId,
  });
  if (canErr) return errorJson(500, "server_error", "Could not check your access.");
  if (can !== true) {
    return errorJson(403, "not_enrolled", "Join this course space before posting.");
  }

  // ---------- idempotency (double tap / automatic retry / two devices) ----------
  // 1) the same post was already saved in the last 5 minutes: answer with it.
  //    This runs BEFORE quota and Gemini, so a retry costs nothing.
  const { data: existing } = await admin
    .from("volt_posts")
    .select("id, moderation_status")
    .eq("author_id", user.id)
    .eq("space_id", spaceId)
    .eq("post_type", postType)
    .eq("title", title)
    .eq("body", text)
    .gte("created_at", new Date(Date.now() - 5 * 60_000).toISOString())
    .order("created_at", { ascending: false })
    .limit(1)
    .maybeSingle();
  if (existing) {
    const st = existing.moderation_status === "published" ? "published" : "pending_review";
    return json({ status: st, post_id: existing.id, tier: null, duplicate: true, message: userMessage(st) });
  }
  // 2) the same post is being moderated right now (30 s slot). Fails open: the
  //    lookup above and the budget still protect cost and duplicates.
  const postFingerprint = await sha1Hex(
    [user.id, spaceId, lessonId ?? "", postType, title, text, mediaUrls.join(","), isAnonymous].join("|"),
  );
  if (await isDuplicateRequest(admin, user.id, `post:${postFingerprint}`, new Date(), 30)) {
    return errorJson(409, "duplicate_request", "That post is already being checked. Please wait a moment.");
  }

  // ---------- quota ----------
  const denied = await consumeQuota(admin, user.id, [
    { kind: "moderation", bucket: "minute", limit: envInt("MODERATION_PER_MIN", 6) },
    { kind: "moderation", bucket: "day", limit: envInt("MODERATION_PER_DAY", 60) },
  ]);
  if (denied) {
    return errorJson(
      429,
      "rate_limited",
      "You're posting very quickly. Please wait a moment and try again.",
      { retry_after: denied.retryAfterSeconds },
      { "Retry-After": String(denied.retryAfterSeconds) },
    );
  }

  // ---------- context + images for Gemini ----------
  const { data: spaceRow } = await admin
    .from("volt_spaces")
    .select("name")
    .eq("id", spaceId)
    .maybeSingle();
  let lessonTitle: string | null = null;
  if (lessonId !== null) {
    const { data: l } = await admin.from("lessons").select("title").eq("id", lessonId).maybeSingle();
    lessonTitle = l?.title ?? null;
  }

  // deno-lint-ignore no-explicit-any
  const parts: any[] = [];
  let imagesOk = true;
  for (const p of paths) {
    const { data: blob, error } = await admin.storage.from(BUCKET).download(p);
    if (error || !blob) {
      imagesOk = false;
      break;
    }
    const bytes = new Uint8Array(await blob.arrayBuffer());
    const mime = sniffMime(bytes);
    if (!mime || bytes.length > MAX_IMAGE_BYTES) {
      return errorJson(400, "bad_image", "One of the images isn't a supported picture.");
    }
    parts.push({ inlineData: { mimeType: mime, data: toBase64(bytes) } });
  }

  const started = Date.now();
  const cfg = loadModelConfig();
  // GEMINI_MODERATION_MODEL (legacy) used to pin one model and silently turn the
  // two-stage check off. It is now IGNORED, so an old secret cannot weaken
  // moderation. Use GEMINI_MODERATION_MODEL_LITE / _STANDARD to choose models.
  if (Deno.env.get("GEMINI_MODERATION_MODEL")) {
    console.warn("GEMINI_MODERATION_MODEL is ignored; unset it or use GEMINI_MODERATION_MODEL_LITE/_STANDARD.");
  }
  const modCfg = {
    ...cfg,
    models: {
      ...cfg.models,
      lite: Deno.env.get("GEMINI_MODERATION_MODEL_LITE")?.trim() || cfg.models.lite,
      standard: Deno.env.get("GEMINI_MODERATION_MODEL_STANDARD")?.trim() || cfg.models.standard,
    },
  };
  modCfg.models.pro = cfg.proEnabled ? cfg.models.pro : modCfg.models.standard;
  const budgetEnv = Deno.env.get("GEMINI_MODERATION_THINKING_BUDGET");
  const tracker = new UsageTracker();
  const moderationFallback = Deno.env.get("GEMINI_MODERATION_FALLBACK_MODEL") || undefined;

  let errorDetail: string | null = null;
  let errorKind: string | null = null;
  let verdict = null as Awaited<ReturnType<typeof runModeration>>["verdict"];
  let usedTier: Tier = modCfg.routing ? "lite" : "standard";
  let model = modCfg.models[usedTier];
  let escalated = false;
  let escalationReason: string | null = null;
  const initialModel = model;

  const userContent = {
    role: "user",
    parts: [
      {
        text: buildModerationUserText({
          post_type: postType,
          title,
          body: text,
          image_count: paths.length,
          lesson_title: lessonTitle,
          course_title: spaceRow?.name ?? null,
        }),
      },
      ...parts,
    ],
  };

  // Worst-case cost of one pass (prompt + output cap at the dearest model that
  // pass could use). The reservation covers BOTH passes up front.
  const promptTokens = estimatePromptTokens(MODERATION_SYSTEM_PROMPT, [userContent]);
  const passBound = (tier: Tier) =>
    worstCaseCallUsd({
      models: [modCfg.models[tier], ...fallbackChain(tier, modCfg, moderationFallback)],
      promptTokens,
      maxOutputTokens: 512,
    });
  const bothPasses = modCfg.routing ? passBound("lite") + passBound("standard") : passBound("standard");

  let guard: BudgetGuard | null = null;
  let holdId: string | null = null;

  /** One moderation pass; never throws. A failed pass has no verdict. */
  const pass = async (tier: Tier, modelId: string): Promise<PassResult> => {
    try {
      await guard!.ensure(tracker.costUsd + passBound(tier));
      const result = await generateJson({
        apiKey: Deno.env.get("GEMINI_API_KEY") ?? "",
        model: modelId,
        // Standard never falls back to Lite: no verdict => review queue.
        fallbackModels: fallbackChain(tier, modCfg, moderationFallback),
        system: MODERATION_SYSTEM_PROMPT,
        contents: [userContent],
        schema: verdictSchema,
        temperature: 0,
        maxOutputTokens: 512,
        timeoutMs: 20_000,
        deadlineMs: envInt("MODERATION_DEADLINE_MS", 40_000),
        maxAttempts: 3,
        ...(budgetEnv !== undefined && budgetEnv !== "" && tier === "standard"
          ? { thinkingBudget: parseInt(budgetEnv, 10) }
          : thinkingBoth(modelId, tier === "lite" ? "off" : "low")),
      });
      tracker.add(result.ledger);
      const v = normaliseVerdict(result.data);
      return {
        verdict: v,
        model: result.model,
        errorDetail: v ? null : "model returned an unusable verdict",
        errorKind: v ? null : "unusable",
      };
    } catch (e) {
      tracker.addError(e);
      if (e instanceof BudgetDenied) {
        return { verdict: null, model: modelId, errorDetail: `ai budget (${e.scope})`, errorKind: "budget" };
      }
      return {
        verdict: null,
        model: modelId,
        errorDetail: e instanceof GeminiError ? `${e.kind}: ${e.message}` : String(e),
        errorKind: e instanceof GeminiError ? e.kind : "internal",
      };
    }
  };

  await checkBudget(admin, user.id); // raises one-off spend alerts
  if (!imagesOk) {
    errorDetail = "could not load attached images";
  } else {
    const opened = await BudgetGuard.open(admin, user.id, "moderation", bothPasses);
    if (!opened.ok) {
      // Spending limit reached OR the spending database cannot be trusted:
      // no AI call. The post waits in the review queue (never published, never lost).
      errorDetail = `ai budget (${opened.scope})`;
      errorKind = "budget";
      if (opened.scope === "unavailable" || opened.scope === "config") {
        console.error("moderation: spending control unavailable; post goes to review");
      }
    } else {
      guard = opened.guard;
      holdId = guard.holdId;
      const r = await runModeration(modCfg, pass);
      verdict = r.verdict;
      usedTier = r.usedTier;
      model = r.model;
      escalated = r.escalated;
      escalationReason = r.escalationReason;
      errorDetail = r.errorDetail;
      errorKind = r.errorKind;
    }
  }
  if (tracker.calls === 0) await releaseHold(admin, holdId);
  else {
    await recordUsage(admin, {
      userId: user.id,
      feature: "moderation",
      tier: usedTier,
      complexity: "low",
      model,
      tracker,
      success: !!verdict,
      errorKind: verdict ? null : errorKind ?? "unusable",
      escalated,
      escalationReason,
      latencyMs: Date.now() - started,
      fellBack: model !== modCfg.models[usedTier],
      requestedModel: initialModel,
      holdId,
      cfg: modCfg,
    });
  }

  // ---------- route ----------
  // No usable verdict (Gemini down / rate-limited / bad output) => review queue,
  // never a silent drop and never a silent publish.
  const decision = finalDecision({ verdict });
  const insertStatus = insertStatusFor(decision);
  const latency = Date.now() - started;

  const logBase = {
    user_id: user.id,
    space_id: spaceId,
    tier: verdict?.tier ?? null,
    is_allowed: verdict?.is_allowed ?? null,
    confidence: verdict?.confidence ?? null,
    topic_area: verdict?.topic_area ?? null,
    reason: verdict?.reason ?? null,
    decision,
    error_detail: errorDetail,
    model,
    had_images: paths.length > 0,
    title_snippet: title.slice(0, 140),
    latency_ms: latency,
  };

  if (decision === "rejected") {
    await admin.from("volt_moderation_log").insert({ ...logBase, review_status: "none" });
    // The images were uploaded just for this post: clean them up.
    if (paths.length > 0) await admin.storage.from(BUCKET).remove(paths);
    return json(
      {
        code: "rejected",
        status: "rejected",
        tier: verdict!.tier,
        reason: verdict!.reason,
        message: userMessage("rejected", verdict!),
      },
      422,
    );
  }

  const { data: post, error: insErr } = await admin
    .from("volt_posts")
    .insert({
      space_id: spaceId,
      lesson_id: lessonId,
      author_id: user.id,
      post_type: postType,
      title,
      body: text,
      media_urls: mediaUrls,
      is_anonymous: isAnonymous,
      moderation_status: insertStatus,
      moderation_tier: verdict?.tier ?? null,
      topic_area: verdict?.topic_area ?? null,
    })
    .select("id")
    .single();

  if (insErr || !post) {
    await admin.from("volt_moderation_log").insert({
      ...logBase,
      decision: "error_review",
      error_detail: `insert failed: ${insErr?.message ?? "unknown"}`,
      review_status: "none",
    });
    return errorJson(500, "server_error", "Couldn't save your post. Please try again.");
  }

  await admin.from("volt_moderation_log").insert({
    ...logBase,
    post_id: post.id,
    review_status: insertStatus === "pending_review" ? "pending" : "none",
  });

  return json({
    status: insertStatus,
    post_id: post.id,
    tier: verdict?.tier ?? null,
    message: userMessage(decision, verdict ?? undefined),
  });
});
