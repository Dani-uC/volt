// POST /functions/v1/voltsim-assistant
//
// Gemini proxy for the in-app VoltSim assistant. The Flutter app sends the
// chat, the current circuit JSON, a simulation-state summary, optional
// image(s) and the part catalogue (generated from the app's own palette, so
// it can never drift from the engine). The function:
//   1. authenticates + rate-limits the user,
//   2. asks Gemini for a structured reply,
//   3. VALIDATES any circuit it produced against the catalogue and, if
//      needed, feeds the errors back to Gemini (up to 2 repair rounds),
//   4. saves the exchange to voltsim_chat_sessions / voltsim_chat_messages
//      (creating the session on the first message) and returns
//      {reply, description, action, circuit, warnings, assumptions, session_id}.
//
// History: the app sends only the NEW user message plus the CURRENT circuit.
// Earlier turns come from the database (last 8 messages, text only), so old
// circuit snapshots and images are never re-sent.
// The app validates once more with the real decodeCircuit() before it
// touches the board.

import { corsHeaders, errorJson, json } from "../_shared/cors.ts";
import { budgetResponse } from "../_shared/ai_budget_http.ts";
import { adminClient, authenticate } from "../_shared/auth.ts";
import { consumeQuota, envInt, secondsUntilReset } from "../_shared/quota.ts";
import { withProgress } from "../_shared/progress.ts";
import type { Emit } from "../_shared/progress.ts";
import { Allowance, isBuildRequest, limitsFor, planFor } from "../_shared/plan_quota.ts";
import { GeminiError, generateJson } from "../_shared/gemini.ts";
import type { GeminiContent } from "../_shared/gemini.ts";
import {
  estimatePromptTokens,
  fallbackChain,
  loadModelConfig,
  thinkingFn,
  worstCaseCallUsd,
} from "../_shared/ai_models.ts";
import type { Effort, ModelConfig } from "../_shared/ai_models.ts";
import { classifyAssistant } from "../_shared/ai_router.ts";
import type { Route } from "../_shared/ai_router.ts";
import { REPAIR_MIN_MS, runAssistantFlow } from "../_shared/assistant_flow.ts";
import {
  checkBudget,
  isDuplicateRequest,
  recordUsage,
  BudgetDenied,
  BudgetGuard,
  requestFingerprint,
  UsageTracker,
} from "../_shared/ai_usage.ts";
import {
  checkElectrical,
  sanitiseCatalogue,
  validateCircuit,
} from "../_shared/circuit_validator.ts";
import {
  isUuid,
  loadHistory,
  ownedCircuitId,
  ownsSession,
  persistTurn,
  titleFromPrompt,
} from "../_shared/chat_history.ts";
import {
  assistantSchema,
  buildChatPrompt,
  buildContextText,
  buildSystemPrompt,
  languageDirective,
  normaliseLanguage,
  normaliseReply,
  sanitiseMessages,
} from "../_shared/assistant_prompt.ts";

const MAX_IMAGES = 3;
const MAX_IMAGE_B64 = 3_500_000; // ~2.6 MB binary per image
// Do not start another (repair) call unless at least this much time is left.
// Hard ceiling for one answer. Routing asks for less on simple questions.
const MAX_OUTPUT_CEILING = 65_536; // Gemini 3.x maximum (thinking included)

