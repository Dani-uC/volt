import { createClient } from "npm:@supabase/supabase-js@2";
import { importPKCS8, SignJWT } from "npm:jose@5";

type WebhookPayload = {
  type?: string;
  table?: string;
  schema?: string;
  record?: Record<string, unknown>;
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });

let cachedAccessToken: string | null = null;
let tokenExpiresAt = 0;

async function getFirebaseAccessToken(): Promise<string> {
  if (cachedAccessToken && Date.now() < tokenExpiresAt - 60_000) {
    return cachedAccessToken;
  }

  const projectId = Deno.env.get("FIREBASE_PROJECT_ID");
  const clientEmail = Deno.env.get("FIREBASE_CLIENT_EMAIL");
  const privateKeyPem = Deno.env.get("FIREBASE_PRIVATE_KEY");

  if (!projectId || !clientEmail || !privateKeyPem) {
    throw new Error("Firebase service-account secrets are missing.");
  }

  const privateKey = await importPKCS8(
    privateKeyPem.replace(/\\n/g, "\n"),
    "RS256",
  );

  const now = Math.floor(Date.now() / 1000);

  const assertion = await new SignJWT({
    scope: "https://www.googleapis.com/auth/firebase.messaging",
  })
    .setProtectedHeader({ alg: "RS256", typ: "JWT" })
    .setIssuer(clientEmail)
    .setSubject(clientEmail)
    .setAudience("https://oauth2.googleapis.com/token")
    .setIssuedAt(now)
    .setExpirationTime(now + 3600)
    .sign(privateKey);

  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });

  const result = await response.json();

  if (!response.ok || typeof result.access_token !== "string") {
    throw new Error("Could not obtain Firebase access token.");
  }

  cachedAccessToken = result.access_token;
  tokenExpiresAt = Date.now() + Number(result.expires_in ?? 3600) * 1000;

  return cachedAccessToken;
}

async function sendToDevice(
  projectId: string,
  accessToken: string,
  deviceToken: string,
  title: string,
  body: string,
  id: string,
  kind: string,
): Promise<"sent" | "stale" | "failed"> {
  const response = await fetch(
    `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        message: {
          token: deviceToken,
          notification: { title, body },
          data: { id, kind },
          android: {
            priority: "HIGH",
            notification: { channel_id: "announcements" },
          },
        },
      }),
    },
  );

  if (response.ok) return "sent";

  const errorText = await response.text();

  if (
    response.status === 404 ||
    errorText.includes("UNREGISTERED")
  ) {
    return "stale";
  }

  // Do not log device tokens or private notification contents.
  console.error("FCM delivery failed:", response.status, errorText);
  return "failed";
}

Deno.serve(async (req) => {
  if (req.method !== "POST") {
    return json({ error: "Method not allowed." }, 405);
  }

  const expectedSecret = Deno.env.get("PUSH_WEBHOOK_SECRET");
  const suppliedSecret = req.headers.get("x-push-secret");

  if (!expectedSecret || !suppliedSecret || suppliedSecret !== expectedSecret) {
    return json({ error: "Unauthorized." }, 401);
  }

  let payload: WebhookPayload;

  try {
    payload = await req.json();
  } catch {
    return json({ error: "Invalid JSON payload." }, 400);
  }

  if (
    payload.type !== "INSERT" ||
    payload.schema !== "public" ||
    !["app_announcements", "user_notifications"].includes(
      payload.table ?? "",
    ) ||
    !payload.record
  ) {
    return json({ error: "Unsupported webhook event." }, 400);
  }

  const record = payload.record;
  const title = typeof record.title === "string" ? record.title : "";
  const body = typeof record.body === "string" ? record.body : "";

  if (!title.trim() || !body.trim()) {
    return json({ error: "Notification title or body is missing." }, 400);
  }

  const isAnnouncement = payload.table === "app_announcements";
  const userId = record.user_id;

  if (!isAnnouncement && typeof userId !== "string") {
    return json({ error: "Personal notification has no user_id." }, 400);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const projectId = Deno.env.get("FIREBASE_PROJECT_ID");

  if (!supabaseUrl || !serviceRoleKey || !projectId) {
    console.error("Required server environment variables are missing.");
    return json({ error: "Server configuration error." }, 500);
  }

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  let tokenQuery = admin
    .from("user_device_tokens")
    .select("token");

  if (!isAnnouncement) {
    tokenQuery = tokenQuery.eq("user_id", userId as string);
  }

  const { data: devices, error: devicesError } = await tokenQuery;

  if (devicesError) {
    console.error("Could not retrieve device tokens:", devicesError.message);
    return json({ error: "Could not retrieve device tokens." }, 500);
  }

  const tokens = (devices ?? [])
    .map((device: { token: string }) => device.token)
    .filter((token: string) => typeof token === "string" && token.length > 0);

  if (tokens.length === 0) {
    return json({
      success: true,
      targeted: 0,
      sent: 0,
      stale: 0,
      failed: 0,
    });
  }

  try {
    const accessToken = await getFirebaseAccessToken();
    const notificationId = String(record.id ?? crypto.randomUUID());
    const kind = isAnnouncement
      ? "announcement"
      : String(record.kind ?? "personal");

    let sent = 0;
    let stale = 0;
    let failed = 0;

    // Process in small batches to avoid overwhelming the function.
    for (let i = 0; i < tokens.length; i += 100) {
      const batch = tokens.slice(i, i + 100);

      const results = await Promise.all(
        batch.map((deviceToken: string) =>
          sendToDevice(
            projectId,
            accessToken,
            deviceToken,
            title,
            body,
            notificationId,
            kind,
          )
        ),
      );

      for (let j = 0; j < results.length; j++) {
        const result = results[j];

        if (result === "sent") {
          sent++;
        } else if (result === "stale") {
          stale++;

          await admin
            .from("user_device_tokens")
            .delete()
            .eq("token", batch[j]);
        } else {
          failed++;
        }
      }
    }

    return json({
      success: true,
      targeted: tokens.length,
      sent,
      stale,
      failed,
    });
  } catch (error) {
    console.error(
      "Push notification processing failed:",
      error instanceof Error ? error.message : "Unknown error",
    );

    return json({ error: "Push notification processing failed." }, 500);
  }
});
