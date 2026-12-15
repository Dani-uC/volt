// Usage tracking, spending guard and duplicate-request protection shared by
// the Gemini Edge Functions. Tables / functions: supabase/volt_ai_cost_control.sql.
//
// Every database call here FAILS OPEN (a logging problem must never take the
// assistant down) except the budget check's own answer when the database says
// the budget is spent.

import type { Admin } from "./auth.ts";
import type { GeminiError, UsageEntry } from "./gemini.ts";
import { estimateCost, loadPrices } from "./ai_models.ts";
import type { ModelConfig, PriceTable } from "./ai_models.ts";

/** Collects every billed Gemini response of one user request. */
export class UsageTracker {
  entries: UsageEntry[] = [];
  private prices: PriceTable;

  constructor(prices: PriceTable = loadPrices()) {
    this.prices = prices;
  }

  add(ledger: UsageEntry[] | undefined) {
    if (ledger) this.entries.push(...ledger);
  }

  /** Records the billed responses of a failed call (kept for cost accounting). */
  addError(e: unknown) {
    this.add((e as GeminiError | undefined)?.ledger);
  }

  get calls() {
    return this.entries.length;
  }
  get inputTokens() {
    return this.entries.reduce((a, e) => a + e.promptTokens, 0);
  }
  get outputTokens() {
    return this.entries.reduce((a, e) => a + e.outputTokens, 0);
  }
  get thinkingTokens() {
    return this.entries.reduce((a, e) => a + e.thinkingTokens, 0);
  }
  get cachedTokens() {
    return this.entries.reduce((a, e) => a + e.cachedTokens, 0);
  }
  /** Tokens and cost per model, for the per-model usage table. */
  byModel(cfg?: ModelConfig, at = new Date()) {
    const rows = new Map<string, {
      model: string; tier: string; calls: number; input: number; output: number;
      thinking: number; cached: number; cost: number;
    }>();
    for (const e of this.entries) {
      const tier = !cfg ? "other" : e.model === cfg.models.lite
        ? "lite"
        : e.model === cfg.models.standard
        ? "standard"
        : e.model === cfg.models.pro
        ? "pro"
        : "other";
      const r = rows.get(e.model) ??
        { model: e.model, tier, calls: 0, input: 0, output: 0, thinking: 0, cached: 0, cost: 0 };
      r.calls += 1;
      r.input += e.promptTokens;
      r.output += e.outputTokens;
      r.thinking += e.thinkingTokens;
      r.cached += e.cachedTokens;
      r.cost += estimateCost(e, this.prices, at);
      rows.set(e.model, r);
    }
    return [...rows.values()].map((r) => ({ ...r, cost: Math.round(r.cost * 1e6) / 1e6 }));
  }

  get costUsd() {
    const total = this.entries.reduce((a, e) => a + estimateCost(e, this.prices), 0);
    return Math.round(total * 1e6) / 1e6;
  }
}

export interface RecordInput {
  userId: string;
  feature: "assistant" | "moderation";
  tier: string;
  complexity: string;
  model: string;
  tracker: UsageTracker;
  success: boolean;
  errorKind?: string | null;
  escalated: boolean;
  escalationReason?: string | null;
  latencyMs: number;
  /** Model that finally answered differs from the one routing asked for. */
  fellBack?: boolean;
  requestedModel?: string | null;
  /** Reservation taken before the call; the SQL deletes it in the same transaction. */
  holdId?: string | null;
  /** Model configuration, used to label each model's tier in the per-model rows. */
  cfg?: ModelConfig;
}

/** Writes the usage row + daily rollup. Never throws. */
export async function recordUsage(admin: Admin, r: RecordInput): Promise<void> {
  try {
    const { error } = await admin.rpc("volt_ai_record", {
      p_user: r.userId,
      p_feature: r.feature,
      p_tier: r.tier,
      p_complexity: r.complexity,
      p_model: r.model,
      p_input: r.tracker.inputTokens,
      p_output: r.tracker.outputTokens,
      p_thinking: r.tracker.thinkingTokens,
      p_cached: r.tracker.cachedTokens,
      p_cost: r.tracker.costUsd,
      p_calls: r.tracker.calls,
      p_success: r.success,
      p_error: r.errorKind ?? null,
      p_escalated: r.escalated,
      p_reason: r.escalationReason ?? null,
      p_latency: Math.round(r.latencyMs),
      p_fell_back: r.fellBack ?? false,
      p_requested: r.requestedModel ?? null,
      p_hold: r.holdId ?? null,
      p_models: r.tracker.byModel(r.cfg),
    });
    if (error) console.error("ai usage log failed:", error.message);
  } catch (e) {
    console.error("ai usage log failed:", e instanceof Error ? e.message : e);
  }
}

