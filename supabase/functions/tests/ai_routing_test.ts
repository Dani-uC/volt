// Run with:  node --experimental-strip-types --test supabase/functions/tests/ai_routing_test.ts
import test from "node:test";
import assert from "node:assert/strict";

import { generateJson, GeminiError } from "../_shared/gemini.ts";
import {
  estimateCost,
  fallbackChain,
  loadModelConfig,
  loadPrices,
  thinkingBoth,
  thinkingFn,
} from "../_shared/ai_models.ts";
import {
  classifyAssistant,
  escalatedRoute,
  moderationNeedsSecondOpinion,
  shouldEscalateChat,
} from "../_shared/ai_router.ts";
import {
  isDuplicateRequest,
  judgeBudget,
  parseBudgetRow,
  recordUsage,
  slotKey,
  UsageTracker,
} from "../_shared/ai_usage.ts";
import { buildChatPrompt, buildSystemPrompt } from "../_shared/assistant_prompt.ts";

const env = (m: Record<string, string>) => (n: string) => m[n];
const circuitOf = (n: number) => ({ components: Array.from({ length: n }, (_, i) => ({ id: `c${i}` })) });
const ask = (prompt: string, extra: Record<string, unknown> = {}) =>
  classifyAssistant({
    prompt,
    intent: "auto",
    imageCount: 0,
    circuit: null,
    simState: null,
    historyTurns: 1,
    ...extra,
  });

// ------------------------------------------------------------------ routing
test("router: simple definitions go to the cheap tier", () => {
  for (const q of [
    "What is a resistor?",
    "What does LED stand for?",
    "Define capacitance",
    "What is the difference between AC and DC?",
  ]) {
    const r = ask(q);
    assert.equal(r.tier, "lite", q);
    assert.equal(r.promptMode, "lite");
    assert.equal(r.thinking, "off");
    assert.ok(r.maxOutputTokens <= 4096);
  }
});

test("router: calculations and component questions are standard", () => {
  for (const q of [
    "Calculate the current through a 330 ohm resistor on 5V",
    "How much power does a 10k resistor dissipate at 12 V?",
    "What is the cutoff frequency of a 1k and 100nF low pass filter",
  ]) {
    const r = ask(q);
    assert.equal(r.tier, "standard", q);
    assert.equal(r.promptMode, "chat");
  }
});

test("router: questions about the user's live circuit are never cheap", () => {
  const r = ask("Why is my LED dim?", { circuit: circuitOf(4), simState: { running: true } });
  assert.equal(r.tier, "standard");
  const r2 = ask("Explain what my circuit does", { circuit: circuitOf(3), simState: { running: true } });
  assert.notEqual(r2.tier, "lite");
});

test("router: build requests use the full prompt on at least standard", () => {
  const r = ask("Build a simple LED circuit with a 9V battery");
  assert.equal(r.tier, "standard");
  assert.equal(r.promptMode, "full");
  assert.equal(r.wantsBuild, true);
  assert.ok(r.maxOutputTokens >= 8192);
  const img = ask("convert this", { intent: "image_to_circuit", imageCount: 1 });
  assert.notEqual(img.tier, "lite");
  assert.equal(img.promptMode, "full");
});

test("router: hard problems use the STANDARD model with high thinking (no pro model)", () => {
  const cases = [
    ask("Why does my circuit not work?", { circuit: circuitOf(14), simState: { running: true } }),
    ask("fix it", {
      intent: "sim_repair",
      circuit: circuitOf(5),
      simState: { errors: ["did not converge"] },
    }),
    ask("Why is the output unstable?", {
      circuit: circuitOf(6),
      simState: { error: "singular matrix" },
    }),
    ask("Why does my Wien bridge oscillator not oscillate?", { circuit: circuitOf(6), simState: { running: true } }),
  ];
  for (const r of cases) {
    assert.equal(r.tier, "standard", r.reasons.join(","));
    assert.equal(r.complexity, "high");
    assert.equal(r.thinking, "high");
  }
});

test("router: a hard BUILD starts on standard; the pro tier is for failed repairs", () => {
  for (const q of ["Design a Wien bridge oscillator at 1 kHz", "Build a 4-bit counter with flip-flops"]) {
    const r = ask(q);
    assert.equal(r.tier, "standard", q);
    assert.equal(r.promptMode, "full");
  }
});

