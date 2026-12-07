// Run with:  node --experimental-strip-types --test supabase/functions/tests/
// (also valid under `deno test`, but uses only node:test / node:assert).
import test from "node:test";
import assert from "node:assert/strict";

import { generateJson, GeminiError, parseRetryDelay } from "../_shared/gemini.ts";
import { decide, normaliseVerdict, buildModerationUserText } from "../_shared/moderation_policy.ts";
import { validateCircuit, sanitiseCatalogue, checkElectrical } from "../_shared/circuit_validator.ts";
import { sanitiseMessages, normaliseReply, buildSystemPrompt } from "../_shared/assistant_prompt.ts";
import { bucketKey, secondsUntilReset } from "../_shared/quota.ts";
import { isUuid, titleFromPrompt, loadHistory, HISTORY_LIMIT } from "../_shared/chat_history.ts";

// ---------------------------------------------------------------- moderation
const v = (tier: any, is_allowed: boolean, confidence: any) => ({
  tier, is_allowed, confidence, topic_area: "x", reason: "r",
});

test("decide(): routing table", () => {
  assert.equal(decide(v("core_technical", true, "high")), "published");
  assert.equal(decide(v("core_technical", true, "medium")), "published");
  assert.equal(decide(v("culture_adjacent", true, "high")), "published");
  assert.equal(decide(v("culture_adjacent", true, "medium")), "published");
  assert.equal(decide(v("off_topic", false, "high")), "rejected");
  assert.equal(decide(v("off_topic", false, "medium")), "pending_review");
  assert.equal(decide(v("off_topic", false, "low")), "pending_review");
  assert.equal(decide(v("core_technical", true, "low")), "pending_review");
  assert.equal(decide(v("culture_adjacent", true, "low")), "pending_review");
  // contradictory verdicts never publish/reject automatically
  assert.equal(decide(v("core_technical", false, "high")), "pending_review");
  assert.equal(decide(v("off_topic", true, "high")), "pending_review");
});

test("normaliseVerdict(): rejects junk, clips text", () => {
  assert.equal(normaliseVerdict(null), null);
  assert.equal(normaliseVerdict({ tier: "nope", is_allowed: true, confidence: "high" }), null);
  assert.equal(normaliseVerdict({ tier: "core_technical", is_allowed: "yes", confidence: "high" }), null);
  const ok = normaliseVerdict({
    tier: "core_technical", is_allowed: true, confidence: "high",
    topic_area: "", reason: "  a\n\n b ".padEnd(900, "z"),
  })!;
  assert.equal(ok.topic_area, "unspecified");
  assert.ok(ok.reason.length <= 300);
});

test("buildModerationUserText(): includes title/body/images", () => {
  const t = buildModerationUserText({ post_type: "question", title: "Why?", body: "", image_count: 2 });
  assert.match(t, /TITLE: Why\?/);
  assert.match(t, /\(empty\)/);
  assert.match(t, /Attached images: 2/);
});

// -------------------------------------------------------------------- gemini
const okBody = (obj: unknown) => ({
  candidates: [{ content: { parts: [{ text: JSON.stringify(obj) }] }, finishReason: "STOP" }],
  usageMetadata: { promptTokenCount: 10, candidatesTokenCount: 5 },
});
const resp = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", ...headers } });
const base = (fetchImpl: any, extra: any = {}) => ({
  apiKey: "k", model: "m1", system: "s", contents: [{ role: "user", parts: [{ text: "hi" }] }],
  fetchImpl, sleepImpl: async () => {}, ...extra,
});

test("parseRetryDelay()", () => {
  assert.equal(parseRetryDelay("12s"), 12000);
  assert.equal(parseRetryDelay("0.5s"), 500);
  assert.equal(parseRetryDelay("soon"), undefined);
});

