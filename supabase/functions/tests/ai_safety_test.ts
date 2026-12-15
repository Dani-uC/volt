// MOCKED regression tests for the second review (no Gemini, no Supabase).
//   node --experimental-strip-types --test supabase/functions/tests/ai_safety_test.ts
import test from "node:test";
import assert from "node:assert/strict";

import { GeminiError } from "../_shared/gemini.ts";
import {
  estimatePromptTokens,
  fallbackChain,
  loadModelConfig,
  loadPrices,
  worstCaseCallUsd,
} from "../_shared/ai_models.ts";
import { classifyAssistant } from "../_shared/ai_router.ts";
import type { Route } from "../_shared/ai_router.ts";
import { MAX_REPAIRS, runAssistantFlow } from "../_shared/assistant_flow.ts";
import type { CircuitCheck, FlowDeps } from "../_shared/assistant_flow.ts";
import {
  BudgetDenied,
  BudgetGuard,
  isDuplicateRequest,
  recordUsage,
  requestFingerprint,
  reserveBudget,
  slotKeyN,
  topupBudget,
  UsageTracker,
} from "../_shared/ai_usage.ts";
import { finalDecision, insertStatusFor, runModeration } from "../_shared/moderation_flow.ts";
import type { PassResult } from "../_shared/moderation_flow.ts";
import { decide, normaliseVerdict } from "../_shared/moderation_policy.ts";
import type { Verdict } from "../_shared/moderation_policy.ts";

const env = (m: Record<string, string>) => (n: string) => m[n];
const cfg = loadModelConfig(env({}));
const proCfg = loadModelConfig(env({ GEMINI_MODEL_PRO: "stronger-model" }));
const route = (p: string): Route =>
  classifyAssistant({ prompt: p, intent: "auto", imageCount: 0, circuit: null, simState: null, historyTurns: 1 });

// ================================================================ 1. design problems
const build = () => ({ reply: "ok", description: "d", action: "replace_circuit", circuit_json: "{}", warnings: ["model warning"], assumptions: [] });
const good: CircuitCheck = { circuit: { c: 1 }, errors: [], warnings: [], designProblems: [] };
const structural: CircuitCheck = { circuit: null, errors: ["unknown pin"], warnings: [], designProblems: [] };
const electrical: CircuitCheck = { circuit: { c: 1 }, errors: [], warnings: ["validator warning"], designProblems: ["LED has no series resistor"] };

function harness(checks: CircuitCheck[], over: Partial<FlowDeps> & { cfg?: typeof cfg } = {}) {
  const calls: Route[] = [];
  const prompts: string[] = [];
  let ci = 0;
  const deps: FlowDeps = {
    cfg,
    generate: async (c, r) => {
      calls.push(r);
      prompts.push(JSON.stringify(c.slice(-1)));
      const rep = build();
      return { data: rep, rawText: JSON.stringify(rep), model: cfg.models[r.tier] };
    },
    normalise: (d) => d as never,
    check: () => checks[Math.min(ci++, checks.length - 1)],
    remainingMs: () => 90_000,
    isSoftError: () => false,
    ...over,
  };
  return { deps, calls, prompts };
}

test("design: structural failure -> repaired -> ok", async () => {
  const h = harness([structural, good]);
  const o = await runAssistantFlow(h.deps, route("Build a voltage divider"), []);
  assert.equal(o.status, "ok");
  assert.equal(o.repairs, 1);
});

test("design: electrical-design failure WITHOUT structural errors triggers a repair", async () => {
  const h = harness([electrical, good]);
  const o = await runAssistantFlow(h.deps, route("Build an LED circuit"), []);
  assert.equal(o.status, "ok");
  assert.equal(o.repairs, 1);
  assert.match(h.prompts[1], /electrical check/);
  assert.match(h.prompts[1], /series resistor/);
});

test("design: successful electrical repair returns the repaired circuit with no problems", async () => {
  const h = harness([electrical, electrical, good]);
  const o = await runAssistantFlow(h.deps, route("Build an LED circuit"), []);
  assert.equal(o.status, "ok");
  assert.equal(o.repairs, 2);
  if (o.status === "ok") assert.deepEqual(o.circuit, good.circuit);
});