test("router: never routes down because of an empty question mark", () => {
  // Long or numeric questions must not be treated as simple.
  const long = ask("x".repeat(700));
  assert.notEqual(long.tier, "lite");
  const num = ask("Is 4.7k correct for 10mA at 5V?");
  assert.notEqual(num.tier, "lite");
});

test("router: output and history limits follow the route", () => {
  const lite = ask("What is voltage?");
  const std = ask("Calculate 5V / 330 ohm");
  assert.ok(lite.historyLimit < std.historyLimit);
  assert.ok(lite.maxOutputTokens < std.maxOutputTokens);
});

// --------------------------------------------------------------- escalation
test("escalation: a cheap answer that edits, is short or unsure is re-asked", () => {
  const lite = ask("What is a diode?");
  assert.equal(shouldEscalateChat(lite, { reply: "A diode lets current flow one way, from anode to cathode.", action: "none" }), null);
  assert.ok(shouldEscalateChat(lite, null));
  assert.ok(shouldEscalateChat(lite, { reply: "A diode lets current flow one way.", action: "replace_circuit" }));
  assert.ok(shouldEscalateChat(lite, { reply: "ok", action: "none" }));
  assert.ok(shouldEscalateChat(lite, { reply: "I'm not sure, it depends on the part and the circuit around it.", action: "none" }));
});

test("escalation: the standard tier is the baseline and is not second-guessed", () => {
  const std = ask("Calculate 5V / 330 ohm");
  assert.equal(shouldEscalateChat(std, { reply: "ok", action: "none" }), null);
});

test("escalatedRoute(): stronger tier, full toolbox for builders", () => {
  const lite = ask("What is a diode?");
  const up = escalatedRoute(lite, "standard", "x");
  assert.equal(up.tier, "standard");
  assert.equal(up.promptMode, "chat");
  const build = escalatedRoute(ask("Build a buzzer circuit"), "pro", "repairs failed");
  assert.equal(build.promptMode, "full");
  assert.equal(build.thinking, "high");
  assert.ok(build.reasons.some((r) => r.includes("escalated")));
});

test("moderation: only a confident 'allowed' skips the second opinion", () => {
  assert.equal(moderationNeedsSecondOpinion({ confidence: "high" }, "published"), null);
  assert.ok(moderationNeedsSecondOpinion({ confidence: "medium" }, "published"));
  assert.ok(moderationNeedsSecondOpinion({ confidence: "high" }, "rejected"));
  assert.ok(moderationNeedsSecondOpinion({ confidence: "low" }, "pending_review"));
  assert.ok(moderationNeedsSecondOpinion(null, "none"));
});

// -------------------------------------------------------------- model config
test("config: defaults, legacy variables and the kill switch", () => {
  const d = loadModelConfig(env({}));
  assert.equal(d.routing, true);
  assert.equal(d.models.lite, "gemini-3.5-flash-lite");
  assert.equal(d.models.standard, "gemini-3.8-flash");
  assert.equal(d.models.pro, d.models.standard); // no separate expensive model
  assert.equal(d.proEnabled, false);
  assert.equal(loadModelConfig(env({ GEMINI_MODEL_LITE: "my-lite" })).models.lite, "my-lite");
  const pro = loadModelConfig(env({ GEMINI_MODEL_PRO: "big" }));
  assert.equal(pro.proEnabled, true);
  // The old single setting still defines the standard tier.
  assert.equal(loadModelConfig(env({ GEMINI_ASSISTANT_MODEL: "gemini-x" })).models.standard, "gemini-x");
  assert.equal(
    loadModelConfig(env({ GEMINI_ASSISTANT_MODEL: "a", GEMINI_MODEL_STANDARD: "b" })).models.standard,
    "b",
  );
  assert.equal(loadModelConfig(env({ AI_ROUTING_ENABLED: "false" })).routing, false);
});

test("config: fallback chain never repeats the chosen model", () => {
  const cfg = loadModelConfig(env({}));
  for (const t of ["lite", "standard", "pro"] as const) {
    const c = fallbackChain(t, cfg);
    assert.ok(!c.includes(cfg.models[t]));
    assert.equal(new Set(c).size, c.length);
  }
  assert.equal(fallbackChain("lite", cfg)[0], cfg.models.standard); // up, not down
  assert.equal(fallbackChain("standard", cfg, "custom")[0], "custom");
});

