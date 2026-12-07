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
import { adminClient, authenticate } from "../_shared/auth.ts";
import { consumeQuota, envInt } from "../_shared/quota.ts";
import { GeminiError, generateJson } from "../_shared/gemini.ts";
import type { GeminiContent } from "../_shared/gemini.ts";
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
  buildContextText,
  buildSystemPrompt,
  normaliseReply,
  sanitiseMessages,
} from "../_shared/assistant_prompt.ts";

const MAX_IMAGES = 3;
const MAX_IMAGE_B64 = 3_500_000; // ~2.6 MB binary per image
const MAX_REPAIRS = 2;
// Do not start another (repair) call unless at least this much time is left.
const REPAIR_MIN_MS = 25_000;
// 2.5 Flash "thinks" for as long as it likes unless capped. A modest cap keeps
// answers fast; raise it with GEMINI_ASSISTANT_THINKING_BUDGET if you need to.
const DEFAULT_THINKING_BUDGET = 1024;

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

Deno.serve(async (req) => {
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

  const simulator = body?.simulator === "digital" ? "digital" : "analog";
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

  // ---- quota ----
  const rules = [
    { kind: "assistant", bucket: "minute" as const, limit: envInt("ASSISTANT_PER_MIN", 8) },
    { kind: "assistant", bucket: "day" as const, limit: envInt("ASSISTANT_PER_DAY", 120) },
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

  // ---- build the conversation ----
  // Stored history (text only, last 8 messages) + the new turn, which alone
  // carries the live circuit, simulation state and any images.
  const system = buildSystemPrompt(simulator, catalogue);
  const history = sessionId ? await loadHistory(admin, sessionId) : [];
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

  const model = Deno.env.get("GEMINI_ASSISTANT_MODEL") ?? "gemini-2.5-flash";
  const budgetEnv = Deno.env.get("GEMINI_ASSISTANT_THINKING_BUDGET");
  const parsedBudget = budgetEnv ? parseInt(budgetEnv, 10) : NaN;
  const thinkingBudget = Number.isFinite(parsedBudget)
    ? parsedBudget
    : /^gemini-2\.5-flash(?!-lite)/.test(model)
    ? DEFAULT_THINKING_BUDGET
    : undefined; // other models: only if you set it explicitly
  // Gemini 3+ models use a level instead of a budget. Circuit design needs
  // careful reasoning, so Flash defaults to "medium" (set
  // GEMINI_ASSISTANT_THINKING_LEVEL to override); Flash-Lite keeps its own.
  const levelEnv = Deno.env.get("GEMINI_ASSISTANT_THINKING_LEVEL") ?? "";
  const thinkingLevel = ["minimal", "low", "medium", "high"].includes(levelEnv)
    ? levelEnv
    : /^gemini-3\.\d+-flash$/.test(model)
    ? "medium"
    : undefined;

  // ONE time budget for the whole request (first answer + any repairs). The
  // app gives up after ~115 s, so the server must finish before that.
  const startedAt = Date.now();
  const totalMs = envInt("ASSISTANT_DEADLINE_MS", 100_000);
  const remainingMs = () => totalMs - (Date.now() - startedAt);
  const callGemini = (c: GeminiContent[]) =>
    generateJson({
      apiKey: Deno.env.get("GEMINI_API_KEY") ?? "",
      model,
      fallbackModel: Deno.env.get("GEMINI_ASSISTANT_FALLBACK_MODEL") || undefined,
      system,
      contents: c,
      schema: assistantSchema,
      temperature: 0.2,
      maxOutputTokens: 16_384,
      timeoutMs: envInt("ASSISTANT_ATTEMPT_TIMEOUT_MS", 40_000),
      deadlineMs: Math.max(5_000, remainingMs()),
      maxAttempts: 3,
      thinkingBudget,
      thinkingLevel,
    });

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
    let result = await callGemini(contents);
    let reply = normaliseReply(result.data);
    let repairs = 0;
    let validationErrors: string[] = [];
    let validationWarnings: string[] = [];
    // Design problems (the circuit loads but would not work). They drive
    // repair rounds like format errors, but if they survive the repairs the
    // circuit is still delivered, with the problems shown as warnings.
    let designProblems: string[] = [];
    let circuit: unknown = null;

    // Repair loop: validate -> feed errors back -> retry.
    for (;;) {
      if (!reply) {
        validationErrors = ["The reply did not follow the response schema."];
      } else if (reply.action === "none") {
        validationErrors = [];
        designProblems = [];
        break;
      } else {
        validationErrors = [];
        designProblems = [];
        try {
          circuit = JSON.parse(reply.circuit_json);
          const v = validateCircuit(circuit, catalogue, simulator);
          validationErrors = v.errors;
          validationWarnings = v.warnings;
          if (v.errors.length === 0 && simulator === "analog") {
            designProblems = checkElectrical(circuit, catalogue);
          }
        } catch (_) {
          validationErrors = ["circuit_json is not valid JSON."];
        }
        if (validationErrors.length === 0 && designProblems.length === 0) break;
      }
      if (repairs >= MAX_REPAIRS) break;
      if (remainingMs() < REPAIR_MIN_MS) break; // not enough time to fix it
      repairs++;
      contents.push({
        role: "model",
        parts: [{ text: result.rawText.slice(0, 40_000) }],
      });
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
        result = await callGemini(contents);
        reply = normaliseReply(result.data);
      } catch (e) {
        // The repair call was slow / failed. Keep what we already have and
        // answer gracefully below instead of failing the whole request.
        if (e instanceof GeminiError && e.retryable) break;
        throw e;
      }
    }

    if (!reply) {
      return errorJson(502, "ai_error", "The AI gave an unreadable answer. Please try again.");
    }

    if (reply.action !== "none" && validationErrors.length > 0) {
      // Could not produce a valid circuit even after repairs: never send it on.
      const failText = reply.reply +
        "\n\nI couldn't produce a circuit that passes VoltSim's checks, so nothing was changed.";
      return json({
        ...(await save(failText, null)),
        reply: failText,
        action: "none",
        circuit: null,
        warnings: reply.warnings,
        assumptions: reply.assumptions,
        validation_errors: validationErrors,
        repairs,
        model: result.model,
      });
    }

    const warnings = [
      ...reply.warnings,
      ...validationWarnings.filter((w) => !reply!.warnings.includes(w)),
      ...designProblems.filter((w) => !reply!.warnings.includes(w)),
    ];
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
      model: result.model,
    });
  } catch (e) {
    return geminiErrorResponse(e);
  }
});