test("design: an unresolved electrical problem is NEVER returned as success", async () => {
  const h = harness([electrical]);
  const o = await runAssistantFlow(h.deps, route("Build an LED circuit"), []);
  assert.equal(o.status, "invalid");
  if (o.status === "invalid") {
    assert.deepEqual(o.designProblems, ["LED has no series resistor"]);
    assert.deepEqual(o.structuralErrors, []);
    assert.ok(o.validationErrors.includes("LED has no series resistor"));
  }
});

test("design: the final high-thinking attempt is used for an electrical failure too", async () => {
  const h = harness([electrical]);
  const o = await runAssistantFlow(h.deps, route("Build an LED circuit"), []);
  assert.equal(h.calls.length, 1 + MAX_REPAIRS + 1);
  assert.ok(h.calls.at(-1)!.thinking === "high");
  assert.equal(o.escalated, true);
});

test("design: failed electrical repair after the final attempt is invalid and keeps warnings", async () => {
  const h = harness([electrical]);
  const o = await runAssistantFlow(h.deps, route("Build an LED circuit"), []);
  assert.equal(o.status, "invalid");
  if (o.status === "invalid") {
    assert.ok(o.warnings.includes("model warning"));
    assert.ok(o.warnings.includes("validator warning"));
  }
});

test("design: mixed failures — structural first, then electrical, then fixed", async () => {
  const h = harness([structural, electrical, good]);
  const o = await runAssistantFlow(h.deps, route("Build an LED circuit"), []);
  assert.equal(o.status, "ok");
  assert.equal(o.repairs, 2);
});

test("design: with a configured pro model the final attempt goes there, for either failure type", async () => {
  for (const bad of [structural, electrical]) {
    const h = harness([bad], { cfg: proCfg });
    await runAssistantFlow(h.deps, route("Build an LED circuit"), []);
    assert.equal(h.calls.filter((r) => r.tier === "pro").length, 1);
  }
});

test("design: no invalid circuit is ever success (exhaustive over outcomes)", async () => {
  for (const seq of [[structural], [electrical], [structural, electrical], [electrical, structural]]) {
    for (const ms of [90_000, 5_000]) {
      const h = harness(seq, { remainingMs: () => ms });
      const o = await runAssistantFlow(h.deps, route("Build an LED circuit"), []);
      assert.notEqual(o.status, "ok", JSON.stringify(seq) + ms);
    }
  }
});

// ================================================================ 3. fallback scenarios
test("fallback: Standard never falls back to Lite (default config)", () => {
  assert.deepEqual(fallbackChain("standard", cfg), []);
});
test("fallback: Standard with an explicit pro model may use it", () => {
  assert.deepEqual(fallbackChain("standard", proCfg), ["stronger-model"]);
});
test("fallback: Lite may escalate to Standard", () => {
  assert.deepEqual(fallbackChain("lite", cfg), [cfg.models.standard]);
  assert.deepEqual(fallbackChain("lite", proCfg), [cfg.models.standard, "stronger-model"]);
});
test("fallback: a Lite-class extra secret is ignored for Standard", () => {
  assert.deepEqual(fallbackChain("standard", cfg, "gemini-2.5-flash-lite"), []);
  assert.deepEqual(fallbackChain("standard", cfg, cfg.models.lite), []);
  assert.deepEqual(fallbackChain("standard", cfg, "gemini-3.6-flash"), ["gemini-3.6-flash"]);
});
test("fallback: pro tier never falls to Lite", () => {
  assert.ok(!fallbackChain("pro", proCfg, cfg.models.lite).includes(cfg.models.lite));
});
test("fallback: circuit, troubleshooting and repair routes are Standard-tier, so never Lite-backed", () => {
  for (const q of ["Build a 555 timer", "why is my circuit not working, troubleshoot it", "fix this repair the circuit"]) {
    const r = route(q);
    assert.notEqual(r.tier, "lite", q);
    assert.ok(!fallbackChain(r.tier, cfg).includes(cfg.models.lite));
  }
});
test("fallback: duplicates and the chosen model are removed", () => {
  const c = fallbackChain("lite", proCfg, cfg.models.standard);
  assert.equal(new Set(c).size, c.length);
  assert.ok(!c.includes(cfg.models.lite));
});

// ================================================================ 4. moderation flow
const V = (over: Partial<Verdict> = {}): Verdict =>
  normaliseVerdict({ tier: "core_technical", is_allowed: true, confidence: "high", topic_area: "electronics", reason: "ok", ...over })!;
const ok = (v: Verdict | null, model: string): PassResult => ({ verdict: v, model, errorDetail: v ? null : "boom", errorKind: v ? null : "http" });

