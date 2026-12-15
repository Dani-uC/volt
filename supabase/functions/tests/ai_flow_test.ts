// MOCKED tests (fake model, fake database). Nothing here calls Gemini or Supabase.
// Run:  node --experimental-strip-types --test supabase/functions/tests/ai_flow_test.ts
import test from "node:test";
import assert from "node:assert/strict";

import { GeminiError } from "../_shared/gemini.ts";
import { loadModelConfig } from "../_shared/ai_models.ts";
import { classifyAssistant, resolveModerationVerdict } from "../_shared/ai_router.ts";
import type { Route } from "../_shared/ai_router.ts";
import { MAX_REPAIRS, runAssistantFlow } from "../_shared/assistant_flow.ts";
import type { CircuitCheck, FlowDeps } from "../_shared/assistant_flow.ts";
import { recordUsage, releaseHold, reserveBudget, UsageTracker } from "../_shared/ai_usage.ts";
import { decide, normaliseVerdict } from "../_shared/moderation_policy.ts";

const env = (m: Record<string, string>) => (n: string) => m[n];
const cfg = loadModelConfig(env({}));
const route = (p: string, extra: Record<string, unknown> = {}): Route =>
  classifyAssistant({ prompt: p, intent: "auto", imageCount: 0, circuit: null, simState: null, historyTurns: 1, ...extra });

const build = (json = "{}") => ({
  reply: "ok", description: "d", action: "replace_circuit", circuit_json: json, warnings: [], assumptions: [],
});
const chat = (text = "A resistor limits current flowing in a circuit, measured in ohms. ".repeat(3)) => ({
  reply: text, description: "", action: "none", circuit_json: "", warnings: [], assumptions: [],
});

/** Fake model: returns replies[i] per call (last one repeats) and records the routes used. */
function harness(replies: unknown[], checks: CircuitCheck[], over: Partial<FlowDeps> = {}) {
  const calls: Route[] = [];
  let ci = 0;
  const deps: FlowDeps = {
    cfg,
    generate: async (_c, r) => {
      calls.push(r);
      const rep = replies[Math.min(calls.length - 1, replies.length - 1)];
      if (rep instanceof Error) throw rep;
      return { data: rep, rawText: JSON.stringify(rep), model: cfg.models[r.tier] };
    },
    normalise: (d) => d as never,
    check: () => checks[Math.min(ci++, checks.length - 1)],
    remainingMs: () => 90_000,
    isSoftError: () => false,
    ...over,
  };
  return { deps, calls };
}
const good: CircuitCheck = { circuit: { components: [] }, errors: [], warnings: [], designProblems: [] };
const bad = (e = "wire references unknown pin"): CircuitCheck => ({ circuit: null, errors: [e], warnings: [], designProblems: [] });

// ------------------------------------------------------------ VoltSim quality
test("quality: a valid circuit is returned ok with no repairs", async () => {
  const h = harness([build()], [good]);
  const o = await runAssistantFlow(h.deps, route("Build an LED circuit with a 330 ohm resistor"), []);
  assert.equal(o.status, "ok");
  assert.equal(o.repairs, 0);
  assert.equal(h.calls.length, 1);
});

test("quality: an invalid circuit is repaired and the repaired one is returned", async () => {
  const h = harness([build(), build()], [bad(), good]);
  const o = await runAssistantFlow(h.deps, route("Build a voltage divider"), []);
  assert.equal(o.status, "ok");
  assert.equal(o.repairs, 1);
});

test("quality: a circuit that never validates is NEVER returned as ok", async () => {
  const h = harness([build()], [bad()]);
  const o = await runAssistantFlow(h.deps, route("Build a voltage divider"), []);
  assert.equal(o.status, "invalid");
  if (o.status === "invalid") assert.ok(o.validationErrors.length > 0);
});