test("config: thinking settings match the model family (3.8 rejects 'minimal')", () => {
  const f = thinkingFn("off");
  assert.deepEqual(f("gemini-2.5-flash-lite"), { thinkingBudget: 0 });
  assert.deepEqual(f("gemini-3.5-flash-lite"), { thinkingLevel: "minimal" });
  assert.deepEqual(f("gemini-3.8-flash"), { thinkingLevel: "low" }); // minimal would be a 400
  assert.deepEqual(thinkingFn("high")("gemini-3.8-flash"), { thinkingLevel: "high" });
  const both = thinkingBoth("gemini-2.5-flash", "medium");
  assert.equal(both.thinkingBudget, 1024);
  assert.equal(both.thinkingLevel, "medium");
});

test("config: circuit requests never fall back to the lite model", () => {
  const cfg = loadModelConfig(env({}));
  assert.ok(!fallbackChain("standard", cfg).includes(cfg.models.lite));
  assert.ok(!fallbackChain("lite", cfg).includes(cfg.models.lite));
});

// ---------------------------------------------------------------- token cost
test("cost: input, output, thinking and cached tokens are priced", () => {
  const p = loadPrices(env({}));
  const usd = estimateCost(
    { model: "gemini-3.5-flash-lite", promptTokens: 1_000_000, outputTokens: 100_000, thinkingTokens: 100_000, cachedTokens: 0 },
    p,
    new Date("2026-12-15"),
  );
  assert.ok(Math.abs(usd - (0.3 + 0.25 + 0.25)) < 1e-9); // 1M in + (0.1M out + 0.1M thinking) at 2.50
  const cached = estimateCost(
    { model: "gemini-3.5-flash-lite", promptTokens: 1_000_000, outputTokens: 0, thinkingTokens: 0, cachedTokens: 800_000 },
    p,
    new Date("2026-12-15"),
  );
  assert.ok(cached < 0.3 && cached > 0.05);
});

test("cost: unknown models are priced high, overrides apply, junk is ignored", () => {
  const unknown = estimateCost({ model: "mystery", promptTokens: 1e6, outputTokens: 0, thinkingTokens: 0, cachedTokens: 0 });
  assert.ok(unknown >= 1.5);
  const p = loadPrices(env({ AI_PRICING_JSON: '{"gemini-2.5-flash":{"in":1,"out":2}}' }));
  assert.equal(p["gemini-2.5-flash"][0].in, 1);
  assert.doesNotThrow(() => loadPrices(env({ AI_PRICING_JSON: "{not json" })));
});

test("token accounting: tracker sums every billed response, including failed ones", () => {
  const t = new UsageTracker(loadPrices(env({})));
  t.add([{ model: "gemini-2.5-flash-lite", promptTokens: 1000, outputTokens: 200, thinkingTokens: 0, cachedTokens: 0 }]);
  const err = new GeminiError("x", 200, "bad_response", false);
  err.ledger = [{ model: "gemini-2.5-flash", promptTokens: 2000, outputTokens: 100, thinkingTokens: 300, cachedTokens: 500 }];
  t.addError(err);
  assert.equal(t.calls, 2);
  assert.equal(t.inputTokens, 3000);
  assert.equal(t.outputTokens, 300);
  assert.equal(t.thinkingTokens, 300);
  assert.equal(t.cachedTokens, 500);
  assert.ok(t.costUsd > 0);
  t.addError(new Error("plain")); // errors without a ledger are fine
  assert.equal(t.calls, 2);
});

// ------------------------------------------------------------ spending limits
const status = (o: Record<string, unknown> = {}) =>
  parseBudgetRow({
    enabled: true, day_spent: 1, month_spent: 10, daily_limit: 10, monthly_limit: 150,
    warn_ratio: 0.8, user_day_spent: 0, per_user_daily_usd: 0, ...o,
  })!;

test("budget: under, daily, monthly and per-user limits", () => {
  assert.equal(judgeBudget(status()).ok, true);
  const day = judgeBudget(status({ day_spent: 10 }));
  assert.ok(!day.ok && day.scope === "day");
  const month = judgeBudget(status({ month_spent: 150 }));
  assert.ok(!month.ok && month.scope === "month");
  const user = judgeBudget(status({ per_user_daily_usd: 0.5, user_day_spent: 0.5 }));
  assert.ok(!user.ok && user.scope === "user");
  // a per-user cap of 0 means "off"
  assert.equal(judgeBudget(status({ per_user_daily_usd: 0, user_day_spent: 99 })).ok, true);
  // the switch turns every limit off
  assert.equal(judgeBudget(status({ enabled: false, day_spent: 999 })).ok, true);
  assert.equal(parseBudgetRow(null), null);
});