function mod(lite: PassResult, standard: PassResult, c = cfg) {
  const calls: string[] = [];
  return {
    calls,
    run: () =>
      runModeration(c, async (tier) => {
        calls.push(tier);
        return tier === "lite" ? lite : standard;
      }),
  };
}

test("moderation: a HIGH-confidence allowed Lite verdict skips the second opinion", async () => {
  const m = mod(ok(V(), cfg.models.lite), ok(null, cfg.models.standard));
  const r = await m.run();
  assert.deepEqual(m.calls, ["lite"]);
  assert.equal(finalDecision(r), "published");
});

test("moderation: EVERY other Lite verdict requires Standard", async () => {
  const others = [
    V({ confidence: "medium" }),
    V({ confidence: "low" }),
    V({ is_allowed: false, tier: "off_topic", confidence: "high" }),
    V({ is_allowed: false, tier: "off_topic", confidence: "medium" }),
    V({ tier: "culture_adjacent", confidence: "medium" }),
    V({ is_allowed: false, confidence: "high" }), // contradictory
    null,
  ];
  for (const l of others) {
    const m = mod(ok(l, cfg.models.lite), ok(V({ confidence: "high" }), cfg.models.standard));
    await m.run();
    assert.deepEqual(m.calls, ["lite", "standard"], JSON.stringify(l));
  }
});

test("moderation: the Standard verdict is final (overrides Lite both ways)", async () => {
  let r = await mod(ok(V({ confidence: "medium" }), cfg.models.lite), ok(V({ is_allowed: false, tier: "off_topic", confidence: "high" }), cfg.models.standard)).run();
  assert.equal(finalDecision(r), "rejected");
  r = await mod(ok(V({ is_allowed: false, tier: "off_topic", confidence: "high" }), cfg.models.lite), ok(V({ confidence: "high" }), cfg.models.standard)).run();
  assert.equal(finalDecision(r), "published");
});

test("moderation: Standard failure => pending review, NOT the Lite verdict", async () => {
  // Lite says "published, medium confidence" — exactly the verdict that must not publish alone.
  const m = mod(ok(V({ confidence: "medium" }), cfg.models.lite), ok(null, cfg.models.standard));
  const r = await m.run();
  assert.equal(r.verdict, null);
  assert.equal(finalDecision(r), "error_review");
  assert.equal(insertStatusFor(finalDecision(r)), "pending_review");
  assert.match(r.errorDetail ?? "", /second opinion unavailable/);
});

test("moderation: no failed call can publish (every failure combination)", async () => {
  const lites = [null, V({ confidence: "medium" }), V({ confidence: "low" }), V({ is_allowed: false, tier: "off_topic" })];
  for (const l of lites) {
    const r = await mod(ok(l, cfg.models.lite), ok(null, cfg.models.standard)).run();
    assert.equal(insertStatusFor(finalDecision(r)), "pending_review");
  }
  // both fail
  const r = await mod(ok(null, cfg.models.lite), ok(null, cfg.models.standard)).run();
  assert.equal(insertStatusFor(finalDecision(r)), "pending_review");
});

test("moderation: only decide()==='published' with a verdict is ever public", () => {
  assert.equal(insertStatusFor(finalDecision({ verdict: null })), "pending_review");
  for (const d of ["rejected", "pending_review", "error_review"] as const) assert.equal(insertStatusFor(d), "pending_review");
  assert.equal(insertStatusFor("published"), "published");
  assert.equal(decide(V({ confidence: "low" })), "pending_review");
});

test("moderation: routing off (kill switch) = one Standard pass, still no Lite", async () => {
  const off = loadModelConfig(env({ AI_ROUTING_ENABLED: "false" }));
  const m = mod(ok(V(), off.models.lite), ok(V(), off.models.standard), off);
  const r = await m.run();
  assert.deepEqual(m.calls, ["standard"]);
  assert.equal(finalDecision(r), "published");
});

test("moderation: Lite that fell forward to Standard is treated as the Standard verdict", async () => {
  const m = mod(ok(V({ confidence: "medium" }), cfg.models.standard), ok(null, cfg.models.standard));
  const r = await m.run();
  assert.deepEqual(m.calls, ["lite"]);
  assert.equal(r.usedTier, "standard");
});

