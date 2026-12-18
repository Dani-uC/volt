// Live progress for slow requests. When the caller asks for
// "Accept: text/event-stream", the answer is a stream of events:
//   {"type":"ping"}                      keeps the connection alive
//   {"type":"step","step":"checking"}    what the server is doing
//   {"type":"thought","text":"..."}      the model's thinking summary
//   {"type":"done","status":200,"body":{...}}  the normal JSON answer
// Other callers (older app versions) get the plain JSON answer as before.

import { corsHeaders } from "./cors.ts";

export type ProgressEvent =
  | { type: "ping" }
  | { type: "step"; step: string; detail?: string }
  | { type: "thought"; text: string };

export type Emit = (event: ProgressEvent) => void;

export function withProgress(
  handle: (req: Request, emit?: Emit) => Promise<Response>,
  heartbeatMs = 10_000,
): (req: Request) => Promise<Response> | Response {
  return (req) => {
    const wanted = req.method === "POST" &&
      (req.headers.get("accept") ?? "").includes("text/event-stream");
    if (!wanted) return handle(req);

    const encoder = new TextEncoder();
    let open = true;
    let timer: ReturnType<typeof setInterval> | undefined;
    const stop = () => {
      open = false;
      clearInterval(timer);
    };

    const stream = new ReadableStream<Uint8Array>({
      start(controller) {
        const send = (event: unknown) => {
          if (!open) return;
          try {
            controller.enqueue(encoder.encode(`data: ${JSON.stringify(event)}\n\n`));
          } catch (_) {
            stop(); // the app went away
          }
        };
        send({ type: "ping" });
        timer = setInterval(() => send({ type: "ping" }), heartbeatMs);

        const work = (async () => {
          try {
            const res = await handle(req, send);
            send({ type: "done", status: res.status, body: await res.json().catch(() => null) });
          } catch (e) {
            console.error("request failed:", e instanceof Error ? e.message : e);
            send({
              type: "done",
              status: 500,
              body: { code: "ai_error", error: "The AI had a problem. Please try again." },
            });
          } finally {
            if (open) {
              stop();
              try {
                controller.close();
              } catch (_) { /* already closed */ }
            }
          }
        })();
        // Finish saving and accounting even if the app disconnects.
        // deno-lint-ignore no-explicit-any
        (globalThis as any).EdgeRuntime?.waitUntil(work);
      },
      cancel: stop,
    });

    return new Response(stream, {
      headers: { ...corsHeaders, "Content-Type": "text/event-stream", "Cache-Control": "no-cache" },
    });
  };
}