// ------------------------------------------------- database helpers (fail open)
const fakeAdmin = (rpc: (name: string, args: any) => Promise<any>) => ({ rpc }) as any;

test("duplicates: the second identical request in a slot is flagged", async () => {
  const seen = new Set<string>();
  const admin = fakeAdmin(async (_n, a) => {
    const k = `${a.p_user}|${a.p_kind}|${a.p_bucket}`;
    const first = !seen.has(k);
    seen.add(k);
    return { data: first, error: null }; // volt_ai_consume: true while under the limit
  });
  const now = new Date("2026-12-14T09:31:24Z");
  assert.equal(await isDuplicateRequest(admin, "u", "abc", now), false);
  assert.equal(await isDuplicateRequest(admin, "u", "abc", now), true);
  assert.equal(await isDuplicateRequest(admin, "u", "other", now), false);
  assert.equal(slotKey(now), "2026-12-14T09:31:2");
  // database trouble must never block a request
  const broken = fakeAdmin(async () => { throw new Error("db down"); });
  assert.equal(await isDuplicateRequest(broken, "u", "abc", now), false);
});

test("usage log: writes one row with totals and never throws", async () => {
  let sent: any = null;
  const admin = fakeAdmin(async (_n, a) => { sent = a; return { error: null }; });
  const t = new UsageTracker(loadPrices(env({})));
  t.add([{ model: "gemini-2.5-flash", promptTokens: 100, outputTokens: 50, thinkingTokens: 10, cachedTokens: 0 }]);
  await recordUsage(admin, {
    userId: "u", feature: "assistant", tier: "standard", complexity: "medium",
    model: "gemini-2.5-flash", tracker: t, success: true, escalated: true,
    escalationReason: "x", latencyMs: 1234.6,
  });
  assert.equal(sent.p_input, 100);
  assert.equal(sent.p_thinking, 10);
  assert.equal(sent.p_escalated, true);
  assert.equal(sent.p_latency, 1235);
  await assert.doesNotReject(recordUsage(fakeAdmin(async () => { throw new Error("boom"); }), {
    userId: "u", feature: "moderation", tier: "lite", complexity: "low", model: "m",
    tracker: t, success: false, errorKind: "http", escalated: false, latencyMs: 1,
  }));
});

// ------------------------------------------------------- gemini failure modes
const ok = (obj: unknown, usage: Record<string, number> = { promptTokenCount: 10, candidatesTokenCount: 5 }) => ({
  candidates: [{ content: { parts: [{ text: JSON.stringify(obj) }] }, finishReason: "STOP" }],
  usageMetadata: usage,
});
const resp = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
const base = (fetchImpl: any, extra: any = {}) => ({
  apiKey: "k", model: "m1", system: "s", contents: [{ role: "user", parts: [{ text: "hi" }] }],
  fetchImpl, sleepImpl: async () => {}, logImpl: () => {}, ...extra,
});

test("fallback: unknown model (404) moves to the next model instead of failing", async () => {
  const urls: string[] = [];
  const f = async (u: any) => {
    urls.push(String(u));
    return urls.length === 1 ? resp(404, { error: { message: "model not found" } }) : resp(200, ok({ a: 1 }));
  };
  const r = await generateJson(base(f, { fallbackModels: ["m2", "m3"] }));
  assert.equal(r.model, "m2");
  assert.equal(urls.length, 2);
  // with nothing to fall back to, a 404 is a real error
  await assert.rejects(generateJson(base(async () => resp(404, { error: { message: "nf" } }))));
});

test("fallback: walks the whole chain once, never loops", async () => {
  const seen: string[] = [];
  const f = async (u: any) => {
    seen.push(String(u).match(/models\/([^:]+):/)![1]);
    return resp(429, { error: { message: "rate" } });
  };
  await assert.rejects(generateJson(base(f, { fallbackModels: ["m2", "m3"], maxAttempts: 6, deadlineMs: 60_000 })));
  assert.deepEqual(seen.slice(0, 3), ["m1", "m2", "m3"]);
  assert.ok(seen.length <= 6, `no infinite retries (${seen.length})`);
});

