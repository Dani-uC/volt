import { test } from "node:test";
import assert from "node:assert/strict";
import { generateJson } from "../_shared/gemini.ts";
import { withProgress } from "../_shared/progress.ts";

const sse = (events: unknown[], { delayMs = 0, chunk = 7 } = {}) => {
  const bytes = new TextEncoder().encode(
    events.map((e) => `data: ${JSON.stringify(e)}\r\n\r\n`).join(""),
  );
  const step = Math.ceil(bytes.length / chunk);
  let at = 0;
  return (signal?: AbortSignal) =>
    new Response(
      new ReadableStream({
        async pull(c) {
          await new Promise((r) => setTimeout(r, delayMs));
          if (signal?.aborted) return c.error(new DOMException("aborted", "AbortError"));
          if (at >= bytes.length) return c.close();
          c.enqueue(bytes.slice(at, at += step));
        },
      }),
    );
};

const part = (p: unknown, finishReason?: string) => ({
  candidates: [{ content: { parts: [p] }, finishReason }],
  usageMetadata: { promptTokenCount: 10, candidatesTokenCount: 5 },
});

async function run(model: string, make: (s?: AbortSignal) => Response, extra = {}) {
  const seen: string[] = [];
  let sent: any, url = "";
  const result = await generateJson({
    apiKey: "k",
    anthropicApiKey: "k",
    model,
    system: "s",
    contents: [{ role: "user", parts: [{ text: "hi" }] }],
    thinkingLevel: "medium",
    logImpl: () => {},
    onProgress: (p) => seen.push(p.type === "thought" ? p.text : p.type),
    fetchImpl: (async (u: string, init: any) => {
      url = u;
      sent = JSON.parse(init.body);
      return make(init.signal);
    }) as any,
    ...extra,
  });
  return { result, seen, sent, url };
}

test("Gemini stream: thoughts are reported and kept out of the answer", async () => {
  const { result, seen, sent, url } = await run(
    "gemini-3.8-flash",
    sse([
      part({ text: "Choosing a zener é", thought: true }),
      part({ text: '{"a":' }),
      part({ text: "1}" }, "STOP"),
    ]),
  );
  assert.deepEqual(result.data, { a: 1 });
  assert.deepEqual(seen, ["Choosing a zener é", "writing"]);
  assert.match(url, /:streamGenerateContent\?alt=sse$/);
  assert.equal(sent.generationConfig.thinkingConfig.includeThoughts, true);
  assert.equal(result.ledger[0].outputTokens, 5);
});

test("Claude stream: summarized thinking, answer and usage", async () => {
  const { result, seen, sent } = await run(
    "claude-haiku-5-5",
    sse([
      { type: "message_start", message: { usage: { input_tokens: 12, output_tokens: 1 } } },
      { type: "content_block_delta", delta: { type: "thinking_delta", thinking: "Hmm" } },
      { type: "content_block_delta", delta: { type: "text_delta", text: '{"a":2}' } },
      { type: "message_delta", delta: { stop_reason: "end_turn" }, usage: { output_tokens: 9 } },
    ]),
  );
  assert.deepEqual(result.data, { a: 2 });
  assert.deepEqual(seen, ["Hmm", "writing"]);
  assert.equal(sent.stream, true);
  assert.equal(sent.thinking.display, "summarized");
  assert.equal(result.ledger[0].promptTokens, 12);
  assert.equal(result.ledger[0].outputTokens, 9);
});

test("a long answer that keeps arriving is not cut off", async () => {
  const events = [
    ...Array.from({ length: 6 }, () => part({ text: "t", thought: true })),
    part({ text: "{}" }, "STOP"),
  ];
  // About 200 ms in total, against a 100 ms attempt limit. The first piece may
  // take up to 90 s, after that only silence counts.
  const { result } = await run("gemini-3.8-flash", sse(events, { delayMs: 25 }), {
    timeoutMs: 100,
    deadlineMs: 10_000,
    maxAttempts: 1,
  });
  assert.deepEqual(result.data, {});
});

test("a cut-off stream is retried", async () => {
  let calls = 0;
  const bad = sse([part({ text: "x", thought: true })]);
  const good = sse([part({ text: "{}" }, "STOP")]);
  const { seen } = await run("gemini-3.8-flash", (s) => (calls++ ? good(s) : bad(s)), {
    sleepImpl: async () => {},
  });
  assert.equal(calls, 2);
  assert.ok(seen.includes("retry"));
});

test("progress stream wraps the normal answer; old apps get JSON", async () => {
  const handle = withProgress(async (_req, emit) => {
    emit?.({ type: "step", step: "thinking" });
    return new Response(JSON.stringify({ code: "month_limit" }), { status: 429 });
  });
  const res = await handle(
    new Request("http://x", { method: "POST", headers: { accept: "text/event-stream" } }),
  );
  assert.equal(res.headers.get("content-type"), "text/event-stream");
  const events = (await res.text()).trim().split("\n\n").map((l) => JSON.parse(l.slice(6)));
  assert.deepEqual(events.map((e) => e.type), ["ping", "step", "done"]);
  assert.equal(events[2].status, 429);
  assert.equal(events[2].body.code, "month_limit");

  const plain = await handle(new Request("http://x", { method: "POST" }));
  assert.equal(plain.status, 429);
});