test("moderation: a legacy GEMINI_MODERATION_MODEL does not change the model config", () => {
  const legacy = loadModelConfig(env({ GEMINI_MODERATION_MODEL: "gemini-2.5-flash" }));
  assert.equal(legacy.routing, true);
  assert.equal(legacy.models.lite, "gemini-3.5-flash-lite");
  assert.equal(legacy.models.standard, "gemini-3.8-flash");
});

// ================================================================ 2. budget
type Rpc = (fn: string, a: Record<string, unknown>) => Promise<{ data?: unknown; error?: { message: string } | null }>;
const admin = (rpc: Rpc) => ({ rpc }) as never;

test("budget: unavailable / error / unexpected result / missing budget row all FAIL CLOSED", async () => {
  const cases: Rpc[] = [
    async () => ({ error: { message: "down" } }),
    async () => { throw new Error("net"); },
    async () => ({ data: [] }),
    async () => ({ data: null }),
    async () => ({ data: [{ nonsense: true }] }),
    async () => ({ data: [{ ok: "yes" }] }),
    async () => ({ data: [{ ok: false, scope: "config" }] }), // missing budget row (SQL)
  ];
  for (const rpc of cases) {
    const r = await reserveBudget(admin(rpc), "u", "assistant", 0.1);
    assert.equal(r.ok, false);
  }
  const missing = await reserveBudget(admin(cases[6]), "u", "assistant", 0.1);
  assert.deepEqual(missing, { ok: false, scope: "config" });
});

test("budget: top-up also fails closed", async () => {
  assert.deepEqual(await topupBudget(admin(async () => ({ error: { message: "x" } })), "h", 1), { ok: false, scope: "unavailable" });
  assert.deepEqual(await topupBudget(admin(async () => ({ data: [{ ok: false, scope: "hold" }] })), "h", 1), { ok: false, scope: "hold" });
  assert.deepEqual(await topupBudget(admin(async () => ({ data: [{ ok: true }] })), "h", 1), { ok: true });
});

test("budget: worst-case bound uses prompt + full output cap at the dearest model, x2 for a JSON retry", () => {
  const p = loadPrices(env({}));
  const at = new Date("2027-01-02");
  const one = worstCaseCallUsd({ models: ["gemini-3.8-flash"], promptTokens: 10_000, maxOutputTokens: 16_384, responses: 1, prices: p, at });
  assert.ok(Math.abs(one - (10_000 * 1.5 + 16_384 * 7.5) / 1e6) < 1e-6);
  const two = worstCaseCallUsd({ models: ["gemini-3.8-flash"], promptTokens: 10_000, maxOutputTokens: 16_384, prices: p, at });
  assert.ok(Math.abs(two - 2 * one) < 1e-5);
  const mixed = worstCaseCallUsd({ models: ["gemini-3.5-flash-lite", "gemini-3.8-flash"], promptTokens: 1000, maxOutputTokens: 1000, responses: 1, prices: p, at });
  assert.ok(mixed >= (1000 * 1.5 + 1000 * 7.5) / 1e6 - 1e-9); // dearest wins
});

test("budget: the bound grows with the route (a hard build reserves far more than a definition)", () => {
  const small = worstCaseCallUsd({ models: ["gemini-3.8-flash"], promptTokens: 2000, maxOutputTokens: 4096 });
  const big = worstCaseCallUsd({ models: ["gemini-3.8-flash"], promptTokens: 30_000, maxOutputTokens: 65_536 });
  assert.ok(big > small * 5);
});

test("budget: prompt estimate counts text and a flat allowance per image", () => {
  const t = estimatePromptTokens("x".repeat(350), [{ parts: [{ text: "y".repeat(350) }, { inlineData: { data: "AAAA" } }] }], 2500);
  assert.equal(t, 200 + 2500);
});

/** Fake SQL: global hold ledger with a limit, serialised like the advisory lock. */
function fakeSql(limit: number, finished = 0) {
  const holds = new Map<string, number>();
  let n = 0;
  const total = () => finished + [...holds.values()].reduce((a, b) => a + b, 0);
  const rpc: Rpc = async (fn, a) => {
    await Promise.resolve();
    if (fn === "volt_ai_reserve") {
      const est = Number(a.p_estimate);
      if (total() + est > limit + 1e-9) return { data: [{ ok: false, scope: "day" }] };
      const id = `h${++n}`;
      holds.set(id, est);
      return { data: [{ ok: true, hold_id: id }] };
    }
    if (fn === "volt_ai_topup") {
      const cur = holds.get(String(a.p_hold));
      if (cur === undefined) return { data: [{ ok: false, scope: "hold" }] };
      const delta = Math.max(Number(a.p_total) - cur, 0);
      if (total() + delta > limit + 1e-9) return { data: [{ ok: false, scope: "day" }] };
      holds.set(String(a.p_hold), cur + delta);
      return { data: [{ ok: true }] };
    }
    return { error: null };
  };
  return { rpc, holds, total };
}

