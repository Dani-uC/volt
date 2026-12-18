// Reads a streamed model answer (Gemini or Claude server-sent events) and
// rebuilds the same response shape as a normal call, reporting the thinking
// summary as it arrives.

export type ModelProgress =
  | { type: "thought"; text: string }
  | { type: "writing" }
  | { type: "retry" };

/** Calls [onData] with the JSON of every "data:" line. */
async function readSse(
  body: ReadableStream<Uint8Array>,
  onData: (data: unknown) => void,
  onBytes: () => void,
): Promise<void> {
  const reader = body.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  const line = (l: string) => {
    if (!l.startsWith("data:")) return;
    const text = l.slice(5).trim();
    if (!text || text === "[DONE]") return;
    let data: unknown;
    try {
      data = JSON.parse(text);
    } catch (_) {
      return;
    }
    onData(data);
  };
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    onBytes();
    buffer += decoder.decode(value, { stream: true });
    const lines = buffer.split(/\r?\n/);
    buffer = lines.pop() ?? "";
    lines.forEach(line);
  }
  line(buffer + decoder.decode());
}

/** An error the provider reported in the middle of a stream. */
export class StreamError extends Error {}

export async function readGeminiStream(
  body: ReadableStream<Uint8Array>,
  onProgress: (p: ModelProgress) => void,
  onBytes: () => void,
  // deno-lint-ignore no-explicit-any
): Promise<any> {
  let text = "";
  let finishReason: string | undefined;
  // deno-lint-ignore no-explicit-any
  let usageMetadata: any, promptFeedback: any;
  // deno-lint-ignore no-explicit-any
  await readSse(body, (d: any) => {
    if (d.error) throw new StreamError(d.error.message ?? "stream error");
    if (d.usageMetadata) usageMetadata = d.usageMetadata;
    if (d.promptFeedback) promptFeedback = d.promptFeedback;
    const c = d.candidates?.[0];
    if (c?.finishReason) finishReason = c.finishReason;
    for (const p of c?.content?.parts ?? []) {
      if (typeof p.text !== "string" || !p.text) continue;
      if (p.thought) onProgress({ type: "thought", text: p.text });
      else {
        if (!text) onProgress({ type: "writing" });
        text += p.text;
      }
    }
  }, onBytes);
  if (!finishReason && !promptFeedback) throw new StreamError("the answer was cut off");
  return {
    candidates: [{ content: { parts: [{ text }] }, finishReason }],
    usageMetadata,
    promptFeedback,
  };
}

/** Returns a normal Messages API response, ready for fromClaude(). */
export async function readClaudeStream(
  body: ReadableStream<Uint8Array>,
  onProgress: (p: ModelProgress) => void,
  onBytes: () => void,
  // deno-lint-ignore no-explicit-any
): Promise<any> {
  let text = "";
  let stopReason: string | undefined;
  // deno-lint-ignore no-explicit-any
  let usage: any = {};
  // deno-lint-ignore no-explicit-any
  await readSse(body, (d: any) => {
    if (d.type === "error") throw new StreamError(d.error?.message ?? "stream error");
    if (d.type === "message_start") usage = { ...d.message?.usage };
    if (d.type === "content_block_delta") {
      if (d.delta?.type === "thinking_delta" && d.delta.thinking) {
        onProgress({ type: "thought", text: d.delta.thinking });
      }
      if (d.delta?.type === "text_delta" && d.delta.text) {
        if (!text) onProgress({ type: "writing" });
        text += d.delta.text;
      }
    }
    if (d.type === "message_delta") {
      stopReason = d.delta?.stop_reason ?? stopReason;
      usage = { ...usage, ...d.usage };
    }
  }, onBytes);
  if (!stopReason) throw new StreamError("the answer was cut off");
  return { content: [{ type: "text", text }], stop_reason: stopReason, usage };
}
