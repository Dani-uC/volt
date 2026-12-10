// POST /functions/v1/delete-account
//
// Permanently deletes the signed-in user's account and data.
//   auth -> confirm phrase -> remove their storage files -> delete the auth
//   user (every table that references auth.users cascades or nulls).
//
// Request : { confirm: "DELETE" }
// Response: 200 { ok: true } | 4xx/5xx { error, code }
//
// Deploy: supabase functions deploy delete-account

import { corsHeaders, errorJson, json } from "../_shared/cors.ts";
import { adminClient, authenticate } from "../_shared/auth.ts";

// Buckets that keep files under "<user id>/...".
const BUCKETS = ["volt-attachments", "instructor-docs", "avatars", "lesson-media"];

// deno-lint-ignore no-explicit-any
async function removeFolder(admin: any, bucket: string, prefix: string) {
  const files: string[] = [];
  const walk = async (dir: string) => {
    const { data, error } = await admin.storage.from(bucket).list(dir, {
      limit: 1000,
    });
    if (error || !data) return;
    for (const item of data) {
      const path = `${dir}/${item.name}`;
      // Folders have no id; files do.
      if (item.id) files.push(path);
      else await walk(path);
    }
  };
  await walk(prefix);
  for (let i = 0; i < files.length; i += 100) {
    await admin.storage.from(bucket).remove(files.slice(i, i + 100));
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return errorJson(405, "method_not_allowed", "POST only");

  try {
    const admin = adminClient();
    const user = await authenticate(admin, req);
    if (!user) return errorJson(401, "unauthorized", "Please sign in again.");

    let body: { confirm?: string } = {};
    try {
      body = await req.json();
    } catch (_) { /* empty body */ }
    if (body.confirm !== "DELETE") {
      return errorJson(400, "not_confirmed", "Type DELETE to confirm.");
    }

    // Files first (best effort: a missing bucket must not block deletion).
    for (const bucket of BUCKETS) {
      try {
        await removeFolder(admin, bucket, user.id);
      } catch (e) {
        console.warn(`storage cleanup failed for ${bucket}:`, e);
      }
    }

    const { error } = await admin.auth.admin.deleteUser(user.id);
    if (error) {
      console.error("deleteUser failed:", error);
      return errorJson(500, "delete_failed", "We couldn't delete the account. Please try again.");
    }
    return json({ ok: true });
  } catch (e) {
    console.error("delete-account error:", e);
    return errorJson(500, "internal", "Something went wrong. Please try again.");
  }
});
