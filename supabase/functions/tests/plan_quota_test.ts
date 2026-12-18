import { test } from "node:test";
import assert from "node:assert/strict";
const R = "../_shared";
const { Allowance, isBuildRequest, limitsFor, planFor } = await import(R + "/plan_quota.ts");
const fake = () => { const c: Record<string, number> = {}; return { c, rpc: async (n: string, a: any) => {
  const k = a.p_kind + a.p_bucket;
  if (n === "volt_ai_consume") { c[k] = (c[k] ?? 0) + 1; return { data: c[k] <= a.p_limit }; }
  c[k] = Math.max((c[k] ?? 0) - 1, 0); return {}; } }; };
const now = new Date("2026-12-16T00:00:00Z"), Q = "assistant_month2026-12", B = "build_month2026-12";
test("free limits", async () => {
  const a = fake(), run = async (build: boolean, made = build) => { const x = new Allowance(a, "u", limitsFor("free"), now); const d = await x.reserve(build); if (!d) await x.settle(made); return d; };
  assert.equal(await run(true), null); assert.equal(await run(true), null);
  assert.equal(await run(true), "builds"); assert.equal(a.c[Q], 2);
  for (let i = 0; i < 8; i++) assert.equal(await run(false), null);
  assert.equal(await run(false), "questions"); assert.equal(a.c[Q], 10); assert.equal(a.c[B], 2);
});
test("refunds", async () => {
  const a = fake(), x = new Allowance(a, "u", limitsFor("free"), now);
  await x.reserve(true); await x.refund(); assert.deepEqual([a.c[Q], a.c[B]], [0, 0]);
  const y = new Allowance(a, "u", limitsFor("free"), now);
  await y.reserve(true); await y.settle(false); assert.deepEqual([a.c[Q], a.c[B]], [1, 0]);
});
test("build detection and plan", async () => {
  assert.ok(isBuildRequest("auto", "Can you build a blinker")); assert.ok(!isBuildRequest("auto", "what happens if I add a resistor"));
  const db = (data: any) => ({ from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({ data }) }) }) }) });
  assert.equal(await planFor(db(null), "u", now), "free");
  assert.equal(await planFor(db({ plan: "plus", expires_at: null }), "u", now), "plus");
  assert.equal(await planFor(db({ plan: "plus", expires_at: "2026-01-01" }), "u", now), "free");
});