test("gemini: retries 429 then succeeds, honours key header", async () => {
  let calls = 0; let sawKey = "";
  const f = async (_u: any, init: any) => {
    calls++; sawKey = init.headers["x-goog-api-key"];
    return calls < 3 ? resp(429, { error: { message: "slow down", details: [{ retryDelay: "1s" }] } }) : resp(200, okBody({ a: 1 }));
  };
  const r = await generateJson(base(f));
  assert.deepEqual(r.data, { a: 1 });
  assert.equal(calls, 3);
  assert.equal(sawKey, "k");
});

test("gemini: 429 falls back to the fallback model immediately", async () => {
  const urls: string[] = [];
  const f = async (u: any) => {
    urls.push(String(u));
    return urls.length === 1 ? resp(429, { error: { message: "q" } }) : resp(200, okBody({ ok: true }));
  };
  const r = await generateJson(base(f, { fallbackModel: "m2" }));
  assert.equal(r.model, "m2");
  assert.match(urls[1], /models\/m2:generateContent/);
});

test("gemini: daily-quota 429 is not retried", async () => {
  let calls = 0;
  const f = async () => { calls++; return resp(429, { error: { message: "Quota exceeded ... PerDay" } }); };
  await assert.rejects(generateJson(base(f)), (e: any) => e instanceof GeminiError && e.kind === "quota" && !e.retryable);
  assert.equal(calls, 1);
});

test("gemini: 400 is not retried; 503 is", async () => {
  let calls = 0;
  await assert.rejects(generateJson(base(async () => { calls++; return resp(400, { error: { message: "bad" } }); })));
  assert.equal(calls, 1);
  calls = 0;
  const r = await generateJson(base(async () => { calls++; return calls === 1 ? resp(503, { error: { message: "x" } }) : resp(200, okBody({ z: 1 })); }));
  assert.equal(calls, 2);
  assert.deepEqual(r.data, { z: 1 });
});

test("gemini: timeout aborts and surfaces a timeout error", async () => {
  const f = (_u: any, init: any) => new Promise((_res, rej) => {
    init.signal.addEventListener("abort", () => { const e: any = new Error("aborted"); e.name = "AbortError"; rej(e); });
  });
  await assert.rejects(
    generateJson(base(f, { timeoutMs: 20, deadlineMs: 3000, maxAttempts: 2, sleepImpl: async () => {} })),
    (e: any) => e instanceof GeminiError && e.kind === "timeout",
  );
});

test("gemini: a timeout switches to the fallback model for the retry", async () => {
  const seen: string[] = [];
  let calls = 0;
  const f = (async (url: string, init: any) => {
    seen.push(String(url));
    calls++;
    if (calls === 1) {
      // first model hangs until the per-attempt timer aborts it
      return await new Promise((_res, rej) => {
        init.signal.addEventListener("abort", () => {
          const e = new Error("aborted");
          e.name = "AbortError";
          rej(e);
        });
      });
    }
    return new Response(
      JSON.stringify({ candidates: [{ content: { parts: [{ text: '{"ok":true}' }] } }] }),
      { status: 200 },
    );
  }) as unknown as typeof fetch;
  const r = await generateJson(
    base(f, {
      fallbackModel: "fast-model",
      timeoutMs: 20,
      deadlineMs: 5000,
      maxAttempts: 3,
      sleepImpl: async () => {},
      logImpl: () => {},
    }),
  );
  assert.equal(r.model, "fast-model");
  assert.ok(seen[0].includes("/m1:"));
  assert.ok(seen[1].includes("fast-model"));
});