function mimeFromB64(b64: string): string | null {
  // Decode just the first bytes to sniff the real type.
  try {
    const head = atob(b64.slice(0, 24));
    const b = Array.from(head, (c) => c.charCodeAt(0));
    if (b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return "image/jpeg";
    if (b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47) return "image/png";
    if (b[0] === 0x52 && b[1] === 0x49 && b[2] === 0x46 && b[3] === 0x46 && b[8] === 0x57) {
      return "image/webp";
    }
  } catch (_) { /* fallthrough */ }
  return null;
}

function geminiErrorResponse(e: unknown): Response {
  if (e instanceof GeminiError) {
    if (e.kind === "quota") {
      const retry = Math.max(1, Math.ceil((e.retryAfterMs ?? 30_000) / 1000));
      return errorJson(
        429,
        "ai_busy",
        "The AI is very busy right now. Please try again in a moment.",
        { retry_after: retry },
        { "Retry-After": String(retry) },
      );
    }
    if (e.kind === "timeout") {
      return errorJson(504, "ai_timeout", "The AI took too long to answer. Please try again.");
    }
    if (e.kind === "blocked") {
      return errorJson(422, "ai_blocked", "The AI couldn't process that request.");
    }
    if (e.kind === "config") {
      return errorJson(503, "ai_unavailable", "The AI assistant isn't set up yet.");
    }
  }
  console.error("voltsim-assistant gemini failure:", e instanceof Error ? e.message : e);
  return errorJson(502, "ai_error", "The AI had a problem. Please try again.");
}

async function handle(req: Request, emit?: Emit): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return errorJson(405, "method_not_allowed", "Use POST.");

  const admin = adminClient();
  const user = await authenticate(admin, req);
  if (!user) return errorJson(401, "unauthorized", "Please sign in again.");

  // deno-lint-ignore no-explicit-any
  let body: any;
  try {
    body = await req.json();
  } catch (_) {
    return errorJson(400, "bad_request", "Invalid JSON body.");
  }

  const simulator: "analog" | "digital" | "mixed" = body?.simulator === "digital"
    ? "digital"
    : body?.simulator === "mixed"
    ? "mixed"
    : "analog";
  const intent = body?.intent === "image_to_circuit" || body?.intent === "sim_repair"
    ? body.intent as string
    : "auto";
  const proposed = intent === "sim_repair" && body?.proposed_circuit &&
      typeof body.proposed_circuit === "object"
    ? body.proposed_circuit
    : null;
  const catalogue = sanitiseCatalogue(body?.catalogue);
  if (!catalogue) return errorJson(400, "bad_request", "Missing or invalid part catalogue.");
  const turns = sanitiseMessages(body?.messages);
  if (!turns) return errorJson(400, "bad_request", "Invalid conversation.");

  // ---- images ----
  const rawImages = Array.isArray(body?.images) ? body.images : [];
  if (rawImages.length > MAX_IMAGES) {
    return errorJson(400, "bad_request", `At most ${MAX_IMAGES} images.`);
  }
  // deno-lint-ignore no-explicit-any
  const imageParts: any[] = [];
  for (const img of rawImages) {
    const data = typeof img?.data_base64 === "string" ? img.data_base64 : "";
    if (!data || data.length > MAX_IMAGE_B64) {
      return errorJson(400, "bad_image", "Image is missing or too large.");
    }
    const mime = mimeFromB64(data);
    if (!mime) return errorJson(400, "bad_image", "Use a JPEG, PNG or WebP image.");
    imageParts.push({ inlineData: { mimeType: mime, data } });
  }
  if (intent === "image_to_circuit" && imageParts.length === 0) {
    return errorJson(400, "bad_request", "Attach an image to convert.");
  }

  // ---- chat session (ownership is checked here: the service role skips RLS) ----
  let sessionId: string | null = null;
  if (body?.session_id !== undefined && body?.session_id !== null) {
    if (!isUuid(body.session_id)) return errorJson(400, "bad_request", "Invalid session.");
    if (!(await ownsSession(admin, user.id, body.session_id))) {
      return errorJson(404, "session_not_found", "That chat no longer exists.");
    }
    sessionId = body.session_id;
  }
  const prompt = turns[turns.length - 1].text;

  // ---- duplicate request (double tap / automatic retry): never bill it twice ----
  const fingerprint = await requestFingerprint({
    userId: user.id,
    sessionId,
    intent,
    prompt,
    circuit: body?.circuit ?? null,
    simState: body?.sim_state ?? null,
    proposed,
    images: imageParts.map((p) => p.inlineData.data as string),
  });
  if (await isDuplicateRequest(admin, user.id, fingerprint)) {
    return errorJson(
      409,
      "duplicate_request",
      "That message was just sent. Please wait for the answer.",
      { retry_after: 10 },
      { "Retry-After": "10" },
    );
  }

  // ---- global / per-user spending limit ----
  const budget = await checkBudget(admin, user.id);
  if (!budget.ok) {
    const retry = budget.scope === "month" ? 3600 : 1800;
    return errorJson(
      503,
      "ai_budget",
      budget.scope === "user"
        ? "You've used a lot of AI today. It resets tomorrow."
        : "The AI assistant is resting for now. Please try again later.",
      { retry_after: retry },
      { "Retry-After": String(retry) },
    );
  }

  // ---- quota ----
  const plan = await planFor(admin, user.id);
  const limits = limitsFor(plan);
  const rules = [
    { kind: "assistant", bucket: "minute" as const, limit: envInt("ASSISTANT_PER_MIN", 8) },
    { kind: "assistant", bucket: "day" as const, limit: limits.perDay },
  ];
  if (imageParts.length > 0) {
    rules.push({
      kind: "assistant_image",
      bucket: "day" as const,
      limit: envInt("ASSISTANT_IMAGES_PER_DAY", 25),
    });
  }
  const denied = await consumeQuota(admin, user.id, rules);
  if (denied) {
    return errorJson(
      429,
      "rate_limited",
      denied.rule.bucket === "day"
        ? "You've reached today's AI limit. It resets tomorrow."
        : "You're sending requests very quickly. Please wait a moment.",
      { retry_after: denied.retryAfterSeconds },
      { "Retry-After": String(denied.retryAfterSeconds) },
    );
  }

  // ---- monthly allowance ----
  // A simulator repair is the app fixing the AI's own circuit, so it does not
  // use up the month (the daily limit above still applies to it).
  const allowance = intent === "sim_repair" ? null : new Allowance(admin, user.id, limits);
  const usedUp = await allowance?.reserve(isBuildRequest(intent, prompt));
  if (usedUp) {
    const retry = secondsUntilReset("month");
    const what = usedUp === "builds"
      ? `You've used your ${limits.buildsPerMonth} circuit builds for this month. You can still ask questions.`
      : `You've used your ${limits.perMonth} AI questions for this month.`;
    return errorJson(
      429,
      usedUp === "builds" ? "build_limit" : "month_limit",
      `${what} It resets on the 1st.`,
      { retry_after: retry, plan },
      { "Retry-After": String(retry) },
    );
  }

  // ---- route: pick the cheapest model that can do the job well ----
  const cfg: ModelConfig = loadModelConfig();
  let route: Route = cfg.routing
    ? classifyAssistant({
      prompt,
      intent,
      imageCount: imageParts.length,
      circuit: body?.circuit ?? null,
      simState: body?.sim_state ?? null,
      historyTurns: turns.length,
    })
    : {
      // Routing switched off (AI_ROUTING_ENABLED=false): the original behaviour.
      complexity: "medium",
      tier: "standard",
      wantsBuild: true,
      promptMode: "full",
      maxOutputTokens: 32_768,
      thinking: "medium",
      historyLimit: 8,
      reasons: ["routing disabled"],
    };

  const language = normaliseLanguage(body?.language);
  const systemFor = (r: Route) =>
    (r.promptMode === "full"
      ? buildSystemPrompt(simulator, catalogue)
      : buildChatPrompt(simulator, r.promptMode)) + languageDirective(language);
  let system = systemFor(route);

  // Stored history (text only, size depends on the route) + the new turn,
  // which alone carries the live circuit, simulation state and any images.
  const history = sessionId ? await loadHistory(admin, sessionId, route.historyLimit) : [];
  const contents: GeminiContent[] = [
    ...history,
    {
      role: "user",
      parts: [
        {
          text: buildContextText(
            body?.circuit ?? null,
            body?.sim_state ?? null,
            intent,
            proposed,
          ),
        },
        ...imageParts,
        { text: prompt },
      ],
    },
  ];

  // Thinking effort per request. Defaults follow the route; the secrets
  // AI_THINKING_LITE / AI_THINKING_STANDARD / AI_THINKING_HARD (off|low|medium|
  // high) can change them without a code change.
  const effortFor = (r: Route): Effort => {
    const ok = (v: string | undefined): v is Effort =>
      v === "off" || v === "low" || v === "medium" || v === "high";
    const pick = (name: string, dflt: Effort): Effort => {
      const v = Deno.env.get(name)?.trim();
      return ok(v) ? v : dflt;
    };
    if (r.tier === "lite") return pick("AI_THINKING_LITE", r.thinking);
    if (r.thinking === "high") return pick("AI_THINKING_HARD", "high");
    return pick("AI_THINKING_STANDARD", r.thinking);
  };

  // ONE time budget for the whole request (first answer + any repairs). An app
  // that does not stream gives up after ~115 s; a streaming one keeps
  // listening, but Supabase stops a free-plan function at 150 s.
  const startedAt = Date.now();
  const totalMs = envInt("ASSISTANT_DEADLINE_MS", emit ? 125_000 : 100_000);
  const remainingMs = () => totalMs - (Date.now() - startedAt);
  const tracker = new UsageTracker();

  // ---- spend reservation (fails CLOSED) ----
  // Before every Gemini call the guard makes sure the request's hold covers
  // (cost billed so far + the worst case of that call: prompt + full output
  // cap, dearest model in the chain, one retry for unusable JSON). The hold
  // grows atomically in SQL; if it cannot, the call is not made.
  const fallbackExtra = Deno.env.get("GEMINI_ASSISTANT_FALLBACK_MODEL") || undefined;
  const boundFor = (r: Route, maxOut: number) =>
    worstCaseCallUsd({
      models: [cfg.models[r.tier], ...fallbackChain(r.tier, cfg, fallbackExtra)],
      promptTokens: estimatePromptTokens(system, contents),
      maxOutputTokens: maxOut,
    });
  const opened = await BudgetGuard.open(admin, user.id, "assistant", boundFor(route, route.maxOutputTokens));
  if (!opened.ok) {
    await allowance?.refund();
    return budgetResponse(opened.scope);
  }
  const guard = opened.guard;
  const holdId = guard.holdId;
  const initialModel = cfg.models[route.tier];
  let escalated = false;
  let escalationReason: string | null = null;
  let answeredBy = cfg.models[route.tier];
  let success = false;
  let builtCircuit = false;
  let errorKind: string | null = null;

  const callGemini = async (c: GeminiContent[], r: Route) => {
    const model = cfg.models[r.tier];
    let maxOutputTokens = r.maxOutputTokens;
    for (let pass = 0; ; pass++) {
      // Reserve BEFORE paying: cost so far + worst case of this call.
      await guard.ensure(tracker.costUsd + boundFor(r, maxOutputTokens));
      try {
        const result = await generateJson({
          apiKey: Deno.env.get("GEMINI_API_KEY") ?? "",
          model,
          // Standard never falls back to Lite (see fallbackChain).
          fallbackModels: fallbackChain(r.tier, cfg, fallbackExtra),
          system,
          contents: c,
          schema: assistantSchema,
          temperature: 0.2,
          maxOutputTokens,
          timeoutMs: envInt("ASSISTANT_ATTEMPT_TIMEOUT_MS", emit ? 40_000 : 75_000),
          onProgress: emit && ((p) =>
            emit(p.type === "thought" ? p : { type: "step", step: p.type })),
          deadlineMs: Math.max(5_000, remainingMs()),
          maxAttempts: 3,
          thinkingFor: thinkingFn(effortFor(r)),
        });
        tracker.add(result.ledger);
        answeredBy = result.model;
        return result;
      } catch (e) {
        tracker.addError(e);
        // Cut off by the output limit: ask once more with the maximum.
        if (
          e instanceof GeminiError && e.kind === "truncated" && pass === 0 &&
          maxOutputTokens < MAX_OUTPUT_CEILING && remainingMs() > REPAIR_MIN_MS
        ) {
          maxOutputTokens = MAX_OUTPUT_CEILING;
          continue;
        }
        throw e;
      }
    }
  };

  // Saves the exchange and returns the extra response fields.
  // deno-lint-ignore no-explicit-any
  const save = async (modelText: string, toolActions: any | null) => {
    const circuitId = sessionId ? null : await ownedCircuitId(admin, user.id, body?.circuit_id);
    const r = await persistTurn(admin, {
      userId: user.id,
      sessionId,
      circuitId,
      title: titleFromPrompt(prompt, imageParts.length > 0),
      userText: prompt,
      imageCount: imageParts.length,
      intent,
      startedAtMs: startedAt,
      modelText: modelText.slice(0, 30_000),
      modelToolActions: toolActions,
    });
    return { session_id: r.sessionId, persisted: r.persisted };
  };

  try {
    emit?.({ type: "step", step: "thinking" });
    const outcome = await runAssistantFlow(
      {
        cfg,
        generate: (c, r) => callGemini(c, r),
        normalise: normaliseReply,
        check: (circuitJson) => {
          emit?.({ type: "step", step: "checking" });
          try {
            const circuit = JSON.parse(circuitJson);
            const v = validateCircuit(circuit, catalogue, simulator);
            const designProblems = v.errors.length === 0 && (simulator === "analog" || simulator === "mixed")
              ? checkElectrical(circuit, catalogue)
              : [];
            const problems = [...v.errors, ...designProblems];
            if (problems.length) {
              emit?.({ type: "step", step: "fixing", detail: problems.slice(0, 3).join("\n") });
            }
            return { circuit, errors: v.errors, warnings: v.warnings, designProblems };
          } catch (_) {
            return { circuit: null, errors: ["circuit_json is not valid JSON."], warnings: [], designProblems: [] };
          }
        },
        remainingMs,
        isSoftError: (e) => e instanceof BudgetDenied || (e instanceof GeminiError && e.retryable),
        onRoute: (r) => {
          emit?.({ type: "step", step: "stronger" });
          route = r;
          system = systemFor(r);
        },
      },
      route,
      contents,
    );
    route = outcome.route;
    escalated = outcome.escalated;
    escalationReason = outcome.escalationReason;

    if (outcome.status === "unreadable") {
      errorKind = "unreadable";
      return errorJson(502, "ai_error", "The AI gave an unreadable answer. Please try again.");
    }
    const { reply, repairs } = outcome;

    if (outcome.status === "invalid") {
      // Could not produce a valid circuit even after repairs: never send it on.
      errorKind = "invalid_circuit";
      const failText = reply.reply +
        "\n\nI couldn't produce a circuit that passes VoltSim's checks, so nothing was changed." +
        (outcome.validationErrors.length
          ? "\nRemaining problems:\n" + outcome.validationErrors.slice(0, 5).map((e) => `- ${e}`).join("\n")
          : "");
      return json({
        ...(await save(failText, null)),
        reply: failText,
        action: "none",
        circuit: null,
        warnings: outcome.warnings,
        assumptions: reply.assumptions,
        validation_errors: outcome.validationErrors,
        repairs,
        model: outcome.model,
      });
    }
    success = true;
    const { warnings, circuit } = outcome;
    builtCircuit = reply.action !== "none";
    const toolActions = reply.action === "none" ? null : {
      action: reply.action,
      description: reply.description,
      circuit,
      warnings,
      assumptions: reply.assumptions,
    };
    return json({
      ...(await save(reply.reply, toolActions)),
      reply: reply.reply,
      description: reply.action === "none" ? "" : reply.description,
      action: reply.action,
      circuit: reply.action === "none" ? null : circuit,
      warnings,
      assumptions: reply.assumptions,
      validation_errors: [],
      repairs,
      model: outcome.model,
    });
  } catch (e) {
    if (e instanceof BudgetDenied) {
      errorKind = "budget";
      return budgetResponse(e.scope);
    }
    errorKind = e instanceof GeminiError ? e.kind : "internal";
    return geminiErrorResponse(e);
  } finally {
    if (success) await allowance?.settle(builtCircuit);
    else await allowance?.refund();
    // One usage row per user request, including failed ones: a billed answer
    // that was thrown away still cost money.
    await recordUsage(admin, {
      userId: user.id,
      feature: "assistant",
      tier: route.tier,
      complexity: route.complexity,
      model: answeredBy,
      tracker,
      success,
      errorKind,
      escalated,
      escalationReason,
      latencyMs: Date.now() - startedAt,
      fellBack: answeredBy !== cfg.models[route.tier],
      requestedModel: initialModel,
      holdId,
      cfg,
    });
  }
}

Deno.serve(withProgress(handle));