test("quality: repairs are capped; exactly ONE final escalation with high thinking", async () => {
  const h = harness([build()], [bad()]);
  const o = await runAssistantFlow(h.deps, route("Build a voltage divider"), []);
  // 1 first answer + MAX_REPAIRS repairs + 1 escalated repair
  assert.equal(h.calls.length, 1 + MAX_REPAIRS + 1);
  assert.equal(h.calls.filter((r) => r.thinking === "high").length >= 1, true);
  assert.equal(o.escalated, true);
  assert.equal(o.status, "invalid");
});

test("quality: with no separate pro model, escalation stays on the standard model", async () => {
  const h = harness([build()], [bad()]);
  await runAssistantFlow(h.deps, route("Build a voltage divider"), []);
  assert.ok(h.calls.every((r) => cfg.models[r.tier] === cfg.models.standard));
});

test("quality: when a pro model IS configured it is used once, after failed repairs", async () => {
  const proCfg = loadModelConfig(env({ GEMINI_MODEL_PRO: "big-model" }));
  const h = harness([build()], [bad()], { cfg: proCfg });
  await runAssistantFlow(h.deps, route("Build a voltage divider"), []);
  assert.equal(h.calls.filter((r) => r.tier === "pro").length, MAX_REPAIRS === 2 ? 1 : 1);
});

test("quality: no time left means no repair attempts, and still never ok", async () => {
  const h = harness([build()], [bad()], { remainingMs: () => 5_000 });
  const o = await runAssistantFlow(h.deps, route("Build a voltage divider"), []);
  assert.equal(h.calls.length, 1);
  assert.equal(o.status, "invalid");
});

test("quality: an unreadable reply is reported as unreadable, not ok", async () => {
  const h = harness([null], [good], { normalise: () => null });
  const o = await runAssistantFlow(h.deps, route("Build a voltage divider"), []);
  assert.equal(o.status, "unreadable");
});

test("quality: a failed repair call keeps the failure soft and still not ok", async () => {
  const h = harness([build(), new GeminiError("timeout", "slow", true)], [bad()], { isSoftError: () => true });
  const o = await runAssistantFlow(h.deps, route("Build a voltage divider"), []);
  assert.equal(o.status, "invalid");
});

test("quality: a hard (non-soft) repair failure is thrown, not hidden", async () => {
  const h = harness([build(), new GeminiError("auth", "bad key", false)], [bad()]);
  await assert.rejects(() => runAssistantFlow(h.deps, route("Build a voltage divider"), []));
});

test("quality: lite answers that edit the circuit are re-asked on standard", async () => {
  const lite = route("What is a resistor?");
  assert.equal(lite.tier, "lite");
  const h = harness([build(), chat()], [good]);
  const o = await runAssistantFlow(h.deps, lite, []);
  assert.equal(h.calls.length, 2);
  assert.equal(h.calls[1].tier, "standard");
  assert.equal(o.escalated, true);
});

test("quality: a fine lite answer is not re-asked", async () => {
  const h = harness([chat()], [good]);
  const o = await runAssistantFlow(h.deps, route("What is a resistor?"), []);
  assert.equal(h.calls.length, 1);
  assert.equal(o.status, "ok");
});

test("quality: circuit requests are never routed to the lite tier", () => {
  for (const q of ["Build a 555 timer circuit", "fix my circuit", "Add a capacitor across the LED"]) {
    assert.notEqual(route(q, { circuit: { components: [{ id: "a" }] } }).tier, "lite", q);
  }
});

// ------------------------------------------------------ moderation safety
const verdict = (over: Record<string, unknown> = {}) =>
  normaliseVerdict({ tier: "core_technical", is_allowed: true, confidence: "medium", topic_area: "electronics", reason: "ok", ...over });

test("moderation: a required second opinion that fails never publishes", () => {
  const first = verdict();
  assert.ok(first);
  const final = resolveModerationVerdict(first, true, null);
  assert.equal(final, null);
  // null verdict => the handler uses error_review => pending_review
  assert.equal(final ? decide(final) : "error_review", "error_review");
});

