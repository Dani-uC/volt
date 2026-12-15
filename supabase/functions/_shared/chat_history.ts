// Persistent VoltSim chat history (tables created by
// supabase/voltsim_chat_history.sql). Everything here runs with the SERVICE
// ROLE, which bypasses RLS, so every query is scoped to the caller's user id
// explicitly.

import type { Admin } from "./auth.ts";
import type { GeminiContent } from "./gemini.ts";

/** How many stored messages are replayed to Gemini as conversation history. */
export const HISTORY_LIMIT = 8;
const HISTORY_TEXT_MAX = 4000;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === "string" && UUID_RE.test(v);

/** Short session title from the first prompt. */
export function titleFromPrompt(text: string, hadImage: boolean): string {
  const t = text.replace(/\s+/g, " ").trim();
  if (!t) return hadImage ? "Image to circuit" : "New chat";
  if (t.length <= 48) return t;
  const cut = t.slice(0, 48);
  const space = cut.lastIndexOf(" ");
  return (space > 24 ? cut.slice(0, space) : cut).replace(/[.,;:!?\-–—]+$/, "") + "…";
}

/** True when [sessionId] exists and belongs to [userId]. */
export async function ownsSession(admin: Admin, userId: string, sessionId: string): Promise<boolean> {
  const { data, error } = await admin
    .from("voltsim_chat_sessions")
    .select("id")
    .eq("id", sessionId)
    .eq("user_id", userId)
    .maybeSingle();
  return !error && !!data;
}

/** [circuitId] if it is one of the user's saved circuits, otherwise null. */
export async function ownedCircuitId(
  admin: Admin,
  userId: string,
  circuitId: unknown,
): Promise<string | null> {
  if (!isUuid(circuitId)) return null;
  const { data, error } = await admin
    .from("circuits")
    .select("id")
    .eq("id", circuitId)
    .eq("user_id", userId)
    .maybeSingle();
  return !error && data ? circuitId : null;
}

/**
 * The last [HISTORY_LIMIT] messages of a session as Gemini `contents`, oldest
 * first. Only TEXT is replayed: old circuit snapshots and images are never
 * re-sent (the latest turn carries the current circuit instead). A short
 * bracketed note tells the model that an earlier turn proposed an edit or had
 * a picture, without repeating the payload.
 */
export async function loadHistory(
  admin: Admin,
  sessionId: string,
  limit: number = HISTORY_LIMIT,
): Promise<GeminiContent[]> {
  const { data, error } = await admin
    .from("voltsim_chat_messages")
    .select("role, content, tool_actions")
    .eq("session_id", sessionId)
    .order("created_at", { ascending: false })
    .limit(Math.max(2, Math.min(limit, HISTORY_LIMIT)));
  if (error || !Array.isArray(data)) {
    if (error) console.error("voltsim-assistant history read failed:", error.message);
    return [];
  }

  const out: GeminiContent[] = [];
  for (const row of [...data].reverse()) {
    const role = row.role === "model" ? "model" : "user";
    let text = String(row.content ?? "").slice(0, HISTORY_TEXT_MAX);
    const ta = row.tool_actions as Record<string, unknown> | null;
    if (role === "model" && ta && (ta.action === "replace_circuit" || ta.action === "modify_circuit")) {
      text += `\n[You proposed a circuit change in this turn (action: ${ta.action}).]`;
    }
    if (role === "user" && ta && typeof ta.images === "number" && ta.images > 0) {
      text += `\n[The user attached ${ta.images} image(s) in this turn.]`;
    }
    const prev = out[out.length - 1];
    if (prev && prev.role === role) out.pop(); // keep strictly alternating
    out.push({ role, parts: [{ text }] });
  }
  // Gemini wants the conversation to start with a user turn, and the new
  // user turn will follow the history, so it must end with a model turn.
  while (out.length && out[0].role !== "user") out.shift();
  while (out.length && out[out.length - 1].role !== "model") out.pop();
  return out;
}

export interface PersistInput {
  userId: string;
  /** Existing session, or null to create one. */
  sessionId: string | null;
  circuitId: string | null;
  title: string;
  userText: string;
  /** Number of images attached this turn (the images are NOT stored). */
  imageCount: number;
  intent: string;
  startedAtMs: number;
  modelText: string;
  // deno-lint-ignore no-explicit-any
  modelToolActions: any | null;
}

/**
 * Saves the user message and the model answer. Creates the session first when
 * [PersistInput.sessionId] is null. Never throws: on failure the caller still
 * returns the answer (with `persisted: false`).
 */
export async function persistTurn(
  admin: Admin,
  p: PersistInput,
): Promise<{ sessionId: string | null; persisted: boolean }> {
  let sessionId = p.sessionId;
  let created = false;
  try {
    if (!sessionId) {
      const { data, error } = await admin
        .from("voltsim_chat_sessions")
        .insert({ user_id: p.userId, circuit_id: p.circuitId, title: p.title })
        .select("id")
        .single();
      if (error || !data) throw new Error(error?.message ?? "no session row");
      sessionId = data.id as string;
      created = true;
    }

    const userAt = new Date(p.startedAtMs).toISOString();
    const modelAt = new Date(Math.max(Date.now(), p.startedAtMs + 1)).toISOString();
    const { error } = await admin.from("voltsim_chat_messages").insert([
      {
        session_id: sessionId,
        user_id: p.userId,
        role: "user",
        content: p.userText,
        tool_actions: p.imageCount > 0 ? { images: p.imageCount, intent: p.intent } : null,
        created_at: userAt,
      },
      {
        session_id: sessionId,
        user_id: p.userId,
        role: "model",
        content: p.modelText,
        tool_actions: p.modelToolActions,
        created_at: modelAt,
      },
    ]);
    if (error) {
      if (created) await admin.from("voltsim_chat_sessions").delete().eq("id", sessionId);
      throw new Error(error.message);
    }
    return { sessionId, persisted: true };
  } catch (e) {
    console.error("voltsim-assistant persist failed:", e instanceof Error ? e.message : e);
    return { sessionId: created ? null : sessionId, persisted: false };
  }
}
