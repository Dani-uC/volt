// Per-user quota guard shared by the Edge Functions. Protects the Gemini
// free-tier limits (which are per PROJECT, so one noisy user could otherwise
// starve everybody). Counters live in public.volt_ai_usage.

// deno-lint-ignore no-explicit-any
type Admin = any; // supabase-js client (service role)

export interface QuotaRule {
  kind: string;
  bucket: "minute" | "day" | "month";
  limit: number;
}

export function bucketKey(kind: "minute" | "day" | "month", now = new Date()): string {
  const iso = now.toISOString(); // 2026-11-28T14:06:12.000Z (UTC)
  return iso.slice(0, kind === "month" ? 7 : kind === "day" ? 10 : 16);
}

/** Seconds until the current bucket rolls over (for Retry-After). */
export function secondsUntilReset(kind: "minute" | "day" | "month", now = new Date()): number {
  if (kind === "minute") return 60 - now.getUTCSeconds();
  if (kind === "month") {
    const first = Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1);
    return Math.max(1, Math.ceil((first - now.getTime()) / 1000));
  }
  const next = Date.UTC(
    now.getUTCFullYear(),
    now.getUTCMonth(),
    now.getUTCDate() + 1,
  );
  return Math.max(1, Math.ceil((next - now.getTime()) / 1000));
}

export function envInt(name: string, fallback: number): number {
  // deno-lint-ignore no-explicit-any
  const raw = (globalThis as any).Deno?.env?.get(name);
  const n = raw === undefined ? NaN : parseInt(raw, 10);
  return Number.isFinite(n) && n > 0 ? n : fallback;
}

export interface QuotaDenied {
  rule: QuotaRule;
  retryAfterSeconds: number;
}

/**
 * Consumes one unit for every rule; returns the first rule that is over its
 * limit (or null when the call may go ahead). Counter failures fail OPEN
 * (we'd rather serve than lock everyone out because of a DB hiccup); the
 * Gemini client's own 429 handling is the second line of defence.
 */
export async function consumeQuota(
  admin: Admin,
  userId: string,
  rules: QuotaRule[],
): Promise<QuotaDenied | null> {
  for (const rule of rules) {
    try {
      const { data, error } = await admin.rpc("volt_ai_consume", {
        p_user: userId,
        p_kind: rule.kind,
        p_bucket: bucketKey(rule.bucket),
        p_limit: rule.limit,
      });
      if (error) continue;
      if (data === false) {
        return { rule, retryAfterSeconds: secondsUntilReset(rule.bucket) };
      }
    } catch (_) {
      continue;
    }
  }
  return null;
}