test("gemini: thinking setting matches the model family", async () => {
  const bodies: any[] = [];
  const f = (async (url: string, init: any) => {
    bodies.push({ url: String(url), cfg: JSON.parse(init.body).generationConfig.thinkingConfig });
    return new Response(
      JSON.stringify({ candidates: [{ content: { parts: [{ text: '{"ok":true}' }] } }] }),
      { status: 200 },
    );
  }) as unknown as typeof fetch;
  const both = { thinkingBudget: 1024, thinkingLevel: "low", logImpl: () => {} };
  await generateJson(base(f, { ...both, model: "gemini-2.5-flash" }));
  await generateJson(base(f, { ...both, model: "gemini-3.8-flash" }));
  await generateJson(base(f, { logImpl: () => {}, model: "gemini-3.5-flash-lite" }));
  assert.deepEqual(bodies[0].cfg, { thinkingBudget: 1024 });   // 2.5 -> budget only
  assert.deepEqual(bodies[1].cfg, { thinkingLevel: "low" });   // 3.x -> level only
  assert.equal(bodies[2].cfg, undefined);                       // nothing set -> model default
});

test("gemini: strips ```json fences and rejects unusable JSON", async () => {
  const fenced = { candidates: [{ content: { parts: [{ text: "```json\n{\"a\":2}\n```" }] } }] };
  const r = await generateJson(base(async () => resp(200, fenced)));
  assert.deepEqual(r.data, { a: 2 });
  const junk = { candidates: [{ content: { parts: [{ text: "not json" }] } }] };
  await assert.rejects(generateJson(base(async () => resp(200, junk), { maxAttempts: 2 })), (e: any) => e.kind === "bad_response");
});

test("gemini: promptFeedback block is non-retryable", async () => {
  let calls = 0;
  await assert.rejects(
    generateJson(base(async () => { calls++; return resp(200, { promptFeedback: { blockReason: "SAFETY" } }); })),
    (e: any) => e.kind === "blocked",
  );
  assert.equal(calls, 1);
});

// --------------------------------------------------------------- validator
const CAT = sanitiseCatalogue([
  { type: "Resistor", pins: ["A", "B"], params: { ohms: 1000 } },
  { type: "DC voltage source", pins: ["+", "-"], params: { volts: 5 } },
  { type: "LED", pins: ["anode", "cathode"], params: { colorIndex: 0 } },
  { type: "NPN BJT", pins: ["C", "B", "E"], params: { BF: 100, isPnp: false } },
  { type: "CCCS", pins: ["a", "b"], params: { gain: 1, controlLabel: "" } },
  { type: "Ground", pins: ["gnd"], params: {}, ground: true },
])!;
const good = () => ({
  format: "voltsim-circuit", version: 1,
  components: [
    { id: "c0", type: "DC voltage source", x: 10, y: 10, rotation: 2, label: "V1", params: { volts: 9 } },
    { id: "c1", type: "Resistor", x: 30, y: 10, rotation: 2, label: "R1", params: { ohms: 330 } },
    { id: "c2", type: "LED", x: 50, y: 10, rotation: 2, label: "LED1", params: {} },
    { id: "c3", type: "Ground", x: 30, y: 30, rotation: 0, label: "GND1", params: {} },
  ],
  wires: [
    { id: "w0", from: { component: "c0", pin: 0 }, to: { component: "c1", pin: 0 } },
    { id: "w1", from: { component: "c1", pin: 1 }, to: { component: "c2", pin: 0 } },
    { id: "w2", from: { component: "c2", pin: 1 }, to: { component: "c3", pin: 0 } },
    { id: "w3", from: { component: "c0", pin: 1 }, to: { component: "c3", pin: 0 } },
  ],
});

// --------------------------------------------------------- electrical checks
const ECAT = sanitiseCatalogue([
  { type: "Resistor", pins: ["A", "B"], params: { ohms: 1000 } },
  { type: "DC voltage source", pins: ["+", "-"], params: { volts: 5 } },
  { type: "LED", pins: ["anode", "cathode"], params: { colorIndex: 0 } },
  { type: "NPN BJT", pins: ["collector", "base", "emitter"], params: { BF: 100 } },
  { type: "Ground", pins: ["gnd"], params: {}, ground: true },
])!;
const wire = (id: string, a: string, ap: number, b: string, bp: number) =>
  ({ id, from: { component: a, pin: ap }, to: { component: b, pin: bp } });

test("electrical: the good LED circuit passes", () => {
  assert.deepEqual(checkElectrical(good(), ECAT), []);
});