test("budget: guard tops up before each call (multiple model calls in one request)", async () => {
  const sql = fakeSql(10);
  const o = await BudgetGuard.open(admin(sql.rpc), "u", "assistant", 0.2);
  assert.ok(o.ok);
  if (!o.ok) return;
  await o.guard.ensure(0.1);   // covered: no top-up
  assert.equal(sql.total(), 0.2);
  await o.guard.ensure(0.5);   // repair call: 0.3 spent + 0.2 bound
  assert.equal(sql.total(), 0.5);
  await o.guard.ensure(1.4);   // final escalation
  assert.equal(sql.total(), 1.4);
});

test("budget: an UNDERESTIMATED reservation cannot be exceeded — the next call is refused", async () => {
  const sql = fakeSql(1.0);
  const o = await BudgetGuard.open(admin(sql.rpc), "u", "assistant", 0.3);
  assert.ok(o.ok);
  if (!o.ok) return;
  // The first call really cost 0.9 (estimate was 0.3); the repair needs 0.9 + 0.5.
  await assert.rejects(() => o.guard.ensure(1.4), (e: unknown) => e instanceof BudgetDenied && e.scope === "day");
  assert.equal(sql.total(), 0.3); // hold unchanged
});

test("budget: top-up on an expired hold is refused (never spend unreserved)", async () => {
  const sql = fakeSql(10);
  const o = await BudgetGuard.open(admin(sql.rpc), "u", "assistant", 0.2);
  if (!o.ok) throw new Error("open");
  sql.holds.clear();
  await assert.rejects(() => o.guard.ensure(0.5), BudgetDenied);
});

test("budget: limits switched off by the owner (no hold) need no top-ups", async () => {
  const g = new BudgetGuard(admin(async () => { throw new Error("must not be called"); }), null, 0);
  await g.ensure(99);
});

test("budget: concurrent requests with progressive top-ups never exceed the limit", async () => {
  const sql = fakeSql(2.0);
  const run = async () => {
    const o = await BudgetGuard.open(admin(sql.rpc), "u", "assistant", 0.1);
    if (!o.ok) return "denied-open";
    try {
      await o.guard.ensure(0.4);
      await o.guard.ensure(0.9);
      return "full";
    } catch (_) {
      return "denied-topup";
    }
  };
  const results = await Promise.all(Array.from({ length: 40 }, run));
  assert.ok(sql.total() <= 2.0 + 1e-9, `reserved ${sql.total()}`);
  assert.ok(results.filter((r) => r === "full").length <= 2);
  assert.ok(results.some((r) => r !== "full"));
});

test("budget: moderation reserves BOTH passes before the first call", async () => {
  const sql = fakeSql(10);
  const bound = (tier: "lite" | "standard") => worstCaseCallUsd({ models: [cfg.models[tier]], promptTokens: 1500, maxOutputTokens: 512 });
  const both = bound("lite") + bound("standard");
  const o = await BudgetGuard.open(admin(sql.rpc), "u", "moderation", both);
  if (!o.ok) throw new Error("open");
  await o.guard.ensure(0 + bound("lite"));
  await o.guard.ensure(0.0003 + bound("standard")); // second pass: already covered
  assert.ok(Math.abs(sql.total() - both) < 1e-9);
});

test("budget: BudgetDenied is raised with a scope the handler can map to a 503", async () => {
  const sql = fakeSql(0.05);
  const o = await BudgetGuard.open(admin(sql.rpc), "u", "assistant", 0.5);
  assert.deepEqual(o, { ok: false, scope: "day" });
});