test("moderation: a confident first pass is used as is; a second opinion overrides", () => {
  const first = verdict({ confidence: "high" });
  assert.equal(resolveModerationVerdict(first, false, null), first);
  const second = verdict({ is_allowed: false, tier: "off_topic" });
  assert.equal(resolveModerationVerdict(first, true, second), second);
});

// ------------------------------------------- reservations (mocked database)
type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data?: unknown; error?: { message: string } | null }>;
const fakeAdmin = (rpc: Rpc) => ({ rpc }) as never;

test("budget: reservation passes, denial reports the scope", async () => {
  const ok = await reserveBudget(fakeAdmin(async () => ({ data: [{ ok: true, hold_id: "h1" }] })), "u", "assistant", 0.05);
  assert.deepEqual(ok, { ok: true, holdId: "h1" });
  const no = await reserveBudget(fakeAdmin(async () => ({ data: [{ ok: false, scope: "month" }] })), "u", "assistant", 0.05);
  assert.deepEqual(no, { ok: false, scope: "month" });
});

test("budget: a database outage FAILS CLOSED (no billable call)", async () => {
  const a = await reserveBudget(fakeAdmin(async () => ({ error: { message: "down" } })), "u", "moderation", 0.01);
  assert.deepEqual(a, { ok: false, scope: "unavailable" });
  const b = await reserveBudget(fakeAdmin(async () => { throw new Error("net"); }), "u", "moderation", 0.01);
  assert.deepEqual(b, { ok: false, scope: "unavailable" });
});

test("budget: concurrent requests against a limit admit only what fits (model of the SQL lock)", async () => {
  // The real guarantee is the SQL advisory lock (tested in ai_cost_control_db_test.sh
  // against PostgreSQL). Here we check the caller sends the estimate and handles a
  // mix of grants and refusals without mixing them up.
  let spent = 0;
  const limit = 0.5;
  const rpc: Rpc = async (_fn, a) => {
    const est = Number(a.p_estimate);
    await Promise.resolve();
    if (spent + est > limit + 1e-9) return { data: [{ ok: false, scope: "day" }] };
    spent += est;
    return { data: [{ ok: true, hold_id: `h${spent}` }] };
  };
  const results = await Promise.all(Array.from({ length: 30 }, () => reserveBudget(fakeAdmin(rpc), "u", "assistant", 0.05)));
  assert.equal(results.filter((r) => r.ok).length, 10);
  assert.equal(results.filter((r) => !r.ok).length, 20);
});

test("usage: the hold id travels with the record so SQL settles it atomically", async () => {
  let args: Record<string, unknown> = {};
  const t = new UsageTracker();
  t.add([{ model: "gemini-3.8-flash", promptTokens: 1000, outputTokens: 100, thinkingTokens: 400, cachedTokens: 200 }]);
  await recordUsage(fakeAdmin(async (_f, a) => { args = a; return { error: null }; }), {
    userId: "u", feature: "assistant", tier: "standard", complexity: "high", model: "gemini-3.8-flash", tracker: t,
    success: false, errorKind: "truncated", escalated: true, latencyMs: 12, fellBack: true,
    requestedModel: "gemini-3.8-flash", holdId: "hold-1",
  });
  assert.equal(args.p_hold, "hold-1");
  assert.equal(args.p_fell_back, true);
  assert.equal(args.p_thinking, 400);
  assert.equal(args.p_success, false); // failed requests are recorded too
  assert.ok(Number(args.p_cost) > 0);
});

test("usage: releasing a hold with no id does nothing; a failing release never throws", async () => {
  let called = 0;
  await releaseHold(fakeAdmin(async () => { called++; return {}; }), null);
  assert.equal(called, 0);
  await releaseHold(fakeAdmin(async () => { throw new Error("x"); }), "h");
});

test("usage: a failing usage write never throws into the request", async () => {
  const t = new UsageTracker();
  await recordUsage(fakeAdmin(async () => { throw new Error("db"); }), {
    userId: "u", feature: "assistant", tier: "lite", complexity: "low", model: "m", tracker: t,
    success: true, escalated: false, latencyMs: 1,
  });
});
