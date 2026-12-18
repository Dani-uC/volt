// POST /functions/v1/sync-plan
//
// Keeps volt_plans in step with RevenueCat. Two callers:
//   * the RevenueCat webhook (Authorization = REVENUECAT_WEBHOOK_AUTH), and
//   * the signed-in app, right after a purchase or restore.
// In both cases the truth is read from RevenueCat with a server key, so
// nothing the caller sends can grant Plus, and event order does not matter.
//
// Deploy with --no-verify-jwt: the webhook has no Supabase token, and this
// function checks both callers itself.

import { corsHeaders, errorJson, json } from "../_shared/cors.ts";
import { adminClient, authenticate } from "../_shared/auth.ts";
import { activePlan, savePlan, userIdsIn } from "../_shared/subscription.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return errorJson(405, "method_not_allowed", "Use POST.");

  const apiKey = Deno.env.get("REVENUECAT_API_KEY") ?? "";
  const webhookAuth = Deno.env.get("REVENUECAT_WEBHOOK_AUTH") ?? "";
  if (!apiKey) return errorJson(503, "not_configured", "Subscriptions aren't set up yet.");

  const admin = adminClient();
  const fromWebhook = !!webhookAuth && req.headers.get("Authorization") === webhookAuth;

  let ids: string[];
  if (fromWebhook) {
    const body = await req.json().catch(() => null);
    ids = userIdsIn(body?.event);
  } else {
    const user = await authenticate(admin, req);
    if (!user) return errorJson(401, "unauthorized", "Please sign in again.");
    ids = [user.id];
  }

  try {
    let plan = "free";
    for (const id of ids) {
      const res = await fetch(`https://api.revenuecat.com/v1/subscribers/${id}`, {
        headers: { Authorization: `Bearer ${apiKey}`, Accept: "application/json" },
        signal: AbortSignal.timeout(15_000),
      });
      if (!res.ok) throw new Error(`RevenueCat answered ${res.status}`);
      plan = await savePlan(admin, id, activePlan(await res.json()));
    }
    return json(fromWebhook ? { ok: true } : { plan });
  } catch (e) {
    // A non-200 makes RevenueCat send the webhook again later.
    console.error("sync-plan failed:", e instanceof Error ? e.message : e);
    return errorJson(502, "sync_failed", "Couldn't check your subscription. Please try again.");
  }
});