// ----------------------------------------------------------- reservations
//
// FAIL CLOSED: if the spending-control database is unreachable, errors, has no
// budget row or returns something unexpected, NO billable Gemini call is made.
// (The only way to run without limits is the owner switching `enabled` off in
// volt_ai_budget on purpose.)

export type DenyScope = "day" | "month" | "user" | "config" | "hold" | "unavailable";

export type Reservation =
  | { ok: true; holdId: string | null }
  | { ok: false; scope: DenyScope };

/** Thrown when a further Gemini call is not covered by the budget. */
export class BudgetDenied extends Error {
  scope: DenyScope;
  constructor(scope: DenyScope) {
    super(`ai budget denied: ${scope}`);
    this.name = "BudgetDenied";
    this.scope = scope;
  }
}

const SCOPES: DenyScope[] = ["day", "month", "user", "config", "hold", "unavailable"];
const asScope = (v: unknown): DenyScope => SCOPES.includes(v as DenyScope) ? v as DenyScope : "unavailable";

// deno-lint-ignore no-explicit-any
function firstRow(data: any) {
  return Array.isArray(data) ? data[0] : data;
}

/** Atomically reserves [estimate] USD (SQL advisory lock). Fails closed. */
export async function reserveBudget(
  admin: Admin,
  userId: string,
  feature: "assistant" | "moderation",
  estimate: number,
): Promise<Reservation> {
  try {
    const { data, error } = await admin.rpc("volt_ai_reserve", {
      p_user: userId,
      p_feature: feature,
      p_estimate: estimate,
    });
    if (error) return { ok: false, scope: "unavailable" };
    const row = firstRow(data);
    if (!row || typeof row.ok !== "boolean") return { ok: false, scope: "unavailable" };
    if (!row.ok) return { ok: false, scope: asScope(row.scope ?? "day") };
    const hold = row.hold_id ?? null;
    if (hold !== null && typeof hold !== "string") return { ok: false, scope: "unavailable" };
    return { ok: true, holdId: hold };
  } catch (_) {
    return { ok: false, scope: "unavailable" };
  }
}

/** Raises an existing hold to [total] USD (never lowers it). Fails closed. */
export async function topupBudget(
  admin: Admin,
  holdId: string,
  total: number,
): Promise<{ ok: true } | { ok: false; scope: DenyScope }> {
  try {
    const { data, error } = await admin.rpc("volt_ai_topup", { p_hold: holdId, p_total: total });
    if (error) return { ok: false, scope: "unavailable" };
    const row = firstRow(data);
    if (!row || typeof row.ok !== "boolean") return { ok: false, scope: "unavailable" };
    return row.ok ? { ok: true } : { ok: false, scope: asScope(row.scope ?? "day") };
  } catch (_) {
    return { ok: false, scope: "unavailable" };
  }
}

/**
 * Follows one request's reservation. `ensure(total)` is called before EVERY
 * Gemini call with (cost billed so far + the worst case of the call about to
 * run); if that exceeds what is held, the hold is topped up atomically or the
 * call is refused with BudgetDenied. So the reservation tracks the real route,
 * retries, repairs and escalations instead of one fixed guess.
 */
export class BudgetGuard {
  held: number;
  holdId: string | null;
  private admin: Admin;
  constructor(admin: Admin, holdId: string | null, initial: number) {
    this.admin = admin;
    this.holdId = holdId;
    this.held = initial;
  }

  /** Opens the reservation with the first call's worst case; denied -> reason. */
  static async open(
    admin: Admin,
    userId: string,
    feature: "assistant" | "moderation",
    firstBoundUsd: number,
  ): Promise<{ ok: true; guard: BudgetGuard } | { ok: false; scope: DenyScope }> {
    const r = await reserveBudget(admin, userId, feature, firstBoundUsd);
    if (!r.ok) return r;
    return { ok: true, guard: new BudgetGuard(admin, r.holdId, firstBoundUsd) };
  }

