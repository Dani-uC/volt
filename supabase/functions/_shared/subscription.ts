// Turns a RevenueCat subscriber into the row Volt keeps in volt_plans.
// Pure except for the `admin` client passed in, so it can be tested.

// deno-lint-ignore no-explicit-any
type Admin = any;

export const ENTITLEMENT = "plus";

export interface StorePlan {
  expiresAt: string | null;
  productId: string | null;
  source: "play_store" | "app_store" | "other";
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Every Volt user a webhook event is about (RevenueCat's anonymous ids are skipped). */
// deno-lint-ignore no-explicit-any
export function userIdsIn(event: any): string[] {
  const all = [
    event?.app_user_id,
    event?.original_app_user_id,
    ...(event?.aliases ?? []),
    ...(event?.transferred_from ?? []),
    ...(event?.transferred_to ?? []),
  ].filter((v): v is string => typeof v === "string" && UUID.test(v));
  return [...new Set(all.map((v) => v.toLowerCase()))];
}

/** The active "plus" entitlement in a GET /v1/subscribers reply, or null. */
// deno-lint-ignore no-explicit-any
export function activePlan(body: any, now = new Date()): StorePlan | null {
  const e = body?.subscriber?.entitlements?.[ENTITLEMENT];
  if (!e) return null;
  // The later of the paid period and the store's grace period.
  const ends = [e.expires_date, e.grace_period_expires_date]
    .filter((d) => typeof d === "string")
    .map((d) => new Date(d).getTime())
    .filter((t) => Number.isFinite(t));
  const until = ends.length ? Math.max(...ends) : null; // null = lifetime
  if (until !== null && until <= now.getTime()) return null;
  const productId = typeof e.product_identifier === "string" ? e.product_identifier : null;
  const store = body?.subscriber?.subscriptions?.[productId ?? ""]?.store;
  return {
    expiresAt: until === null ? null : new Date(until).toISOString(),
    productId,
    source: store === "play_store" || store === "app_store" ? store : "other",
  };
}

/** Writes the result. Throws on a database error so the caller can retry. */
export async function savePlan(
  admin: Admin,
  userId: string,
  plan: StorePlan | null,
  now = new Date(),
): Promise<"free" | "plus"> {
  const { data: row, error } = await admin.from("volt_plans")
    .select("source, expires_at").eq("user_id", userId).maybeSingle();
  if (error) throw new Error(error.message);
  const manual = row?.source === "manual" &&
    (!row.expires_at || new Date(row.expires_at) > now);
  if (manual) return "plus";

  if (!plan) {
    if (row) {
      const { error: e } = await admin.from("volt_plans").delete().eq("user_id", userId);
      if (e) throw new Error(e.message);
    }
    return "free";
  }
  const { error: e } = await admin.from("volt_plans").upsert({
    user_id: userId,
    plan: "plus",
    source: plan.source,
    product_id: plan.productId,
    expires_at: plan.expiresAt,
    updated_at: now.toISOString(),
  });
  // 23503: that account has since been deleted, so there is nothing to keep.
  if (e && e.code !== "23503") throw new Error(e.message);
  return "plus";
}