test("electrical: LED straight across the supply is caught", () => {
  const c = good();
  c.components.splice(1, 1); // drop R1
  c.wires = [wire("w0", "c0", 0, "c2", 0), wire("w1", "c2", 1, "c3", 0), wire("w2", "c0", 1, "c3", 0)];
  assert.match(checkElectrical(c, ECAT).join("\n"), /LED1 .*no current-limiting resistor/);
});

test("electrical: missing ground, shorted source, open pin", () => {
  const c = good();
  c.components.pop(); // no ground
  c.wires = [wire("w0", "c0", 0, "c1", 0), wire("w1", "c1", 1, "c2", 0), wire("w2", "c0", 0, "c0", 1)];
  const all = checkElectrical(c, ECAT).join("\n");
  assert.match(all, /no Ground/);
  assert.match(all, /LED1 has unconnected pin\(s\) 1/);
});

test("electrical: BJT base on the supply is caught, base resistor passes", () => {
  const comps = [
    { id: "c0", type: "DC voltage source", x: 5, y: 5, rotation: 0, label: "V1", params: { volts: 9 } },
    { id: "c1", type: "Resistor", x: 5, y: 5, rotation: 0, label: "RL", params: {} },
    { id: "c2", type: "NPN BJT", x: 5, y: 5, rotation: 0, label: "Q1", params: {} },
    { id: "c3", type: "Ground", x: 5, y: 5, rotation: 0, label: "GND1", params: {} },
    { id: "c4", type: "Resistor", x: 5, y: 5, rotation: 0, label: "RB", params: {} },
  ];
  const base = [wire("w0", "c0", 0, "c1", 0), wire("w1", "c1", 1, "c2", 0), wire("w2", "c2", 2, "c3", 0), wire("w3", "c0", 1, "c3", 0)];
  const bad = { format: "voltsim-circuit", version: 1, components: comps.slice(0, 4), wires: [...base, wire("w4", "c0", 0, "c2", 1)] };
  assert.match(checkElectrical(bad, ECAT).join("\n"), /Q1's base is wired straight/);
  const ok = { format: "voltsim-circuit", version: 1, components: comps, wires: [...base, wire("w4", "c0", 0, "c4", 0), wire("w5", "c4", 1, "c2", 1)] };
  assert.deepEqual(checkElectrical(ok, ECAT), []);
});

test("prompt: analog prompt carries design rules and worked examples", () => {
  const s = buildSystemPrompt("analog", ECAT);
  assert.match(s, /DESIGN RULES/);
  assert.match(s, /WORKED EXAMPLES/);
  assert.doesNotMatch(buildSystemPrompt("digital", ECAT), /WORKED EXAMPLES/);
});

test("validator: accepts a good circuit with no warnings", () => {
  const r = validateCircuit(good(), CAT, "analog");
  assert.deepEqual(r.errors, []);
  assert.deepEqual(r.warnings, []);
});

test("validator: catches the common AI mistakes", () => {
  const c: any = good();
  c.components[1].type = "Resistance";               // unknown type
  c.components[0].params = { voltage: 9 };           // unknown param key
  c.components[2].params = { colorIndex: "red" };    // wrong kind
  c.wires[2].to.pin = 5;                             // pin out of range (Ground has 1 pin)
  c.wires[1].to = { component: "c9", pin: 0 };       // missing component
  c.wires.push({ id: "w9", from: { component: "c0", pin: 0 }, to: { component: "c0", pin: 0 } });
  const { errors } = validateCircuit(c, CAT, "analog");
  const all = errors.join("\n");
  assert.match(all, /unknown component type "Resistance"/);
  assert.match(all, /unknown parameter "voltage"/);
  assert.match(all, /"colorIndex" must be a finite number/);
  assert.match(all, /has pins 0\.\.0/);
  assert.match(all, /missing component "c9"/);
  assert.match(all, /pin to itself/);
});

test("validator: duplicate ids/labels, bad ids, rotation, position", () => {
  const c: any = good();
  c.components[1].id = "c0"; c.components[2].label = "V1";
  c.components[3].rotation = 7; c.components[3].x = 9999;
  const all = validateCircuit(c, CAT, "analog").errors.join("\n");
  assert.match(all, /Duplicate component id "c0"/);
  assert.match(all, /Duplicate label "V1"/);
  assert.match(all, /rotation must be/);
  assert.match(all, /outside the canvas/);
  const d: any = good(); d.components[0].id = "source";
  assert.match(validateCircuit(d, CAT, "analog").errors.join("\n"), /"id" must look like/);
});

test("validator: warnings for no ground / floating pins; wrong simulator tag", () => {
  const c: any = good();
  c.components = c.components.filter((x: any) => x.type !== "Ground");
  c.wires = c.wires.filter((w: any) => w.to.component !== "c3");
  let r = validateCircuit(c, CAT, "analog");
  assert.deepEqual(r.errors, []);
  assert.ok(r.warnings.some((w) => /no Ground/.test(w)));
  assert.ok(r.warnings.some((w) => /unconnected pin/.test(w)));
  r = validateCircuit(good(), CAT, "digital");
  assert.ok(r.errors.some((e) => /"simulator": "digital"/.test(e)));
});

test("validator: controlLabel must reference another component", () => {
  const c: any = good();
  c.components.push({ id: "c4", type: "CCCS", x: 70, y: 10, rotation: 2, label: "F1", params: { controlLabel: "V1" } });
  assert.deepEqual(validateCircuit(c, CAT, "analog").errors, []);
  c.components[4].params.controlLabel = "NOPE";
  assert.match(validateCircuit(c, CAT, "analog").errors.join(), /controlLabel/);
});

test("validator: non-objects / missing lists don't throw", () => {
  for (const bad of [null, 5, "x", [], { format: "voltsim-circuit", version: 1 }]) {
    const r = validateCircuit(bad as any, CAT, "analog");
    assert.ok(r.errors.length > 0);
  }
});

test("catalogue notes reach the prompt", () => {
  const c = sanitiseCatalogue([{ type: "555 timer", pins: ["a", "b"], params: {}, note: "static model" }])!;
  assert.match(buildSystemPrompt("analog", c), /NOTE: static model/);
});

test("sanitiseCatalogue(): rejects malformed input", () => {
  assert.equal(sanitiseCatalogue([]), null);
  assert.equal(sanitiseCatalogue([{ type: 1, pins: ["a"] }]), null);
  assert.equal(sanitiseCatalogue([{ type: "R", pins: [] }]), null);
  assert.equal(sanitiseCatalogue("x"), null);
});

// ----------------------------------------------------------------- assistant
test("sanitiseMessages(): must end with a user turn; clips and trims", () => {
  assert.equal(sanitiseMessages([]), null);
  assert.equal(sanitiseMessages([{ role: "assistant", text: "hi" }]), null);
  assert.equal(sanitiseMessages([{ role: "user", text: "a" }, { role: "assistant", text: "b" }]), null);
  const t = sanitiseMessages([{ role: "assistant", text: "x" }, { role: "user", text: "q".repeat(9000) }])!;
  assert.equal(t.length, 1);
  assert.equal(t[0].text.length, 4000);
});

test("normaliseReply(): validates action enum", () => {
  assert.equal(normaliseReply({ reply: "x", action: "explode", circuit_json: "", warnings: [], assumptions: [] }), null);
  const r = normaliseReply({ reply: "x", action: "none", circuit_json: "", warnings: ["a", 3, " "], assumptions: [] })!;
  assert.deepEqual(r.warnings, ["a"]);
});

test("normaliseReply(): description is trimmed and capped, default empty", () => {
  const base = { reply: "x", action: "none", circuit_json: "", warnings: [], assumptions: [] };
  assert.equal(normaliseReply(base)!.description, "");
  assert.equal(normaliseReply({ ...base, description: "  hi  " })!.description, "hi");
  assert.equal(normaliseReply({ ...base, description: "d".repeat(900) })!.description.length, 400);
});

test("analog prompt teaches engine behaviour and the Wien bridge example", () => {
  const a = buildSystemPrompt("analog", CAT);
  assert.match(a, /HOW VOLTSIM BEHAVES/);
  assert.match(a, /Wien bridge oscillator/);
  assert.match(a, /offsetVoltage=0\.00001/);
  assert.doesNotMatch(buildSystemPrompt("digital", CAT), /Wien bridge/);
});

test("system prompt embeds catalogue + simulator-specific rules", () => {
  const a = buildSystemPrompt("analog", CAT);
  assert.match(a, /"Resistor" \| pins: 0=A, 1=B \| params: ohms=1000/);
  assert.match(a, /Ground component/);
  const d = buildSystemPrompt("digital", CAT);
  assert.match(d, /"simulator": "digital"/);
});

// --------------------------------------------------------------------- quota
test("quota buckets", () => {
  const t = new Date("2026-11-28T14:06:12.000Z");
  assert.equal(bucketKey("day", t), "2026-11-28");
  assert.equal(bucketKey("minute", t), "2026-11-28T14:06");
  assert.equal(secondsUntilReset("minute", t), 48);
  assert.equal(secondsUntilReset("day", t), 9 * 3600 + 53 * 60 + 48);
});

// ---------------------------------------------------------- chat history
test("isUuid(): accepts uuids only", () => {
  assert.equal(isUuid("3f2b8c1e-5d4a-4c7e-9b1a-0a1b2c3d4e5f"), true);
  assert.equal(isUuid("not-a-uuid"), false);
  assert.equal(isUuid(null), false);
});

test("titleFromPrompt(): short, single-line, word-boundary clip", () => {
  assert.equal(titleFromPrompt("  Build   an LED\ncircuit ", false), "Build an LED circuit");
  const t = titleFromPrompt("Explain how a common-emitter amplifier biases the transistor properly", false);
  assert.ok(t.length <= 49 && t.endsWith("…"));
  assert.equal(titleFromPrompt("", true), "Image to circuit");
  assert.equal(titleFromPrompt("   ", false), "New chat");
});

// Minimal stand-in for the supabase query builder used by loadHistory().
const fakeAdmin = (rows: any[]) => ({
  from: () => {
    const q: any = {
      select: () => q,
      eq: () => q,
      order: () => q,
      limit: (n: number) => Promise.resolve({ data: rows.slice(0, n), error: null }),
    };
    return q;
  },
});

test("loadHistory(): oldest-first, text only, alternating, ends on a model turn", async () => {
  // Newest first, as the query returns them.
  const rows = [
    { role: "user", content: "dangling question", tool_actions: null },
    { role: "model", content: "done", tool_actions: { action: "replace_circuit", circuit: { big: "x".repeat(5000) } } },
    { role: "user", content: "build an LED circuit", tool_actions: { images: 1, intent: "image_to_circuit" } },
    { role: "model", content: "orphan model turn", tool_actions: null },
  ];
  const h = await loadHistory(fakeAdmin(rows) as any, "s");
  assert.equal(h.length, 2);
  assert.equal(h[0].role, "user");
  assert.equal(h[1].role, "model");
  const all = JSON.stringify(h);
  assert.ok(!all.includes("xxxxx"), "old circuit JSON must not be replayed");
  assert.match(all, /replace_circuit/);
  assert.match(all, /attached 1 image/);
});

test("loadHistory(): never asks for more than HISTORY_LIMIT rows", async () => {
  const rows = Array.from({ length: 20 }, (_, i) => ({
    role: i % 2 ? "user" : "model", content: String(i), tool_actions: null,
  }));
  const h = await loadHistory(fakeAdmin(rows) as any, "s");
  assert.ok(h.length <= HISTORY_LIMIT);
});
