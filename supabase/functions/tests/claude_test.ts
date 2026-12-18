import { test } from "node:test";
import assert from "node:assert/strict";
import { generateJson } from "../_shared/gemini.ts";
import { estimateCost, thinkingBoth } from "../_shared/ai_models.ts";
import { verdictSchema } from "../_shared/moderation_policy.ts";

const reply = (over = {}) => ({
  content: [{ type: "thinking", thinking: "" }, { type: "text", text: JSON.stringify({ tier: "CORE_TECHNICAL", is_allowed: true, confidence: "High", topic_area: "x", reason: "y" }) }],
  stop_reason: "end_turn", usage: { input_tokens: 1000, output_tokens: 500 }, ...over,
});
const call = async (res: unknown, effort: "off" | "low", status = 200) => {
  const seen: any[] = [];
  const out = await generateJson({
    apiKey: "", anthropicApiKey: "k", model: "claude-haiku-5-5", system: "s", schema: verdictSchema, maxOutputTokens: 512, maxAttempts: 1,
    contents: [{ role: "model", parts: [{ text: "old" }] }, { role: "user", parts: [{ inlineData: { mimeType: "image/png", data: "AA" } }, { text: "hi" }] }],
    ...thinkingBoth("claude-haiku-5-5", effort),
    fetchImpl: (async (url: string, init: any) => { seen.push([url, init.headers, JSON.parse(init.body)]); return new Response(JSON.stringify(res), { status }); }) as any,
    logImpl: () => {},
  });
  return { out, seen: seen[0] };
};

test("request and response are translated", async () => {
  const { out, seen: [url, headers, body] } = await call(reply(), "low");
  assert.equal(url, "https://api.anthropic.com/v1/messages");
  assert.equal(headers["x-api-key"], "k");
  assert.equal(body.messages.length, 1);
  assert.equal(body.messages[0].content[0].type, "image");
  assert.equal(body.output_config.effort, "low");
  assert.equal(body.output_config.format.schema.additionalProperties, false);
  assert.equal(body.output_config.format.schema.type, "object");
  assert.equal(body.max_tokens, 2048);
  assert.ok(!("temperature" in body) && !("thinking" in body));
  assert.equal((out.data as any).confidence, "high");
  assert.equal((out.data as any).tier, "core_technical");
  assert.equal(estimateCost(out.ledger[0]), 0.00035);
});
test("thinking off", async () => {
  const { seen: [, , body] } = await call(reply(), "off");
  assert.deepEqual(body.thinking, { type: "disabled" });
  assert.equal(body.max_tokens, 512);
});
test("refusal is blocked, cut-off is truncated", async () => {
  await assert.rejects(call(reply({ stop_reason: "refusal", content: [] }), "low"), (e: any) => e.kind === "blocked");
  await assert.rejects(call(reply({ stop_reason: "max_tokens", content: [] }), "low"), (e: any) => e.kind === "truncated");
});