  async ensure(totalUsd: number): Promise<void> {
    if (this.holdId === null) return; // owner disabled the limits on purpose
    if (totalUsd <= this.held) return;
    const r = await topupBudget(this.admin, this.holdId, totalUsd);
    if (!r.ok) throw new BudgetDenied(r.scope);
    this.held = totalUsd;
  }
}

/** Frees a reservation without recording spend (use when no Gemini call was made). */
export async function releaseHold(admin: Admin, holdId: string | null | undefined): Promise<void> {
  if (!holdId) return;
  try {
    await admin.rpc("volt_ai_release", { p_hold: holdId });
  } catch (_) { /* stale holds expire after 10 minutes in SQL */ }
}

export interface BudgetStatus {
  enabled: boolean;
  daySpent: number;
  monthSpent: number;
  dailyLimit: number;
  monthlyLimit: number;
  warnRatio: number;
  userDaySpent: number;
  perUserDaily: number;
}

export type BudgetVerdict =
  | { ok: true; status: BudgetStatus | null }
  | { ok: false; scope: "day" | "month" | "user"; status: BudgetStatus };

// deno-lint-ignore no-explicit-any
export function parseBudgetRow(row: any): BudgetStatus | null {
  if (!row) return null;
  const n = (v: unknown) => Number(v ?? 0);
  return {
    enabled: row.enabled !== false,
    daySpent: n(row.day_spent),
    monthSpent: n(row.month_spent),
    dailyLimit: n(row.daily_limit),
    monthlyLimit: n(row.monthly_limit),
    warnRatio: n(row.warn_ratio) || 0.8,
    userDaySpent: n(row.user_day_spent),
    perUserDaily: n(row.per_user_daily_usd),
  };
}

/** Pure decision used by [checkBudget] (unit-tested). */
export function judgeBudget(s: BudgetStatus): BudgetVerdict {
  if (!s.enabled) return { ok: true, status: s };
  if (s.dailyLimit > 0 && s.daySpent >= s.dailyLimit) return { ok: false, scope: "day", status: s };
  if (s.monthlyLimit > 0 && s.monthSpent >= s.monthlyLimit) {
    return { ok: false, scope: "month", status: s };
  }
  if (s.perUserDaily > 0 && s.userDaySpent >= s.perUserDaily) {
    return { ok: false, scope: "user", status: s };
  }
  return { ok: true, status: s };
}

/**
 * Reads today's / this month's spend and decides whether another request may
 * start. Raises a one-off alert row (and optional webhook) when spend passes
 * the warning ratio or the limit.
 */
export async function checkBudget(admin: Admin, userId: string): Promise<BudgetVerdict> {
  let status: BudgetStatus | null = null;
  try {
    const { data, error } = await admin.rpc("volt_ai_budget_status", { p_user: userId });
    if (error) return { ok: true, status: null };
    status = parseBudgetRow(Array.isArray(data) ? data[0] : data);
  } catch (_) {
    return { ok: true, status: null };
  }
  if (!status) return { ok: true, status: null };

  await maybeAlert(admin, status);
  return judgeBudget(status);
}

async function maybeAlert(admin: Admin, s: BudgetStatus): Promise<void> {
  if (!s.enabled) return;
  const now = new Date();
  const dayKey = now.toISOString().slice(0, 10);
  const monthKey = now.toISOString().slice(0, 7);
  const checks: Array<[string, string, string, number, number]> = [];
  if (s.dailyLimit > 0) {
    if (s.daySpent >= s.dailyLimit) checks.push(["limit", "day", dayKey, s.daySpent, s.dailyLimit]);
    else if (s.daySpent >= s.dailyLimit * s.warnRatio) {
      checks.push(["warn", "day", dayKey, s.daySpent, s.dailyLimit]);
    }
  }
  if (s.monthlyLimit > 0) {
    if (s.monthSpent >= s.monthlyLimit) {
      checks.push(["limit", "month", monthKey, s.monthSpent, s.monthlyLimit]);
    } else if (s.monthSpent >= s.monthlyLimit * s.warnRatio) {
      checks.push(["warn", "month", monthKey, s.monthSpent, s.monthlyLimit]);
    }
  }
  for (const [level, period, key, spent, limit] of checks) {
    try {
      const { data } = await admin.rpc("volt_ai_raise_alert", {
        p_level: level,
        p_period: period,
        p_key: key,
        p_spent: spent,
        p_limit: limit,
      });
      if (data === true) {
        console.warn(
          `AI SPEND ${level.toUpperCase()}: $${spent.toFixed(2)} of $${limit} (${period} ${key})`,
        );
        await sendWebhook(level, period, key, spent, limit);
      }
    } catch (_) { /* alerts are best effort */ }
  }
}