test("fallback: an overloaded model (5xx twice) hands over to the next", async () => {
  const seen: string[] = [];
  const f = async (u: any) => {
    const m = String(u).match(/models\/([^:]+):/)![1];
    seen.push(m);
    return m === "m1" ? resp(503, { error: { message: "overloaded" } }) : resp(200, ok({ a: 1 }));
  };
  const r = await generateJson(base(f, { fallbackModels: ["m2"], maxAttempts: 4 }));
  assert.equal(r.model, "m2");
  assert.deepEqual(seen, ["m1", "m1", "m2"]);
});

test("accounting: billed-but-unusable answers are in the ledger", async () => {
  let calls = 0;
  const f = async () => {
    calls++;
    return calls === 1
      ? resp(200, { candidates: [{ content: { parts: [{ text: "not json" }] }, finishReason: "STOP" }], usageMetadata: { promptTokenCount: 500, candidatesTokenCount: 40, thoughtsTokenCount: 70 } })
      : resp(200, ok({ a: 1 }, { promptTokenCount: 500, candidatesTokenCount: 10, cachedContentTokenCount: 400 }));
  };
  const r = await generateJson(base(f, { maxAttempts: 3 }));
  assert.equal(r.ledger.length, 2);
  assert.equal(r.ledger[0].thinkingTokens, 70);
  assert.equal(r.ledger[1].cachedTokens, 400);
});

test("retries: invalid JSON is retried at most once (each answer is paid for)", async () => {
  let calls = 0;
  const junk = { candidates: [{ content: { parts: [{ text: "nope" }] }, finishReason: "STOP" }], usageMetadata: { promptTokenCount: 1, candidatesTokenCount: 1 } };
  let err: any;
  try {
    await generateJson(base(async () => { calls++; return resp(200, junk); }, { maxAttempts: 5 }));
  } catch (e) { err = e; }
  assert.equal(err.kind, "bad_response");
  assert.equal(calls, 2);
  assert.equal(err.ledger.length, 2); // the error carries what was billed
});

test("truncation: hitting the output limit is reported, not retried blindly", async () => {
  let calls = 0;
  const cut = { candidates: [{ content: { parts: [{ text: '{"a":' }] }, finishReason: "MAX_TOKENS" }], usageMetadata: { promptTokenCount: 5, candidatesTokenCount: 100 } };
  let err: any;
  try { await generateJson(base(async () => { calls++; return resp(200, cut); }, { maxAttempts: 4 })); } catch (e) { err = e; }
  assert.equal(err.kind, "truncated");
  assert.equal(calls, 1);
});

test("failures: 429 retries are bounded and honour the deadline", async () => {
  let calls = 0;
  await assert.rejects(
    generateJson(base(async () => { calls++; return resp(429, { error: { message: "rate" } }); }, { maxAttempts: 3 })),
    (e: any) => e instanceof GeminiError,
  );
  assert.ok(calls <= 3);
});

// -------------------------------------------------------------- prompt sizes
test("prompts: chat prompts are far smaller than the build prompt", () => {
  const catalogue = Array.from({ length: 96 }, (_, i) => ({
    type: `Part ${i}`, engine: "resistor", pins: ["a", "b"], params: { value: 1000 }, category: "x",
  })) as any;
  const full = buildSystemPrompt("analog", catalogue).length;
  const chat = buildChatPrompt("analog", "chat").length;
  const liteText = buildChatPrompt("analog", "lite");
  const lite = liteText.length;
  assert.ok(lite < chat && chat < full, `${lite} < ${chat} < ${full}`);
  assert.match(buildChatPrompt("digital", "chat"), /DIGITAL/);
  assert.match(liteText, /action "none"/);
});

test("cost: gemini-3.8-flash doubles on 2027-01-01 (date-aware schedule)", () => {
  const p = loadPrices(env({}));
  const u = { model: "gemini-3.8-flash", promptTokens: 1e6, outputTokens: 1e6, thinkingTokens: 0, cachedTokens: 0 };
  assert.ok(Math.abs(estimateCost(u, p, new Date("2026-12-31T23:00:00Z")) - 4.5) < 1e-9);
  assert.ok(Math.abs(estimateCost(u, p, new Date("2027-01-01T00:00:00Z")) - 9.0) < 1e-9);
});