// ================================================================ 5. per-model accounting
test("accounting: usage is split per model and adds up to the request total", () => {
  const t = new UsageTracker();
  t.add([{ model: cfg.models.lite, promptTokens: 1000, outputTokens: 50, thinkingTokens: 0, cachedTokens: 0 }]);
  t.add([{ model: cfg.models.standard, promptTokens: 3000, outputTokens: 400, thinkingTokens: 900, cachedTokens: 1000 }]);
  t.add([{ model: cfg.models.standard, promptTokens: 3500, outputTokens: 300, thinkingTokens: 100, cachedTokens: 0 }]);
  const rows = t.byModel(cfg);
  assert.equal(rows.length, 2);
  const lite = rows.find((r) => r.tier === "lite")!;
  const std = rows.find((r) => r.tier === "standard")!;
  assert.equal(lite.calls, 1);
  assert.equal(std.calls, 2);
  assert.equal(std.thinking, 1000);
  assert.equal(std.cached, 1000);
  assert.ok(Math.abs(rows.reduce((a, r) => a + r.cost, 0) - t.costUsd) < 1e-5);
});

test("accounting: recordUsage sends the per-model rows and the request total together", async () => {
  let args: Record<string, unknown> = {};
  const t = new UsageTracker();
  t.add([{ model: cfg.models.lite, promptTokens: 1000, outputTokens: 50, thinkingTokens: 0, cachedTokens: 0 }]);
  t.add([{ model: cfg.models.standard, promptTokens: 3000, outputTokens: 400, thinkingTokens: 0, cachedTokens: 0 }]);
  await recordUsage(admin(async (_f, a) => { args = a; return { error: null }; }), {
    userId: "u", feature: "assistant", tier: "standard", complexity: "medium", model: cfg.models.standard, tracker: t,
    success: true, escalated: true, escalationReason: "weak", latencyMs: 5, requestedModel: cfg.models.lite, holdId: "h", cfg,
  });
  const models = args.p_models as { tier: string; cost: number }[];
  assert.deepEqual(models.map((m) => m.tier).sort(), ["lite", "standard"]);
  assert.ok(Math.abs(Number(args.p_cost) - models.reduce((a, m) => a + m.cost, 0)) < 1e-5);
  assert.equal(args.p_calls, 2);
  assert.equal(args.p_escalated, true);
});

// ================================================================ 6. duplicates
test("fingerprint: different circuit CONTENT of the same size gives a different fingerprint", async () => {
  const a = await requestFingerprint({ userId: "u", prompt: "p", circuit: { r: 100 } });
  const b = await requestFingerprint({ userId: "u", prompt: "p", circuit: { r: 200 } });
  assert.notEqual(a, b);
});
test("fingerprint: different image content with the same count/size differs", async () => {
  const a = await requestFingerprint({ userId: "u", prompt: "p", images: ["AAAA"] });
  const b = await requestFingerprint({ userId: "u", prompt: "p", images: ["AAAB"] });
  assert.notEqual(a, b);
});
test("fingerprint: identical requests match, key order does not matter", async () => {
  const a = await requestFingerprint({ userId: "u", prompt: "p", circuit: { a: 1, b: { c: 2, d: 3 } }, images: ["X"] });
  const b = await requestFingerprint({ userId: "u", prompt: "p", circuit: { b: { d: 3, c: 2 }, a: 1 }, images: ["X"] });
  assert.equal(a, b);
});
test("fingerprint: sim state, proposed circuit, session and intent all matter", async () => {
  const base = { userId: "u", prompt: "p" };
  const f = [
    await requestFingerprint(base),
    await requestFingerprint({ ...base, simState: { v: 1 } }),
    await requestFingerprint({ ...base, proposed: { x: 1 } }),
    await requestFingerprint({ ...base, sessionId: "s" }),
    await requestFingerprint({ ...base, intent: "sim_repair" }),
  ];
  assert.equal(new Set(f).size, f.length);
});
test("duplicates: a longer slot for post submissions; second identical request is refused, fails open on error", async () => {
  const seen = new Set<string>();
  const rpc: Rpc = async (_f, a) => {
    const k = `${a.p_kind}|${a.p_bucket}`;
    if (seen.has(k)) return { data: false };
    seen.add(k);
    return { data: true };
  };
  const now = new Date("2026-12-15T10:00:05Z");
  assert.equal(await isDuplicateRequest(admin(rpc), "u", "post:abc", now, 30), false);
  assert.equal(await isDuplicateRequest(admin(rpc), "u", "post:abc", new Date(now.getTime() + 20_000), 30), true);
  assert.equal(await isDuplicateRequest(admin(async () => ({ error: { message: "x" } })), "u", "post:abc", now, 30), false);
  assert.notEqual(slotKeyN(30, now), slotKeyN(30, new Date(now.getTime() + 30_000)));
});
