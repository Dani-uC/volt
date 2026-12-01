import { createClient } from "npm:@supabase/supabase-js@2";

// deno-lint-ignore no-explicit-any
export type Admin = any;

/** Service-role client. Never exposed to the app; only used inside functions. */
export function adminClient(): Admin {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) throw new Error("Supabase env is missing");
  return createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}

/** Verifies the caller's access token and returns the user id (or null). */
export async function authenticate(
  admin: Admin,
  req: Request,
): Promise<{ id: string; email?: string } | null> {
  const header = req.headers.get("Authorization") ?? "";
  const token = header.startsWith("Bearer ") ? header.slice(7).trim() : "";
  if (!token) return null;
  const { data, error } = await admin.auth.getUser(token);
  if (error || !data?.user) return null;
  return { id: data.user.id, email: data.user.email ?? undefined };
}