async function sendWebhook(
  level: string,
  period: string,
  key: string,
  spent: number,
  limit: number,
): Promise<void> {
  // deno-lint-ignore no-explicit-any
  const url = (globalThis as any).Deno?.env?.get("AI_ALERT_WEBHOOK_URL");
  if (!url) return;
  try {
    await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        text: `Volt AI spend ${level}: $${spent.toFixed(2)} of the $${limit} ${period} limit (${key}).`,
        level,
        period,
        spent_usd: spent,
        limit_usd: limit,
      }),
      signal: AbortSignal.timeout(4000),
    });
  } catch (_) { /* ignore */ }
}

// ------------------------------------------------------------ duplicates

export async function sha1Hex(text: string): Promise<string> {
  const buf = await crypto.subtle.digest("SHA-1", new TextEncoder().encode(text));
  return Array.from(new Uint8Array(buf), (b) => b.toString(16).padStart(2, "0")).join("");
}

/** 10-second slot id, e.g. 2026-12-14T09:31:2 (the digit is tens of seconds). */
export function slotKey(now = new Date()): string {
  return now.toISOString().slice(0, 18);
}

/** Slot id of [seconds] length (default 10): the same text for every time inside the slot. */
export function slotKeyN(seconds: number, now = new Date()): string {
  return `${seconds}:${Math.floor(now.getTime() / 1000 / seconds)}`;
}

/** Hash over everything that makes two requests "the same": text AND content, not sizes. */
export async function requestFingerprint(parts: {
  userId: string;
  sessionId?: string | null;
  intent?: string;
  prompt: string;
  circuit?: unknown;
  simState?: unknown;
  proposed?: unknown;
  /** Raw image payloads (base64 strings); each is hashed, not just counted. */
  images?: string[];
}): Promise<string> {
  const imageHashes = await Promise.all((parts.images ?? []).map((i) => sha1Hex(i)));
  const [circuit, simState, proposed] = await Promise.all([
    sha1Hex(stableJson(parts.circuit ?? null)),
    sha1Hex(stableJson(parts.simState ?? null)),
    sha1Hex(stableJson(parts.proposed ?? null)),
  ]);
  return sha1Hex(
    [
      parts.userId,
      parts.sessionId ?? "",
      parts.intent ?? "",
      parts.prompt,
      circuit,
      simState,
      proposed,
      imageHashes.join(","),
    ].join("|"),
  );
}

/** JSON with sorted keys, so key order never changes a fingerprint. */
export function stableJson(v: unknown): string {
  const walk = (x: unknown): unknown => {
    if (Array.isArray(x)) return x.map(walk);
    if (x && typeof x === "object") {
      return Object.fromEntries(
        Object.keys(x as Record<string, unknown>).sort().map((k) => [k, walk((x as Record<string, unknown>)[k])]),
      );
    }
    return x;
  };
  return JSON.stringify(walk(v));
}

/**
 * True when the same user sent the same request in the same 10 s slot (a
 * double tap or an automatic retry). Reuses the quota counter table, so no
 * new storage is needed; the counter fails open.
 */
export async function isDuplicateRequest(
  admin: Admin,
  userId: string,
  fingerprint: string,
  now = new Date(),
  slotSeconds = 10,
): Promise<boolean> {
  try {
    const { data, error } = await admin.rpc("volt_ai_consume", {
      p_user: userId,
      p_kind: `dup:${fingerprint.slice(0, 20)}`,
      p_bucket: slotSeconds === 10 ? slotKey(now) : slotKeyN(slotSeconds, now),
      p_limit: 1,
    });
    if (error) return false;
    return data === false;
  } catch (_) {
    return false;
  }
}
